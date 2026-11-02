#!/usr/bin/env python3
"""Match single SGLang GPU steps and export a side-by-side Excel comparison.

Requires openpyxl. Chrome trace timestamps/durations are microseconds, even
when displayTimeUnit is ms. Only GPU annotations are used as step boundaries.
"""

import argparse
from collections import defaultdict
from dataclasses import dataclass
import gzip
import json
import math
from pathlib import Path
import re
import sys
import textwrap


NO_MATCH = '无法找到对应的step 比对'
DEFAULT_OUTPUT = Path(__file__).resolve().parents[1] / 'codex-output/prof-comparison.xlsx'


@dataclass
class Trace:
    path: Path
    steps: list
    kernels: list
    display_name: str = None

    @property
    def name(self):
        if self.display_name is not None:
            return self.display_name
        # traceName is often a temporary /tmp/*.json; the input filename is stable.
        name = self.path.name
        for suffix in ('.trace.json.gz', '.json.gz', '.trace.json', '.json'):
            if name.endswith(suffix):
                return name[:-len(suffix)]
        return name


@dataclass
class Kernel:
    count: int = 0
    total_us: float = 0.0

    @property
    def avg_us(self):
        return self.total_us / self.count


def load_trace(path):
    path = Path(path)
    opener = gzip.open if path.suffix == '.gz' else open
    with opener(path, 'rt', encoding='utf-8') as source:
        data = json.load(source)
    events = data.get('traceEvents') if isinstance(data, dict) else data
    if not isinstance(events, list):
        raise ValueError(f'{path}: 缺少 traceEvents 数组')
    steps, kernels = [], []
    for event in events:
        if not isinstance(event, dict) or event.get('ph') != 'X':
            continue
        cat = event.get('cat')
        if cat not in ('gpu_user_annotation', 'kernel'):
            continue
        if not isinstance(event.get('name'), str):
            continue
        if cat == 'gpu_user_annotation' and not event['name'].startswith('step['):
            continue
        if not all(isinstance(event.get(k), (int, float))
                   and math.isfinite(event[k]) for k in ('ts', 'dur')):
            raise ValueError(f'{path}: {event["name"]} 的 ts/dur 无效')
        if event['dur'] <= 0:
            continue
        (steps if cat == 'gpu_user_annotation' else kernels).append(event)
    return Trace(path, sorted(steps, key=lambda e: e['ts']), kernels)


def step_fields(name):
    match = re.match(r'^step\[([A-Za-z_]+)\b', name)
    if not match:
        return None
    fields = {key: int(value) for key, value in
              re.findall(r'\b(bs|toks)\s*=\s*(\d+)\b', name)}
    return match[1].upper(), fields


def candidates(trace, mode, bs, tokens, tolerance, device=None):
    groups = defaultdict(list)
    seen = set()
    for event in trace.steps:
        if device is not None and str(event.get('pid')) != device:
            continue
        parsed = step_fields(event['name'])
        if parsed is None:
            continue
        kind, fields = parsed
        if fields.get('bs') != bs:
            continue
        if mode == 'decode' and kind != 'TARGET_VERIFY':
            continue
        if mode == 'prefill' and (kind not in ('EXTEND', 'PREFILL')
                                  or 'toks' not in fields
                                  or abs(fields['toks'] - tokens) > tokens * tolerance):
            continue
        # A merged trace can repeat the exact annotation; do not count it twice.
        key = (event.get('pid'), event['name'], event['ts'], event['dur'])
        if key not in seen:
            groups[(event.get('pid'), event['name'])].append(event)
            seen.add(key)
    return groups


def find_pair(left, right, mode, bs=5, tokens=32768, tolerance=0.03,
              index=1, left_device=None, right_device=None):
    """Choose the closest eligible label pair, then one chronological occurrence.

    Prefill: both token counts must be within tolerance of the target, and
    abs(right_tokens-left_tokens)/left_tokens must also be within tolerance.
    Ties use device/name ordering, then timestamp ordering within that label.
    """
    a = candidates(left, mode, bs, tokens, tolerance, left_device)
    b = candidates(right, mode, bs, tokens, tolerance, right_device)
    pairs = []
    for (pid_a, name_a), steps_a in a.items():
        for (pid_b, name_b), steps_b in b.items():
            if len(steps_a) < index or len(steps_b) < index:
                continue
            proximity = difference = 0
            if mode == 'prefill':
                ta = step_fields(name_a)[1]['toks']
                tb = step_fields(name_b)[1]['toks']
                if abs(tb - ta) > ta * tolerance:
                    continue
                proximity = abs(ta - tokens) + abs(tb - tokens)
                difference = abs(ta - tb)
            score = (proximity, difference, str(pid_a), str(pid_b), name_a, name_b)
            pairs.append((score, steps_a[index - 1], steps_b[index - 1]))
    if not pairs:
        raise ValueError(f'{NO_MATCH}（{mode}, bs={bs}'
                         + (f', toks≈{tokens}, tolerance={tolerance:.1%}'
                            if mode == 'prefill' else '')
                         + f', step-index={index}）')
    _, step_a, step_b = min(pairs, key=lambda item: item[0])
    return step_a, step_b


