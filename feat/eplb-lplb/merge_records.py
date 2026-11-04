"""在 S2 容器运行，合并用户列出的七份 EPLB 原始计数。"""
import json
from pathlib import Path

import torch

directory = Path('/home/song/sglang-scripts/eplb/fakeprefill/records')
lengths = (4, 16, 32, 64, 110, 128, 256)
destination = directory / 'expert_distribution_recorder_16_32_64_110_128_256K_1K.pt'
if destination.exists():
    raise FileExistsError(f'目标已存在，未覆盖：{destination}')

merged = None
report = []
for length in lengths:
    path = directory / f'expert_distribution_recorder_{length}K_1K.pt'
    data = torch.load(path, weights_only=True, map_location='cpu')
    value = data['logical_count']
    if not isinstance(value, torch.Tensor) or value.ndim != 2:
        raise ValueError(f'{path.name}: logical_count 必须为二维 Tensor')
    if value.dtype != torch.int64 or (value < 0).any().item():
        raise ValueError(f'{path.name}: 需要非负 int64 计数，实际 {value.dtype}')
    if merged is None:
        merged = torch.zeros_like(value)
    if value.shape != merged.shape:
        raise ValueError(f'{path.name}: 形状不一致 {value.shape} != {merged.shape}')
    if (value > torch.iinfo(torch.int64).max - merged).any().item():
        raise OverflowError(f'{path.name}: 求和超过 int64 范围')
    merged.add_(value)
    total = sum(int(x) for x in value.flatten().tolist())
    report.append({'file': path.name, 'shape': list(value.shape), 'dtype': str(value.dtype), 'total': total})

# 单个文件的利用率不能直接相加；不为合并统计虚构该指标。
output = {'rank': 0, 'logical_count': merged, 'average_utilization_rate_over_window': None}
with destination.open('xb') as handle:
    torch.save(output, handle)
loaded = torch.load(destination, weights_only=True, map_location='cpu')
assert torch.equal(loaded['logical_count'], merged)
total = sum(int(x) for x in merged.flatten().tolist())
assert total == sum(item['total'] for item in report)
print(json.dumps({'inputs': report, 'output': str(destination), 'shape': list(merged.shape), 'dtype': str(merged.dtype), 'total': total, 'verified': True}, ensure_ascii=False, indent=2))
