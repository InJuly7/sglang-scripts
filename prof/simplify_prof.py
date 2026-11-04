#!/usr/bin/env python3
"""从 Chrome/PyTorch trace 中截取一个 step，仅依赖 Python 标准库。

用法：
  python3 prof/simplify_prof.py trace.json.gz --list-steps
  python3 prof/simplify_prof.py trace.json.gz --step-index 2 \
      --output codex-output/single-step/step2.trace.json.gz

默认 --scope scheduler-step：从 decode.py 的 prefetch_prefill_dp_rank_queries
开始，到同一 event_loop_overlap_disagg_decode 循环内的 pop_and_process 返回。
只对起止齐全、pop 位于 run_batch 之后的循环编号，不用 forward 次数代替 step。
--step-end iteration 可包含 pop 后的采样等尾部调用，结束于下一次 prefetch 之前。
--scope forward：仅截取 scheduler.py 的一次 run_batch 调用。
--scope model-step：按 CPU step[...] 选择模型子调用，并扩展到包含它的
ModelRunner.forward；无此 Python 栈时使用 CPU 标注本身（含 ProfilerStep#...）。
CPU 保留选定调用的子事件和祖先栈；GPU 通过 runtime correlation 关联，
保留全部关联 kernel/memcpy/memset，不用时间窗口推测 GPU 归属，不裁短事件。
GPU annotation 用 External id 关联；保留对应 CPU→GPU flow。
--pid 指 CPU pid；step-index 按 CPU 调用开始时间排序，从 1 开始。
需要 CPU/runtime 记录和 correlation；GPU-only 或有歧义的 trace 会报错。
仅追踪选定 CPU 线程的同步子调用，不推断其他线程异步任务或 CUDA graph 内部未记录的工作。
祖先函数保留原始时长，因此可视范围可能大于选中 step 的实际时长。
输入和输出支持 .json/.json.gz；已有文件不会覆盖。
整个 trace 会载入内存。
"""

import argparse
from collections import defaultdict
from bisect import bisect_right
import re
import gzip
import json
import math
from pathlib import Path


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def step_kind(event):
    name = event.get('name', '')
    if not isinstance(name, str) or event.get('ph') != 'X':
        return None
    if name.startswith('step['):
        return 0 if event.get('cat') == 'gpu_user_annotation' else 2
    if name.startswith('ProfilerStep#'):
        return 1
    return None


GPU_CATEGORIES = {'kernel', 'gpu_memcpy', 'gpu_memset'}
RUNTIME_CATEGORIES = {'cuda_runtime', 'hip_runtime', 'cuda_driver'}
CPU_CATEGORIES = {'python_function', 'cpu_op', 'user_annotation'} | RUNTIME_CATEGORIES
EPSILON = 0.001  # Trace timestamps are microseconds; tolerate serialization rounding.


def complete(event):
    return (event.get('ph') == 'X' and number(event.get('ts'))
            and number(event.get('dur')) and event['dur'] >= 0)


def contains(parent, child):
    return (parent['ts'] <= child['ts'] + EPSILON
            and child['ts'] + child['dur'] <= parent['ts'] + parent['dur'] + EPSILON)


def same_thread(a, b):
    return (a.get('pid'), a.get('tid')) == (b.get('pid'), b.get('tid'))


def python_method(event, filename, method):
    return (event.get('cat') == 'python_function' and complete(event)
            and re.search(r'(?:^|/)' + re.escape(filename) + r'\(\d+\): '
                          + re.escape(method) + r'$', event.get('name', '')) is not None)


