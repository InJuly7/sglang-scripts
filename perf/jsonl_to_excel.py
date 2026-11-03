#!/usr/bin/env python3
"""Export benchmark JSONL folders to Excel (stdlib only)."""
import argparse
import json
import math
from pathlib import Path
import re
import zipfile
from xml.sax.saxutils import escape

DECODE_COLUMNS = [
    'Input tokens', 'Generated tokens', 'Per-DP BS', 'Concurrency',
    'Completed', 'Duration(s)', 'Output tok/s', 'Total tok/s',
    'Mean TPOT(ms)', 'Median TPOT(ms)', 'P90 TPOT(ms)', 'P99 TPOT(ms)',
    'P99 ITL(ms)', 'Request throughput (req/s)', 'Peak concurrent requests',
    'Traffic request rate', 'random_range_ratio', 'Accept length',
]
PREFILL_COLUMNS = [
    '并发', '成功请求', '耗时_s', '输入_tokens', '缓存_tokens', '输出_tokens',
    '新输入吞吐_tok_s', '总输入吞吐_tok_s', 'Request throughput (req/s)',
    'mean_ttft_ms', 'median_ttft_ms', 'p90_ttft_ms', 'p95_ttft_ms', 'p99_ttft_ms',
    'mean_e2e_ms', 'median_e2e_ms', 'p90_e2e_ms', 'p95_e2e_ms', 'p99_e2e_ms',
]
COLUMNS = {'decode': DECODE_COLUMNS, 'prefill': PREFILL_COLUMNS}
INTEGER_COLUMNS = {'decode': {1, 2, 4, 5, 15}, 'prefill': {1, 2, 4, 5, 6}}


def log_number(log, *names):
    """Read a setting from bench.sh summaries or argparse Namespace output."""
    for name in names:
        matches = re.findall(rf'\b{re.escape(name)}=(\d+(?:\.\d+)?)\b', log)
        if matches:
            if len(set(matches)) != 1:
                raise ValueError(f'Conflicting {name} in paired log')
            value = float(matches[0])
            return int(value) if value.is_integer() else value
    return None


def token_lengths(record, log):
    dataset = record.get('dataset_name')
    if dataset is None:
        match = re.search(r"\bdataset_name=['\"]([^'\"]+)['\"]", log)
        dataset = match[1] if match else None
    prefix = record.get('gsp_system_prompt_len')
    if dataset == 'generated-shared-prefix' or (
        dataset is None and (prefix is not None or 'gsp_system_prompt_len=' in log)
    ):
        if prefix is None:
            prefix = log_number(log, 'gsp_system_prompt_len')
        question = record.get('gsp_question_len')
        if question is None:
            question = log_number(log, 'gsp_question_len')
        output = record.get('gsp_output_len')
        if output is None:
            output = log_number(log, 'gsp_output_len')
        if None in (prefix, question, output):
            raise ValueError('Missing GSP token lengths in JSONL / paired .log')
        return prefix + question, prefix, output
    prefix = record.get('random_ids_raw_shared_prefix_len')
    if prefix is None:
        prefix = log_number(log, 'shared_prefix', 'random_ids_raw_shared_prefix_len')
    if prefix is None and dataset == 'random-ids-raw':
        raise ValueError('Missing shared prefix length in JSONL / paired .log')
    return record['random_input_len'], prefix or 0, record['random_output_len']


def make_row(record, path, log, mode, dp_size):
    input_len, prefix, output_len = token_lengths(record, log)
    concurrency = record['max_concurrency']
    if mode == 'decode':
        per_dp = record.get('per_dp_bs')
        match = re.search(r'(?:^|_)perdp(\d+)(?:_|$)', path.stem)
        if per_dp is None and match:
            per_dp = int(match[1])
        if per_dp is None:
            match = re.search(r'(?:^|_)dp(\d+)(?:_|$)', path.stem)
            size = dp_size or record.get('dp_size') or (int(match[1]) if match else None)
            if size is not None:
                if size <= 0:
                    raise ValueError('DP size must be positive')
                per_dp = concurrency / size
        rate = record.get('request_rate')
        # Excel numeric cells cannot store infinity; preserve it as text.
        if isinstance(rate, (int, float)) and math.isinf(rate):
            rate = str(rate)
        return [
            input_len, output_len, per_dp, concurrency, record['completed'],
            record['duration'], record['output_throughput'], record['total_throughput'],
            record['mean_tpot_ms'], record['median_tpot_ms'], record['p90_tpot_ms'],
            record['p99_tpot_ms'], record['p99_itl_ms'], record['request_throughput'],
            record.get('max_concurrent_requests', record.get('peak_concurrent_requests')),
            rate, record.get('random_range_ratio'), record.get('accept_length'),
        ]
    if input_len <= 0 or not 0 <= prefix <= input_len:
        raise ValueError('Invalid input / shared prefix token lengths')
    return [
        concurrency, record['completed'], record['duration'], input_len, prefix,
        output_len, (input_len - prefix) * record['request_throughput'],
        record['input_throughput'], record['request_throughput'],
        *[record[f'{stat}_ttft_ms'] for stat in ('mean', 'median', 'p90', 'p95', 'p99')],
        *[record[f'{stat}_e2e_latency_ms'] for stat in ('mean', 'median', 'p90', 'p95', 'p99')],
    ]


