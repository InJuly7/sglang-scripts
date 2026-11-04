"""Build paired static EPLB/LPLB artifacts for pod2: 8 nodes, EP32, 64 replicas."""

import argparse
import importlib.util
import json
from pathlib import Path

import torch

from sglang.srt.eplb.eplb_algorithms.deepseek import rebalance_experts


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--counts", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    args = parser.parse_args()
    torch.set_num_threads(4)
    observations = torch.load(args.counts, map_location="cpu", weights_only=True)
    counts = observations["logical_count"]
    if counts.ndim == 3:
        counts = counts.sum(0)
    if counts.ndim != 2 or not torch.isfinite(counts).all() or (counts < 0).any():
        raise ValueError("Expected finite nonnegative [layers, experts] counts")
    layer_totals = counts.sum(1)
    if not (layer_totals > 0).any():
        raise ValueError("No expert tokens were recorded")
    # Dense-only layers have no routed observations but still occupy layout rows.
    balance_counts = counts.clone()
    balance_counts[layer_totals == 0] = 1
    mapping, _, _ = rebalance_experts(
        weight=balance_counts,
        num_replicas=counts.shape[1] + 64,
        num_groups=1,
        num_nodes=8,
        num_gpus=32,
        enable_hierarchical=False,
    )
    args.output_dir.mkdir(parents=True, exist_ok=True)
    layout = args.output_dir / "static_mapping.pt"
    output = args.output_dir / "static_lp_probabilities.pt"
    torch.save({"physical_to_logical_map": mapping}, layout)
    source = Path("/public/home/maxiao1/sglang-das/benchmark/eplb/prepare_static_lp.py")
    spec = importlib.util.spec_from_file_location("prepare_static_lp", source)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    module.prepare(layout, args.counts, 32, output)
    (args.output_dir / "protocol.json").write_text(
        json.dumps(
            dict(
                counts_file=str(args.counts.resolve()),
                input_tokens=112640,
                output_tokens=1024,
                calibration_per_dp_bs=list(range(1, 8)),
                global_concurrency=[32 * bs for bs in range(1, 8)],
                num_prompts=[4 * 32 * bs for bs in range(1, 8)],
                total_measured_prompts=sum(4 * 32 * bs for bs in range(1, 8)),
                aggregation="Summed logical expert counts over the complete BS1-7 sweep",
                nnodes=8,
                devices_per_node=4,
                ep_size=32,
                redundant_experts=64,
                hierarchical_placement=False,
                zero_count_layers=(layer_totals == 0).nonzero().flatten().tolist(),
            ),
            indent=2,
        )
        + "\n"
    )
    print(f"EPLB: {layout}")
    print(f"LPLB: {output}")


if __name__ == "__main__":
    main()
