"""Generate static EPLB placement and LP weights, or reuse an existing placement."""

import argparse
import importlib.util
import json
from pathlib import Path

import numpy as np
import torch
from scipy.optimize import linprog


def load_counts(counts_path: Path) -> torch.Tensor:
    observations = torch.load(counts_path, map_location="cpu", weights_only=True)
    counts = observations.get("logical_count", observations.get("logical_counts"))
    if not isinstance(counts, torch.Tensor) or counts.ndim not in (2, 3):
        raise ValueError(
            "logical_count must have shape [layers, experts] or [steps, layers, experts]"
        )
    counts = counts.double()
    if not bool(torch.isfinite(counts).all() and (counts >= 0).all()):
        raise ValueError("Expert counts must be finite and nonnegative")
    if counts.ndim == 3:
        counts = counts.sum(dim=0)
    if min(counts.shape) <= 0:
        raise ValueError("Expert count dimensions must be nonempty")
    if not bool(torch.isfinite(counts.sum(dim=1)).all()):
        raise ValueError("Aggregated expert counts overflowed")
    return counts


def generate_layout(
    counts_path: Path,
    layout_output: Path,
    ep_size: int,
    redundant_experts: int,
    num_nodes: int,
    num_groups: int,
    hierarchical: bool,
):
    counts = load_counts(counts_path)
    num_physical = counts.shape[1] + redundant_experts
    if redundant_experts < 0:
        raise ValueError("Redundant expert count must be nonnegative")
    if ep_size <= 0 or num_physical % ep_size:
        raise ValueError("Physical experts must divide evenly among positive EP ranks")
    if num_nodes <= 0 or ep_size % num_nodes:
        raise ValueError("EP size must be divisible by a positive node count")
    if num_groups <= 0 or counts.shape[1] % num_groups:
        raise ValueError("Logical experts must be divisible by a positive group count")
    if hierarchical and num_groups % num_nodes:
        raise ValueError("Hierarchical placement requires groups divisible by nodes")

    # Only relative demand matters. Normalize before the EPLB float32 cast;
    # use uniform placeholders for unobserved layers, including dense layers.
    totals = counts.sum(dim=1, keepdim=True)
    balance_counts = counts / torch.where(totals > 0, totals, 1)
    balance_counts[totals.squeeze(1) == 0] = 1 / counts.shape[1]
    # Load the repository's torch-only algorithm without importing the server
    # package and its optional inference dependencies on this CPU workflow.
    algorithm_path = (
        Path(__file__).resolve().parents[2]
        / "python/sglang/srt/eplb/eplb_algorithms/deepseek.py"
    )
    if not algorithm_path.is_file():
        # Also support the sglang-scripts/feat/eplb-lplb location.
        algorithm_path = (
            Path(__file__).resolve().parents[2]
            / "code/sglang-das/python/sglang/srt/eplb/eplb_algorithms/deepseek.py"
        )
    spec = importlib.util.spec_from_file_location(
        "offline_eplb_deepseek", algorithm_path
    )
    algorithm = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(algorithm)
    mapping, _, _ = algorithm.rebalance_experts(
        weight=balance_counts,
        num_replicas=num_physical,
        num_groups=num_groups,
        num_nodes=num_nodes,
        num_gpus=ep_size,
        enable_hierarchical=hierarchical,
    )
    layout_output.parent.mkdir(parents=True, exist_ok=True)
    torch.save({"physical_to_logical_map": mapping}, layout_output)
    print(json.dumps({"layout": str(layout_output)}))