def read_rows(folder, mode, dp_size=None):
    if not folder.is_dir():
        raise ValueError(f'Not a directory: {folder}')
    files = sorted(folder.glob('*.jsonl'))
    if not files:
        raise ValueError(f'No JSONL files found in {folder}')
    rows = []
    for path in files:
        log_path = path.with_suffix('.log')
        log = log_path.read_text(encoding='utf-8') if log_path.exists() else ''
        with path.open(encoding='utf-8') as source:
            for line_number, line in enumerate(source, 1):
                if not line.strip():
                    continue
                try:
                    record = json.loads(line)
                    if not isinstance(record, dict):
                        raise ValueError('Expected a JSON object')
                    row = make_row(record, path, log, mode, dp_size)
                    for value in row:
                        if value is not None and not isinstance(value, str):
                            if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
                                raise ValueError(f'Invalid numeric value: {value!r}')
                    rows.append(row)
                except (KeyError, TypeError, ValueError) as error:
                    raise ValueError(f'{path}:{line_number}: {error}') from error
    if not rows:
        raise ValueError('JSONL files contain no records')
    # Sort numerically by input/output length and global concurrency.
    concurrency_index = 3 if mode == 'decode' else 0
    input_index, output_index = (0, 1) if mode == 'decode' else (3, 5)
    rows.sort(key=lambda row: (row[input_index], row[output_index], row[concurrency_index]))
    return rows, len(files)


NS = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'
REL = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'
PKG = 'http://schemas.openxmlformats.org/package/2006/relationships'


def column_name(number):
    result = ''
    while number:
        number, digit = divmod(number - 1, 26)
        result = chr(65 + digit) + result
    return result


def write_excel(output, rows, columns, integer_columns, full_precision=False):
    xml_rows = []
    for row_number, values in enumerate([columns] + rows, 1):
        cells = []
        for col_number, value in enumerate(values, 1):
            ref = f'{column_name(col_number)}{row_number}'
            if value is None:
                cells.append(f'<c r="{ref}"/>')
            elif isinstance(value, str):
                style = 1 if row_number == 1 else 0
                cells.append(f'<c r="{ref}" s="{style}" t="inlineStr"><is><t>{escape(value)}</t></is></c>')
            else:
                style = 0 if full_precision or col_number in integer_columns else 2
                cells.append(f'<c r="{ref}" s="{style}"><v>{value}</v></c>')
        xml_rows.append(f'<row r="{row_number}">{"".join(cells)}</row>')
    end = f'{column_name(len(columns))}{len(rows) + 1}'
    widths = ''.join(f'<col min="{i}" max="{i}" width="{max(18, len(name)+2)}" customWidth="1"/>'
                     for i, name in enumerate(columns, 1))
    sheet = (f'<worksheet xmlns="{NS}"><dimension ref="A1:{end}"/>'
             '<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" '
             'activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>'
             f'<cols>{widths}</cols><sheetData>{"".join(xml_rows)}</sheetData>'
             f'<autoFilter ref="A1:{end}"/></worksheet>')
    styles = (f'<styleSheet xmlns="{NS}"><fonts count="2">'
              '<font><sz val="11"/><name val="Calibri"/></font>'
              '<font><b/><sz val="11"/><name val="Calibri"/></font></fonts>'
              '<fills count="2"><fill><patternFill patternType="none"/></fill>'
              '<fill><patternFill patternType="gray125"/></fill></fills>'
              '<borders count="1"><border/></borders><cellStyleXfs count="1">'
              '<xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
              '<cellXfs count="3"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
              '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
              '<xf numFmtId="4" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>'
              '</cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/>'
              '</cellStyles></styleSheet>')
    content_types = ('<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
                     '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
                     '<Default Extension="xml" ContentType="application/xml"/>')
    for part, kind in [('workbook.xml', 'sheet.main'), ('worksheets/sheet1.xml', 'worksheet'), ('styles.xml', 'styles')]:
        content_types += (f'<Override PartName="/xl/{part}" '
                          f'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.{kind}+xml"/>')
    parts = {
        '[Content_Types].xml': content_types + '</Types>',
        '_rels/.rels': f'<Relationships xmlns="{PKG}"><Relationship Id="rId1" Type="{REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>',
        'xl/workbook.xml': f'<workbook xmlns="{NS}" xmlns:r="{REL}"><sheets><sheet name="benchmark" sheetId="1" r:id="rId1"/></sheets></workbook>',
        'xl/_rels/workbook.xml.rels': f'<Relationships xmlns="{PKG}"><Relationship Id="rId1" Type="{REL}/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="{REL}/styles" Target="styles.xml"/></Relationships>',
        'xl/styles.xml': styles,
        'xl/worksheets/sheet1.xml': sheet,
    }
    output.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(output, 'w', zipfile.ZIP_DEFLATED) as archive:
        for name, xml in parts.items():
            archive.writestr(name, '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' + xml)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder', type=Path, help='Folder containing *.jsonl files')
    parser.add_argument('--mode', choices=('decode', 'prefill', 'e2e'), required=True)
    parser.add_argument('--dp-size', type=int, help='Decode DP size for Per-DP BS; otherwise use JSONL / filename')
    parser.add_argument('-o', '--output', type=Path, help='Default: codex-output/<mode>_summary.xlsx')
    args = parser.parse_args()
    if args.mode == 'e2e':
        parser.error('e2e columns are not defined yet; use decode or prefill')
    if args.dp_size is not None and args.dp_size <= 0:
        parser.error('--dp-size must be positive')
    try:
        rows, count = read_rows(args.folder, args.mode, args.dp_size)
        output = args.output or Path(__file__).resolve().parents[1] / 'codex-output' / f'{args.mode}_summary.xlsx'
        write_excel(output, rows, COLUMNS[args.mode], INTEGER_COLUMNS[args.mode])
    except (OSError, ValueError) as error:
        parser.error(str(error))
    print(f'{output.resolve()}: {count} JSONL files, {len(rows)} rows, {len(COLUMNS[args.mode])} columns')


if __name__ == '__main__':
    main()