def scheduler_steps(events, end_mode='pop-and-process'):
    """Pair loop anchors by Python parent id, not by proximity to a forward.

    A profiler may start midway through the first iteration and stop midway
    through the last. Neither partial iteration is silently made a full step.
    """
    loops = [event for event in events
             if python_method(event, 'decode.py', 'event_loop_overlap_disagg_decode')]
    children = defaultdict(list)
    loop_keys = {(event.get('pid'), event.get('tid'), event.get('args', {}).get('Python id'))
                 for event in loops if event.get('args', {}).get('Python id') is not None}
    for event in events:
        if event.get('cat') != 'python_function' or not complete(event):
            continue
        parent = event.get('args', {}).get('Python parent id')
        key = event.get('pid'), event.get('tid'), parent
        if key in loop_keys:
            children[key].append(event)
    candidates = []
    for loop in loops:
        loop_id = loop.get('args', {}).get('Python id')
        if loop_id is None:
            continue
        direct = sorted(children[loop.get('pid'), loop.get('tid'), loop_id], key=lambda e: e['ts'])
        starts = [event for event in direct
                  if python_method(event, 'decode.py', 'prefetch_prefill_dp_rank_queries')]
        for index, start in enumerate(starts):
            following = starts[index + 1] if index + 1 < len(starts) else None
            limit = following['ts'] if following else loop['ts'] + loop['dur']
            body = [event for event in direct if start['ts'] <= event['ts'] < limit]
            stops = [event for event in body if python_method(event, 'decode.py', 'pop_and_process')]
            if not stops:
                continue
            stop = stops[-1]
            if stop['ts'] + stop['dur'] > limit + EPSILON:
                continue
            if end_mode == 'iteration':
                # Without the next start we cannot prove this iteration ended.
                if following is None:
                    continue
                final = max(body, key=lambda event: event['ts'] + event['dur'])
            else:
                final = stop
            end = final['ts'] + final['dur']
            # Direct wrappers must all end within the derived iteration. This
            # prevents accepting an early pop in the disable-overlap branch as
            # an endpoint while the current batch has yet to run.
            if any(event['ts'] + event['dur'] > end + EPSILON
                   for event in body if event['ts'] <= stop['ts']):
                continue
            after_pop = [event for event in body if event['ts'] >= stop['ts'] + stop['dur']]
            if end_mode != 'iteration':
                # Any later child except the known sampling tail makes the
                # requested pop boundary ambiguous (e.g. pop-before-forward).
                if any(not python_method(event, 'scheduler.py', 'launch_batch_sample_if_needed')
                       for event in after_pop):
                    continue
            candidates.append({
                'ph': 'X', 'cat': 'user_annotation',
                'name': 'scheduler.step: prefetch_prefill_dp_rank_queries -> ' +
                        ('iteration end' if end_mode == 'iteration' else 'pop_and_process'),
                'pid': start.get('pid'), 'tid': start.get('tid'),
                'ts': start['ts'], 'dur': end - start['ts'],
                'args': {'derived_boundary': True, 'end_mode': end_mode,
                         'start_event': start, 'end_event': final, 'pop_event': stop,
                         'event_loop_python_id': loop_id,
                         'next_prefetch_ts': following['ts'] if following else None,
                         'tail_after_pop': after_pop}
            })
    return sorted(candidates, key=lambda event: event['ts'])


def find_steps(events, name=None, pid=None, scope='scheduler-step', step_end='pop-and-process'):
    if scope == 'scheduler-step':
        candidates = [event for event in scheduler_steps(events, step_end)
                      if (pid is None or str(event.get('pid')) == pid)
                      and (name is None or name in event['name'])]
        if not candidates:
            raise ValueError('未找到起止齐全的 scheduler step：需要同一 decode event loop 下的 '
                             'prefetch_prefill_dp_rank_queries 和后置 pop_and_process；'
                             '若 pop 在 run_batch 前执行，请用 --step-end iteration')
        if len({(event.get('pid'), event.get('tid')) for event in candidates}) > 1:
            raise ValueError('存在多个 scheduler 线程，请用 --pid 明确选定进程')
        return candidates
    candidates = []
    for event in events:
        if not complete(event) or event['dur'] <= 0:
            continue
        if scope == 'forward':
            eligible = (event.get('cat') == 'python_function'
                        and re.search(r'(?:^|/)scheduler\.py\(\d+\): run_batch$', event.get('name', '')))
        else:
            eligible = (step_kind(event) is not None
                        and event.get('cat') in ('user_annotation', 'cpu_op'))
        if not eligible or (name is not None and name not in event.get('name', '')):
            continue
        if pid is not None and str(event.get('pid')) != pid:
            continue
        candidates.append(event)
    if not candidates:
        raise ValueError(f'未找到 {scope} CPU 调用；forward 需要 scheduler.py: run_batch，'
                         'model-step 需要 CPU step[...] / ProfilerStep#...；请检查筛选条件')
    if len({event.get('pid') for event in candidates}) > 1 and pid is None:
        raise ValueError('存在多个 CPU pid，请用 --pid 明确选定进程')
    return sorted(candidates, key=lambda event: event['ts'])


