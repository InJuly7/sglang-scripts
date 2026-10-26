"""GLM-5.3 decode KV budget; physical bytes, one GPU / DP replica.

Calibrate against an existing pool and measured free VRAM so shared weights,
allocator reservations and communication buffers are not counted twice.
Capacity estimates hold graph/batch/model settings fixed and require peak validation.
"""

import argparse
import json
from pathlib import Path

GIB = 1 << 30
PAGE = 64


def pool_bytes(tokens: int, target_index_layers: int) -> int:
    if tokens < 0 or tokens % PAGE:
        raise ValueError("tokens must be nonnegative and page-aligned")
    if tokens == 0:
        return 0
    # Target: 78 MLA layers + selected Index-K layers. Draft: one of each.
    persistent = (tokens + PAGE) * (79 * 656 + (target_index_layers + 1) * 132)
    pages = (tokens + PAGE + 1) // PAGE
    # Each pool owns ONE BF16 128-dim workspace and int32 claim/page.
    workspaces = 2 * pages * (PAGE * 128 * 2 + 4)
    return persistent + workspaces


def max_tokens(budget_bytes: int, index_layers: int) -> int:
    lo, hi = 0, max(0, budget_bytes) // PAGE + 1
    while lo + 1 < hi:
        mid = (lo + hi) // 2
        if pool_bytes(mid * PAGE, index_layers) <= budget_bytes:
            lo = mid
        else:
            hi = mid
    return lo * PAGE


def analyze(config: dict) -> dict:
    old_pool = pool_bytes(config["baseline_tokens"], 78) / GIB
    stages = []
    for stage in config["stages"]:
        # Free-memory values must come from stages where both baseline pools exist.
        budget = old_pool + stage["free_gib"] - stage["reserve_gib"]
        stages.append({**stage, "pool_budget_gib": budget})
    if not stages:
        raise ValueError("at least one measured stage is required")
    limiting = min(stages, key=lambda s: s["pool_budget_gib"])
    budget_bytes = max(0, int(limiting["pool_budget_gib"] * GIB))
    n = max_tokens(budget_bytes, 21)
    return {
        "units": "per GPU / per DP replica; GiB=2^30 bytes",
        "baseline_pool_gib": old_pool,
        "reused_pool_at_baseline_tokens_gib": pool_bytes(config["baseline_tokens"], 21) / GIB,
        "saved_gib_at_baseline_tokens": (pool_bytes(config["baseline_tokens"], 78)
                                           - pool_bytes(config["baseline_tokens"], 21)) / GIB,
        "new_bytes_per_token_including_draft_and_workspaces":
            79 * 656 + 22 * 132 + 2 * (256 + 4 / PAGE),
        "stages": stages,
        "limiting_stage": limiting["name"],
        "estimated_tokens_per_gpu": n,
        "estimated_pool_gib": pool_bytes(n, 21) / GIB,
        "validated_safe_capacity": False,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("config", type=Path)
    args = parser.parse_args()
    print(json.dumps(analyze(json.loads(args.config.read_text())), indent=2, ensure_ascii=False))
