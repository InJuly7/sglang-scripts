#!/usr/bin/env python3
"""将 EPLB stat .pt 导出为两张表。依赖：torch；其余仅使用 Python 标准库。

用法：python3 export_eplb_excel.py input.pt [-o output.xlsx]
默认保存到当前目录的 codex-output/eplb-export/，不会修改输入文件。
"""
import argparse
from pathlib import Path
from xml.sax.saxutils import escape
from zipfile import ZIP_DEFLATED, ZipFile

import torch

NS = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'


def column(number):
    result = ''
    while number:
        number, digit = divmod(number - 1, 26)
        result = chr(65 + digit) + result
    return result


def sheet_xml(rows, widths, freeze, heatmap=None):
    parts = [f'<worksheet xmlns="{NS}">', '<sheetViews><sheetView workbookViewId="0" showGridLines="0">',
             f'<pane xSplit="{freeze}" ySplit="5" topLeftCell="{column(freeze+1)}6" activePane="bottomRight" state="frozen"/>',
             '</sheetView></sheetViews><sheetFormatPr defaultRowHeight="25"/><cols>']
    for start, end, width in widths:
        parts.append(f'<col min="{start}" max="{end}" width="{width}" customWidth="1"/>')
    parts.append('</cols><sheetData>')
    for index, row in enumerate(rows, 1):
        parts.append(f'<row r="{index}" ht="{30 if index == 5 else 25}" customHeight="1">')
        for j, value in enumerate(row, 1):
            if value is None:
                continue
            style = 1 if index == 2 else 2 if index == 5 else 3 if index >= 6 and index % 2 == 0 else 0
            if isinstance(value, int) and index >= 6:
                style = 4
            address = f'{column(j)}{index}'
            if isinstance(value, int):
                parts.append(f'<c r="{address}" s="{style}"><v>{value}</v></c>')
            else:
                parts.append(f'<c r="{address}" s="{style}" t="inlineStr"><is><t xml:space="preserve">{escape(str(value))}</t></is></c>')
        parts.append('</row>')
    parts.append('</sheetData>')
    if heatmap:
        parts.append(f'<conditionalFormatting sqref="{heatmap}"><cfRule type="colorScale" priority="1"><colorScale>'
                     '<cfvo type="min"/><cfvo type="percentile" val="90"/><cfvo type="max"/>'
                     '<color rgb="FFFFFFFF"/><color rgb="FFE4D5A6"/><color rgb="FFD98339"/>'
                     '</colorScale></cfRule></conditionalFormatting>')
    parts.append('</worksheet>')
    return ''.join(parts)


def export(source, output):
    payload = torch.load(source, weights_only=True, map_location='cpu')
    if not isinstance(payload, dict) or not isinstance(payload.get('logical_count'), torch.Tensor):
        raise ValueError('输入必须包含 logical_count Tensor')
    counts = payload['logical_count']
    if counts.ndim != 2 or not all(counts.shape):
        raise ValueError(f'logical_count 应为非空二维 [层数, 专家数]，实际 {tuple(counts.shape)}')
    data = counts.tolist()
    if any(type(v) is not int or v < 0 for row in data for v in row):
        raise ValueError('logical_count 必须是非负整数计数')
    layers, experts = counts.shape
    if layers > 1048571 or experts > 16383:
        raise ValueError('数据超过 Excel 行列限制')
    top = [[], [f'{source.stem} 每层 Top 24 专家'],
           ['按计数降序；专家号:计数(占比%)；占比以本层全部专家总计数为分母。'],
           ['显示累计命中最高的 24 个专家；并列时专家号升序；全零层留空。'],
           ['Layer', 'TopK'] + [f'第 {i+1} 位' for i in range(24)]]
    raw = [[], ['EPLB 原始逻辑专家计数'], [f'来源：{source}'],
           [f'logical_count: [{layers}, {experts}], {counts.dtype}；层和专家编号从 0 开始；计数未归一化。'],
           ['层索引'] + [f'专家 {i}' for i in range(experts)]]
    for layer, row in enumerate(data):
        total = sum(row)
        ranked = sorted(enumerate(row), key=lambda pair: (-pair[1], pair[0]))[:24] if total else []
        values = [f'{expert}:{value:,}({value/total*100:.2f}%)' for expert, value in ranked]
        top.append([f'layer {layer}', len(ranked)] + values + [None] * (24 - len(values)))
        raw.append([layer] + row)
    styles = f'''<styleSheet xmlns="{NS}">
<fonts count="3"><font><sz val="11"/><name val="Arial"/></font><font><b/><sz val="16"/><name val="Arial"/></font><font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Arial"/></font></fonts>
<fills count="4"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF243C5A"/><bgColor indexed="64"/></patternFill></fill><fill><patternFill patternType="solid"><fgColor rgb="FFF2F5F9"/><bgColor indexed="64"/></patternFill></fill></fills>
<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
<cellXfs count="5"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1"><alignment vertical="center"/></xf><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/><xf numFmtId="0" fontId="2" fillId="2" borderId="0" xfId="0" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf><xf numFmtId="0" fontId="0" fillId="3" borderId="0" xfId="0" applyAlignment="1"><alignment vertical="center"/></xf><xf numFmtId="3" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1" applyAlignment="1"><alignment vertical="center"/></xf></cellXfs>
<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>'''
    files = {
        '[Content_Types].xml': '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>' + ''.join(f'<Override PartName="/xl/worksheets/sheet{i}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>' for i in (1, 2)) + '</Types>',
        '_rels/.rels': '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>',
        'xl/workbook.xml': f'<workbook xmlns="{NS}" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="统计概览" sheetId="1" r:id="rId1"/><sheet name="原始专家计数" sheetId="2" r:id="rId2"/></sheets></workbook>',
        'xl/_rels/workbook.xml.rels': '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' + ''.join(f'<Relationship Id="rId{i}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet{i}.xml"/>' for i in (1, 2)) + '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>',
        'xl/styles.xml': styles,
        'xl/worksheets/sheet1.xml': sheet_xml(top, [(1, 1, 14), (2, 2, 9), (3, 26, 30)], 2),
        'xl/worksheets/sheet2.xml': sheet_xml(raw, [(1, 1, 14), (2, experts+1, 15)], 1, f'B6:{column(experts+1)}{layers+5}'),
    }
    output.parent.mkdir(parents=True, exist_ok=True)
    with ZipFile(output, 'w', ZIP_DEFLATED) as archive:
        for name, content in files.items():
            archive.writestr(name, '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' + content)
    print(f'已生成：{output}；{layers} 层 × {experts} 专家，总命中 {sum(map(sum, data)):,}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('input', type=Path, help='EPLB stat .pt 文件')
    parser.add_argument('-o', '--output', type=Path, help='输出 .xlsx 路径')
    args = parser.parse_args()
    source = args.input.expanduser().resolve()
    output = (args.output or Path.cwd() / 'codex-output' / 'eplb-export' / f'{source.stem}.xlsx').expanduser().resolve()
    if output == source or output.suffix.lower() != '.xlsx':
        parser.error('输出必须是独立的 .xlsx 文件')
    export(source, output)


if __name__ == '__main__':
    main()