def summarize(trace, step):
    """Sum all kernel streams on this GPU, clipping intersections at boundaries."""
    start, end = step['ts'], step['ts'] + step['dur']
    stats = defaultdict(Kernel)
    boundary = 0
    for event in trace.kernels:
        if event.get('pid') != step.get('pid'):
            continue
        a, b = event['ts'], event['ts'] + event['dur']
        if a >= end or b <= start:
            continue
        crosses_boundary = a < start or b > end
        boundary += int(crosses_boundary)
        stat = stats[event['name']]
        stat.count += 1
        # Preserve the trace's duration precision at large absolute timestamps.
        stat.total_us += (min(b, end) - max(a, start)
                          if crosses_boundary else event['dur'])
    if not stats:
        raise ValueError(f'{trace.path.name}: {step["name"]} 没有对应 GPU kernel')
    return dict(stats), boundary


def top_names(stats, coverage=0.9):
    target = sum(k.total_us for k in stats.values()) * coverage
    selected, running = set(), 0.0
    for name, kernel in sorted(stats.items(), key=lambda item: (-item[1].total_us, item[0])):
        selected.add(name)
        running += kernel.total_us
        if running >= target:
            break
    return selected


def comparison_rows(left, right, coverage):
    # Union preserves each side's >=90% hot set, plus the full matching counterpart.
    names = top_names(left, coverage) | top_names(right, coverage)
    return sorted(names, key=lambda name: (
        -max(left[name].total_us if name in left else 0,
             right[name].total_us if name in right else 0), name))


def autofit_rows(ws):
    """Estimate wrapped row heights for every populated row, including headers.

    openpyxl has no font-layout engine. Use column widths to size the saved
    snapshot, rather than forcing a constant height on headers or short rows.
    """
    from openpyxl.styles import Alignment
    from openpyxl.utils import get_column_letter

    merged_widths = {}
    for region in ws.merged_cells.ranges:
        merged_widths[(region.min_row, region.min_col)] = sum(
            ws.column_dimensions[get_column_letter(c)].width
            for c in range(region.min_col, region.max_col + 1))
    for row in ws:
        height = 15.0
        for cell in row:
            if cell.value is None:
                continue
            width = merged_widths.get((cell.row, cell.column),
                                     ws.column_dimensions[cell.column_letter].width)
            cell.alignment = Alignment(horizontal=cell.alignment.horizontal,
                                       vertical='top', wrap_text=True)
            # Column widths use normal-font digits; Arial signatures are narrower.
            capacity = max(1, int(width * 1.3))
            lines = sum(max(1, len(textwrap.wrap(line, width=capacity)))
                        for line in str(cell.value).split('\n'))
            height = max(height, lines * 12 + 3)
        ws.row_dimensions[row[0].row].height = min(409, height)