def model_forward_root(events, step):
    parents = [event for event in events
               if event.get('cat') == 'python_function' and complete(event)
               and same_thread(event, step) and contains(event, step)
               and re.search(r'(?:^|/)model_runner\.py\(\d+\): forward$', event.get('name', ''))]
    return min(parents, key=lambda event: event['dur']) if parents else step


def extract_events(events, root):
    # Select only descendants of this invocation, not siblings executed while its
    # asynchronous GPU work runs. Ancestors are context, never seeds for expansion.
    selected = set()
    descendants = []
    ancestors = []
    for index, event in enumerate(events):
        if event.get('cat') not in CPU_CATEGORIES or not complete(event) or not same_thread(event, root):
            continue
        if contains(root, event):
            selected.add(index)
            descendants.append(event)
        elif contains(event, root):
            selected.add(index)
            ancestors.append(event)

    runtimes = [event for event in descendants if event.get('cat') in RUNTIME_CATEGORIES]
    correlations = defaultdict(list)
    for event in runtimes:
        correlation = event.get('args', {}).get('correlation')
        if correlation is not None:
            correlations[correlation].append(event)
    if not correlations:
        raise ValueError('选中 CPU 调用没有 runtime correlation，无法确定 GPU 工作归属')
    # Correlation identifiers are process-local. Do not silently mix merged ranks.
    for event in events:
        if event.get('cat') not in RUNTIME_CATEGORIES:
            continue
        correlation = event.get('args', {}).get('correlation')
        if correlation in correlations and event.get('pid') != root.get('pid'):
            raise ValueError(f'correlation={correlation} 在多个 CPU pid 中重复，无法安全关联 GPU')

    gpu = []
    matched_correlations = set()
    for index, event in enumerate(events):
        if event.get('cat') not in GPU_CATEGORIES or not complete(event):
            continue
        correlation = event.get('args', {}).get('correlation')
        if correlation not in correlations:
            continue
        external = event.get('args', {}).get('External id')
        sources = correlations[correlation]
        if external is not None and all(
                source.get('args', {}).get('External id') not in (None, external) for source in sources):
            raise ValueError(f'correlation={correlation} 的 CPU/GPU External id 不匹配')
        selected.add(index)
        gpu.append(event)
        matched_correlations.add(correlation)
    kernels = [event for event in gpu if event.get('cat') == 'kernel']
    if not kernels:
        raise ValueError('未找到 CPU 调用关联的 GPU kernel，不能确定 GPU 边界')
    unmatched_launches = [event for event in runtimes
                         if 'launch' in event.get('name', '').lower()
                         and event.get('args', {}).get('correlation') not in matched_correlations]
    if unmatched_launches:
        raise ValueError(f'{len(unmatched_launches)} 个 launch 缺少关联的 GPU 活动；'
                         'trace 可能不完整，无法保证最后 kernel 的边界')

    external_ids = {event.get('args', {}).get('External id') for event in descendants
                    if event.get('cat') in ('user_annotation', 'cpu_op')}
    external_ids.discard(None)
    gpu_pids = {event.get('pid') for event in gpu}
    for index, event in enumerate(events):
        if (event.get('cat') == 'gpu_user_annotation' and event.get('pid') in gpu_pids
                and event.get('args', {}).get('External id') in external_ids):
            selected.add(index)

    # Only complete flows whose endpoints attach to retained launch/GPU events.
    # Legacy ac2g ids cross CPU/GPU pids; local id2 identifiers remain pid-scoped.
    intervals = defaultdict(list)
    for event in runtimes + gpu:
        intervals[event.get('pid'), event.get('tid')].append((event['ts'], event['ts'] + event['dur']))
    tracks = {}
    for track, spans in intervals.items():
        merged = []
        for start, end in sorted(spans):
            if merged and start <= merged[-1][1] + EPSILON:
                merged[-1] = (merged[-1][0], max(end, merged[-1][1]))
            else:
                merged.append((start, end))
        tracks[track] = ([start for start, _ in merged], merged)

    def attached(event):
        starts, spans = tracks.get((event.get('pid'), event.get('tid')), ([], []))
        if not number(event.get('ts')):
            return False
        pos = bisect_right(starts, event['ts'] + EPSILON) - 1
        return pos >= 0 and event['ts'] <= spans[pos][1] + EPSILON

    def flow_key(event):
        identity = event.get('id2', event.get('id'))
        local = isinstance(identity, dict) and 'local' in identity
        return (event.get('cat'), event.get('scope'), event.get('pid') if local else None,
                json.dumps(identity, sort_keys=True))

    flows = defaultdict(list)
    for index, event in enumerate(events):
        if event.get('ph') in ('s', 't', 'f'):
            flows[flow_key(event)].append((index, event))
    for group in flows.values():
        if {'s', 'f'} <= {event['ph'] for _, event in group} and all(attached(event) for _, event in group):
            selected.update(index for index, _ in group)
    kept = [event for index, event in enumerate(events) if index in selected or event.get('ph') == 'M']
    first = min(kernels, key=lambda event: event['ts'])
    last = max(kernels, key=lambda event: event['ts'] + event['dur'])
    kernel_correlations = {event.get('args', {}).get('correlation') for event in kernels}
    last_launch = max((event for event in runtimes
                       if event.get('args', {}).get('correlation') in kernel_correlations),
                      key=lambda event: event['ts'])
    report = {
        'method': ('CPU scheduler loop range -> runtime correlation -> GPU activities'
                   if root.get('args', {}).get('derived_boundary') else
                   'CPU invocation descendants -> runtime correlation -> GPU activities'),
        'cpu_root': root,
        'cpu_model_steps': [event for event in descendants if step_kind(event) is not None],
        'ancestor_count': len(ancestors),
        'runtime_count': len(runtimes),
        'kernel_count': len(kernels),
        'gpu_activity_count': len(gpu),
        'matched_correlations': len(matched_correlations),
        'unmatched_launch_count': len(unmatched_launches),
        'first_kernel': first,
        'last_kernel_by_completion': last,
        'last_kernel_launch_on_cpu': last_launch,
        'gpu_kernel_span_us': last['ts'] + last['dur'] - first['ts'],
        'flow_event_count': sum(event.get('ph') in ('s', 't', 'f') for event in kept),
        'input_event_count': len(events),
        'output_event_count': len(kept),
        'limitations': 'Only recorded work submitted by the selected CPU thread is attributed; '
                       'cross-thread asynchronous tasks and unrecorded graph internals are not inferred. '
                       'Ancestor durations are unchanged and include time spent in omitted siblings.'
    }
    return kept, report


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('input', type=Path, help='输入 .json 或 .json.gz')
    parser.add_argument('-o', '--output', type=Path, help='输出 .json 或 .json.gz，自动创建目录')
    parser.add_argument('--step-index', type=int, default=1, help='筛选后第几个 step，从 1 开始（默认 1）')
    parser.add_argument('--step-name', help='按名称子串筛选；例如 --scope model-step --step-name DECODE')
    parser.add_argument('--pid', help='用于选择 CPU 调用的 pid')
    parser.add_argument('--scope', choices=('scheduler-step', 'forward', 'model-step'), default='scheduler-step',
                        help='scheduler-step=一轮调度循环（默认）；forward=run_batch；model-step=内部模型调用')
    parser.add_argument('--step-end', choices=('pop-and-process', 'iteration'), default='pop-and-process',
                        help='scheduler step 结束点：pop 返回（默认），或下一次 prefetch 前的最后调用')
    parser.add_argument('--report', type=Path, help='可选：输出 CPU/GPU 边界及最后 kernel 的 JSON 核查报告')
    parser.add_argument('--list-steps', action='store_true', help='仅列出可选 step，不生成输出')
    args = parser.parse_args()
    if args.step_index < 1:
        parser.error('--step-index 必须大于 0')
    if not args.list_steps and args.output is None:
        parser.error('请用 --output 指定输出文件')
    try:
        opener = gzip.open if args.input.suffix == '.gz' else open
        with opener(args.input, 'rt', encoding='utf-8') as source:
            document = json.load(source)
        events = document.get('traceEvents') if isinstance(document, dict) else document
        if not isinstance(events, list) or any(not isinstance(e, dict) for e in events):
            raise ValueError('输入必须是 traceEvents 对象或事件数组')
        steps = find_steps(events, args.step_name, args.pid, args.scope, args.step_end)
        if args.list_steps:
            for index, step in enumerate(steps, 1):
                print(f'{index}: {step["name"]}  pid={step.get("pid")}  '
                      f'ts={step["ts"]} us  dur={step["dur"]} us')
            return
        if args.step_index > len(steps):
            raise ValueError(f'仅有 {len(steps)} 个可选 step，无法选择第 {args.step_index} 个')
        for destination in (args.output, args.report):
            if destination is not None and destination.exists():
                raise ValueError(f'输出已存在: {destination}')
        if args.report is not None and args.output.resolve() == args.report.resolve():
            raise ValueError('--report 与 --output 必须使用不同路径')
        step = steps[args.step_index - 1]
        root = model_forward_root(events, step) if args.scope == 'model-step' else step
        cropped, report = extract_events(events, root)
        report.update(scope=args.scope, selected_index=args.step_index, selected_step=step,
                      step_count=len(steps))
        output = dict(document, traceEvents=cropped) if isinstance(document, dict) else cropped
        args.output.parent.mkdir(parents=True, exist_ok=True)
        # 排他创建同时防止覆盖输入、已有输出及并发创建的文件。
        with args.output.open('xb') as raw:
            if args.output.suffix == '.gz':
                import io
                with gzip.GzipFile(fileobj=raw, mode='wb', compresslevel=1) as compressed:
                    with io.TextIOWrapper(compressed, encoding='utf-8') as target:
                        json.dump(output, target, ensure_ascii=False, separators=(',', ':'))
            else:
                raw.write(json.dumps(output, ensure_ascii=False, separators=(',', ':')).encode('utf-8'))
        if args.report is not None:
            args.report.parent.mkdir(parents=True, exist_ok=True)
            with args.report.open('x', encoding='utf-8') as target:
                json.dump(report, target, ensure_ascii=False, indent=2)
        print(f'CPU root: {root["name"]}, dur={root["dur"]} us')
        print(f'GPU kernels: {report["kernel_count"]}, span={report["gpu_kernel_span_us"]} us')
        print(f'CPU→GPU flow events: {report["flow_event_count"]}')
        print(f'保留 step {args.step_index}/{len(steps)}: {step["name"]}')
        print(f'事件数: {len(events)} -> {len(cropped)}')
        print(f'输出: {args.output}')
    except (OSError, ValueError, EOFError) as exc:
        parser.exit(1, f'错误: {exc}\n')


if __name__ == '__main__':
    main()
