#!/usr/bin/env python3
"""Convert bench_decode.sh JSONL results to Excel using only Python's stdlib."""
import argparse
import json
import math
from pathlib import Path
import re
import zipfile
from xml.sax.saxutils import escape

COLUMNS = [
    'per_dp_bs', 'global_concurrency', 'completed', 'duration_s',
    'input_tokens', 'output_tokens', 'output_tok_s', 'request_s', 'accept_length',
    'mean_tpot_ms', 'median_tpot_ms', 'p90_tpot_ms', 'p95_tpot_ms', 'p99_tpot_ms',
    'mean_ttft_ms', 'median_ttft_ms', 'p90_ttft_ms', 'p95_ttft_ms', 'p99_ttft_ms',
    'mean_itl_ms', 'median_itl_ms', 'p90_itl_ms', 'p95_itl_ms', 'p99_itl_ms',
    'mean_e2e_latency_ms', 'median_e2e_latency_ms', 'p90_e2e_latency_ms',
    'p95_e2e_latency_ms', 'p99_e2e_latency_ms',
]
FIELD_MAP = {
    'global_concurrency': 'max_concurrency', 'duration_s': 'duration',
    'input_tokens': 'random_input_len', 'output_tokens': 'random_output_len',
    'output_tok_s': 'output_throughput', 'request_s': 'request_throughput',
}
NS = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'
REL = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'
PKG = 'http://schemas.openxmlformats.org/package/2006/relationships'


def column_name(number):
    result = ''
    while number:
        number, digit = divmod(number - 1, 26)
        result = chr(65 + digit) + result
    return result


def read_rows(folder):
    sources = []
    for path in folder.glob('*.jsonl'):
        match = re.fullmatch(r'perdp(\d+)_global(\d+)\.jsonl', path.name)
        if not match:
            raise ValueError(f'Unexpected JSONL filename: {path}')
        sources.append((int(match[1]), int(match[2]), path))
    if not sources:
        raise ValueError(f'No JSONL files found in {folder}')
    rows = []
    for per_dp, concurrency, path in sorted(sources):
        with path.open(encoding='utf-8') as source:
            for line_number, line in enumerate(source, 1):
                if not line.strip():
                    continue
                record = json.loads(line)
                if record['max_concurrency'] != concurrency:
                    raise ValueError(f'Concurrency mismatch: {path}:{line_number}')
                row = [per_dp if name == 'per_dp_bs' else record[FIELD_MAP.get(name, name)]
                       for name in COLUMNS]
                if not all(isinstance(value, (int, float)) and math.isfinite(value)
                           for value in row):
                    raise ValueError(f'Invalid numeric value: {path}:{line_number}')
                rows.append(row)
    if not rows:
        raise ValueError('JSONL files contain no records')
    return rows, len(sources)


def write_excel(output, rows, columns=None, integer_columns=None, full_precision=False):
    columns = COLUMNS if columns is None else columns
    integer_columns = {1, 2, 3, 5, 6, 9} if integer_columns is None else integer_columns
    xml_rows = []
    for row_number, values in enumerate([columns] + rows, 1):
        cells = []
        for col_number, value in enumerate(values, 1):
            ref = f'{column_name(col_number)}{row_number}'
            if isinstance(value, str):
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
    with zipfile.ZipFile(output, 'w', zipfile.ZIP_DEFLATED) as archive:
        for name, xml in parts.items():
            archive.writestr(name, '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' + xml)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder', type=Path, help='Folder containing perdp*_global*.jsonl')
    parser.add_argument('-o', '--output', type=Path, help='Default: FOLDER/benchmark_summary.xlsx')
    args = parser.parse_args()
    rows, count = read_rows(args.folder)
    output = args.output or args.folder / 'benchmark_summary.xlsx'
    write_excel(output, rows)
    print(f'{output.resolve()}: {count} JSONL files, {len(rows)} rows, {len(COLUMNS)} columns')


if __name__ == '__main__':
    main()