def write_workbook(path, left, right, comparisons, highlight='avg'):
    try:
        from openpyxl import Workbook
        from openpyxl.styles import Alignment, Font, PatternFill
    except ImportError as error:
        raise ValueError('缺少依赖，请运行 python -m pip install openpyxl') from error

    wb = Workbook()
    wb.remove(wb.active)
    for mode, step_a, step_b, stats_a, stats_b, names in comparisons:
        ws = wb.create_sheet('Decode' if mode == 'decode' else 'Prefill')
        ws.append([left.name, None, None, None, None, right.name])
        ws.append([step_a['name'], None, None, None, None, step_b['name']])
        ws.append(['kernel', 'Count', 'Total', 'Avg', None, 'kernel', 'Count', 'Total', 'Avg'])
        for name in names:
            row = []
            for stats in (stats_a, stats_b):
                if row:
                    row.append(None)  # E is an unfilled spacer.
                k = stats.get(name)
                row.extend([name, k.count, k.total_us / 1000, k.avg_us] if k else [None] * 4)
            ws.append(row)
        for row in ws:
            for cell in row:
                cell.font = Font(name='Arial', size=10, bold=cell.row <= 3)
                cell.alignment = Alignment(vertical='center', horizontal=(
                    'left' if cell.column in (1, 6) else 'right'))
                if isinstance(cell.value, str):
                    cell.data_type = 's'  # Literal trace names, including leading '='.
        for col in ('A', 'F'):
            ws.column_dimensions[col].width = 90
        for col in ('B', 'G'):
            ws.column_dimensions[col].width = 10
        for col in ('C', 'D', 'H', 'I'):
            ws.column_dimensions[col].width = 14
        ws.column_dimensions['E'].width = 2.5
        # Span the two descriptive headers, keeping E empty.
        for row_number in (1, 2):
            for start, end in (('A', 'D'), ('F', 'I')):
                ws.merge_cells(f'{start}{row_number}:{end}{row_number}')
                ws[f'{start}{row_number}'].alignment = Alignment(wrap_text=True, vertical='center')
        for row in ws.iter_rows(min_row=4):
            for col in (2, 7):
                row[col - 1].number_format = '#,##0'
            for col in (3, 8):
                row[col - 1].number_format = '0.000"ms"'
            for col in (4, 9):
                row[col - 1].number_format = '0.000"μs"'
        # Write actual cell fills: importers may omit Excel conditional formats.
        # This is a report snapshot; regenerate it after changing source data.
        red_fill = PatternFill('solid', fgColor='FFFFC7CE')
        for row_number, name in enumerate(names, 4):
            a, b = stats_a.get(name), stats_b.get(name)
            if a is not None and b is not None:
                value_a = a.avg_us if highlight == 'avg' else a.total_us
                value_b = b.avg_us if highlight == 'avg' else b.total_us
                if value_a > value_b:
                    ws.cell(row_number, 1).fill = red_fill
        ws.freeze_panes = 'A4'
        ws.print_title_rows = '1:3'
        autofit_rows(ws)
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    wb.save(path)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('left', type=Path, help='左侧 prof (.json / .json.gz)')
    parser.add_argument('right', type=Path, help='右侧 prof (.json / .json.gz)')
    parser.add_argument('-o', '--output', type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument('--mode', choices=('auto', 'decode', 'prefill'), default='auto',
                        help='auto 自动匹配同类型 step, decode 或 prefill 只比对指定类型')
    parser.add_argument('--bs', type=int, default=5)
    parser.add_argument('--tokens', type=int, default=32768)
    parser.add_argument('--token-tolerance', type=float, default=0.03)
    parser.add_argument('--coverage', type=float, default=0.9)
    parser.add_argument('--step-index', type=int, default=1,
                        help='相同名称在各自 GPU 上按时间排序的第几个 step（从 1 开始）')
    parser.add_argument('--left-device', help='左侧 GPU pid，支持合并 trace 的字符串 pid')
    parser.add_argument('--right-device', help='右侧 GPU pid')
    parser.add_argument('--left-name', help='覆盖左侧 prof 文件名')
    parser.add_argument('--right-name', help='覆盖右侧 prof 文件名')
    parser.add_argument('--highlight', choices=('avg', 'total'), default='avg',
                        help='左侧 kernel 标红的指标，默认 avg，与参考表一致')
    args = parser.parse_args(argv)
    if args.bs <= 0 or args.tokens <= 0 or args.step_index <= 0:
        parser.error('bs / tokens / step-index 必须大于 0')
    if not 0 < args.coverage <= 1 or not 0 <= args.token_tolerance < 1:
        parser.error('coverage 必须在 (0,1]，token-tolerance 必须在 [0,1)')
    if args.output.suffix.lower() != '.xlsx':
        parser.error('output 必须是 .xlsx 文件')
    if args.output.resolve() in (args.left.resolve(), args.right.resolve()):
        parser.error('output 不能覆盖输入 prof')
    try:
        left, right = load_trace(args.left), load_trace(args.right)
        modes = ('decode', 'prefill') if args.mode == 'auto' else (args.mode,)
        comparisons, missing = [], []
        for mode in modes:
            try:
                sa, sb = find_pair(left, right, mode, args.bs, args.tokens,
                                   args.token_tolerance, args.step_index,
                                   args.left_device, args.right_device)
            except ValueError as error:
                if args.mode != 'auto':
                    raise
                missing.append(str(error))
                continue
            a, boundary_a = summarize(left, sa)
            b, boundary_b = summarize(right, sb)
            names = comparison_rows(a, b, args.coverage)
            comparisons.append((mode, sa, sb, a, b, names))
            for trace, step, stats, boundary in (
                    (left, sa, a, boundary_a), (right, sb, b, boundary_b)):
                total = sum(k.total_us for k in stats.values())
                selected = sum(stats[n].total_us for n in names if n in stats)
                print(f'{mode}: {trace.name}: {step["name"]}, GPU pid={step.get("pid")}, '
                      f'ts={step["ts"]}, step={step["dur"] / 1000:.3f}ms, '
                      f'kernel覆盖={selected / total:.2%}, 跨边界kernel={boundary}')
        if not comparisons:
            raise ValueError('\n'.join(missing))
        # Display-name overrides do not change file identity or matching.
        left.display_name = args.left_name
        right.display_name = args.right_name
        write_workbook(args.output, left, right, comparisons, args.highlight)
        for message in missing:
            print(message, file=sys.stderr)
        print(f'已生成: {args.output.resolve()}')
        return 0
    except (ValueError, OSError, EOFError) as error:
        print(str(error), file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
