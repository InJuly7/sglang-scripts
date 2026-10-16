#!/usr/bin/env python3
"""Export shared-prefix benchmarks; recover experiment settings from paired logs."""
import argparse
import json
from pathlib import Path
import re
from jsonl_to_excel import write_excel

COLUMNS = [
    '并发', '成功请求', '耗时_s', '输入_tokens', '缓存_tokens', '输出_tokens',
    '新输入吞吐_tok_s', '总输入吞吐_tok_s', '请求_s',
    'mean_ttft_ms', 'median_ttft_ms', 'p90_ttft_ms', 'p95_ttft_ms', 'p99_ttft_ms',
    'mean_e2e_ms', 'median_e2e_ms', 'p90_e2e_ms', 'p95_e2e_ms', 'p99_e2e_ms',
]


def read_rows(folder):
    files = sorted(folder.glob('*.jsonl'),
                   key=lambda p: int(re.fullmatch(r'global(\d+)_\d+\.jsonl', p.name)[1]))
    if not files:
        raise ValueError(f'No JSONL files in {folder}')
    rows = []
    for path in files:
        log = path.with_suffix('.log').read_text(encoding='utf-8')
        settings = {}
        for name in ['gsp_system_prompt_len', 'gsp_question_len', 'gsp_output_len']:
            matches = re.findall(rf'\b{name}=(\d+)\b', log)
            if not matches or len(set(matches)) != 1:
                raise ValueError(f'Missing or conflicting {name} in {path.with_suffix(".log")}')
            settings[name] = int(matches[0])
        prefix = settings['gsp_system_prompt_len']
        new_input = settings['gsp_question_len']
        input_len = prefix + new_input
        output_len = settings['gsp_output_len']
        if input_len <= 0:
            raise ValueError('Input length must be positive')
        with path.open(encoding='utf-8') as source:
            for line in source:
                if not line.strip():
                    continue
                r = json.loads(line)
                concurrency = int(re.fullmatch(r'global(\d+)_\d+\.jsonl', path.name)[1])
                assert r['max_concurrency'] == concurrency, path
                rows.append([
                    r['max_concurrency'], r['completed'], r['duration'],
                    input_len, prefix, output_len,
                    new_input * r['request_throughput'], r['input_throughput'],
                    r['request_throughput'], r['mean_ttft_ms'],
                    r['median_ttft_ms'], r['p90_ttft_ms'],
                    r['p95_ttft_ms'], r['p99_ttft_ms'],
                    r['mean_e2e_latency_ms'], r['median_e2e_latency_ms'],
                    r['p90_e2e_latency_ms'], r['p95_e2e_latency_ms'],
                    r['p99_e2e_latency_ms'],
                ])
    if not rows:
        raise ValueError('No benchmark records')
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder', type=Path)
    parser.add_argument('-o', '--output', type=Path)
    args = parser.parse_args()
    rows = read_rows(args.folder)
    output = args.output or args.folder / 'benchmark_summary.xlsx'
    write_excel(output, rows, columns=COLUMNS, integer_columns={1, 2, 4, 5, 6})
    print(f'{output.resolve()}: {len(rows)} rows, {len(COLUMNS)} columns')


if __name__ == '__main__':
    main()