def prepare(layout_path: Path, counts_path: Path, ep_size: int, output: Path):
    layout = torch.load(layout_path, map_location="cpu", weights_only=True)
    mapping = layout["physical_to_logical_map"]
    counts = load_counts(counts_path)
    if not isinstance(mapping, torch.Tensor) or mapping.ndim != 2:
        raise ValueError("physical_to_logical_map must be a [layers, physical] tensor")
    if mapping.dtype not in (torch.int32, torch.int64):
        raise ValueError("physical_to_logical_map must contain integer expert IDs")
    num_layers, num_physical = mapping.shape
    num_logical = counts.shape[1]
    if min(num_layers, num_physical, num_logical) <= 0:
        raise ValueError("Expert layout and count dimensions must be nonempty")
    if counts.shape[0] != num_layers:
        raise ValueError("Expert counts and layout must have the same number of layers")
    if ep_size <= 0 or num_physical % ep_size:
        raise ValueError("Physical experts must divide evenly among positive EP ranks")
    if bool(((mapping < 0) | (mapping >= num_logical)).any()):
        raise ValueError("Physical layout contains an out-of-range logical expert ID")

    num_local = num_physical // ep_size
    physical_ids = np.arange(num_physical)
    upper = np.zeros((ep_size, num_physical + 1), dtype=np.float64)
    upper[physical_ids // num_local, physical_ids] = 1
    upper[:, -1] = -1
    objective = np.zeros(num_physical + 1)
    objective[-1] = 1
    rows, masses = [], []
    for layer, physical in enumerate(mapping):
        owners = physical.numpy()
        demand = counts[layer].numpy()
        demand = (
            demand / demand.sum()
            if demand.sum()
            else np.ones(num_logical) / num_logical
        )
        copies = np.bincount(owners, minlength=num_logical)
        if np.any(copies == 0):
            raise ValueError(
                f"Layer {layer} has a logical expert without any physical replica"
            )
        equality = np.zeros((num_logical, num_physical + 1), dtype=np.float64)
        equality[owners, physical_ids] = 1
        solution = linprog(
            objective,
            A_ub=upper,
            b_ub=np.zeros(ep_size),
            A_eq=equality,
            b_eq=demand,
            bounds=(0, None),
            method="highs",
        )
        if not solution.success:
            raise RuntimeError(f"LP failed at layer {layer}: {solution.message}")
        mass = solution.x[:-1]
        residual = float(np.max(np.abs(equality[:, :-1] @ mass - demand)))
        if not np.isfinite(mass).all() or np.any(mass < 0) or residual > 1e-7:
            raise RuntimeError(
                f"Invalid LP result at layer {layer}: residual={residual}"
            )
        uniform = demand[owners] / copies[owners]
        masses.append(torch.from_numpy(mass).float())
        rows.append(
            {
                "layer": layer,
                "max_rank_fraction_lp": float(
                    mass.reshape(ep_size, num_local).sum(axis=1).max()
                ),
                "max_rank_fraction_uniform_replicas": float(
                    uniform.reshape(ep_size, num_local).sum(axis=1).max()
                ),
                "equality_residual": residual,
            }
        )
    output.parent.mkdir(parents=True, exist_ok=True)
    torch.save(
        {"physical_to_logical_map": mapping, "physical_mass": torch.stack(masses)},
        output,
    )
    output.with_suffix(".json").write_text(
        json.dumps(
            {
                "ep_size": ep_size,
                "method": "Offline exact LP over existing replicas; minimize maximum rank token mass.",
                "limitation": "Uses historical counts; does not optimize network locality or future workload drift.",
                "layers": rows,
            },
            indent=2,
        )
        + "\n"
    )
    print(json.dumps({"layers": num_layers, "artifact": str(output)}))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    placement = parser.add_mutually_exclusive_group(required=True)
    placement.add_argument(
        "--layout",
        type=Path,
        help="Existing PT containing physical_to_logical_map; keep placement unchanged",
    )
    placement.add_argument(
        "--layout-output", type=Path, help="Generate a new EPLB layout PT at this path"
    )
    parser.add_argument(
        "--redundant-experts",
        type=int,
        help="Number of extra physical replicas; required with --layout-output",
    )
    parser.add_argument("--num-nodes", type=int, default=1)
    parser.add_argument("--num-groups", type=int, default=1)
    parser.add_argument(
        "--hierarchical",
        action="store_true",
        help="Use DeepSeek hierarchical placement instead of global placement",
    )
    parser.add_argument(
        "--counts",
        type=Path,
        required=True,
        help="EPLB recorder PT containing logical_count",
    )
    parser.add_argument("--ep-size", type=int, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.layout_output is not None and args.redundant_experts is None:
        parser.error(
            "--layout-output requires --redundant-experts (use 0 for no extra replicas)"
        )
    if args.layout is not None and (
        args.redundant_experts is not None
        or args.hierarchical
        or args.num_nodes != 1
        or args.num_groups != 1
    ):
        parser.error("Placement generation options require --layout-output")
    layout_path = args.layout if args.layout is not None else args.layout_output
    paths = [args.counts, layout_path, args.output, args.output.with_suffix(".json")]
    if len({path.resolve() for path in paths}) != len(paths):
        parser.error("Counts, layout, LP output and JSON report paths must be distinct")
    torch.set_num_threads(4)
    if args.layout_output is not None:
        generate_layout(
            args.counts,
            args.layout_output,
            args.ep_size,
            args.redundant_experts,
            args.num_nodes,
            args.num_groups,
            args.hierarchical,
        )
    prepare(layout_path, args.counts, args.ep_size, args.output)


if __name__ == "__main__":
    main()
