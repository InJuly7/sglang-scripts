# 容器原脚本快照

来源：sglang_glm_mx:/home/glm5.3/int4/pd/。原脚本保持原样。

## p.sh

```bash
#!/usr/bin/env bash
set -euo pipefail

# All inference requests use local or private worker addresses.
export NO_PROXY="*" no_proxy="*"

# Standalone CP8/EP8 prefill; no shared shell configuration.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
NODE="$(printf '%s' "${1:-${SGLANG_NODE:-s7}}" | tr '[:upper:]' '[:lower:]')"
case "${NODE}" in
    s5)
        NODE_HOST=10.41.103.19
        NODE_IFNAME=enp10s0f4u1
        ;;
    s6)
        NODE_HOST=10.41.103.11
        NODE_IFNAME=enp10s0f4u2
        ;;
    s7)
        NODE_HOST=10.41.103.8
        NODE_IFNAME=enp10s0f4u1
        ;;
    s9)
        NODE_HOST=10.41.103.6
        NODE_IFNAME=enp10s0f4u2
        ;;
    *)
        echo "Usage: $0 [s5|s6|s7|s9]" >&2
        exit 1
        ;;
esac

HOST="${HOST:-${NODE_HOST}}"
SOCKET_IFNAME="${SOCKET_IFNAME:-${NODE_IFNAME}}"
IB_DEVICES="${IB_DEVICES:-mlx5_0,mlx5_1,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7}"
# Local INT4 weights; the launch command selects the W4A8 backend.
MODEL_PATH="${MODEL_PATH:-/model/GLM-5.3-Channel-INT4-w4a16}"
CODE_DIR="${CODE_DIR:-${SCRIPT_DIR}/sglang-das}"
# Use the verified native MQA barrier fix without changing image packages.
# LIGHTOP_OVERLAY="${LIGHTOP_OVERLAY:-${SCRIPT_DIR}/lightop-mqa-barrier-overlay}"
# export PYTHONPATH="${LIGHTOP_OVERLAY}:${CODE_DIR}/python${PYTHONPATH:+:${PYTHONPATH}}"
# if [[ ! -f "${LIGHTOP_OVERLAY}/lightop/op.cpython-310-x86_64-linux-gnu.so" ]]; then
#     echo "Verified LightOp library not found: ${LIGHTOP_OVERLAY}" >&2
#     exit 1
# fi
#
export PYTHONPATH="${CODE_DIR}/python${PYTHONPATH:+:${PYTHONPATH}}"

if [[ ! -f "${CODE_DIR}/python/sglang/__init__.py" ]]; then
    echo "SGLang source not found: ${CODE_DIR}" >&2
    exit 1
fi
if [[ ! -f "${MODEL_PATH}/config.json" ]]; then
    echo "Model config not found: ${MODEL_PATH}/config.json; set MODEL_PATH." >&2
    exit 1
fi

export NCCL_SOCKET_IFNAME="${NCCL_SOCKET_IFNAME:-${SOCKET_IFNAME}}"
export GLOO_SOCKET_IFNAME="${GLOO_SOCKET_IFNAME:-${SOCKET_IFNAME}}"

# Keep deployment-specific IB selection for RCCL, DeepEP, and Mooncake.
export NCCL_IB_HCA="${IB_DEVICES}"
export ROCSHMEM_ALLOWED_IBV_DEVICES="${IB_DEVICES}"
export ROCSHMEM_IB_GID_INDEX=0
export ROCSHMEM_GDR_DISABLE_XDP=0
export MC_TE_FILTERS="${IB_DEVICES}"
export MC_GID_INDEX=0
export MC_ENABLE_DEST_DEVICE_AFFINITY=1

# Shared HCU runtime settings from the local GLM-5.3 FP8 P/D cookbook.
export GLIBC_TUNABLES=glibc.rtld.optional_static_tls=0x40000
export HIP_KERNEL_EVENT_SYSTENFENCE=1
export HIP_KERNEL_BATCH_CEILING=100
export GPU_FORCE_BLIT_COPY_SIZE=16
export HSA_KERNARG_POOL_SIZE=8388608
export ROC_AQL_QUEUE_SIZE=131072
export HIP_GRAPH_ACCUMULATE_DISPATCH=1
export ALLREDUCE_STREAM_WITH_COMPUTE=1
export SGLANG_DISAGGREGATION_BOOTSTRAP_TIMEOUT=1200
export SGLANG_UVICORN_WORKER_HEALTHCHECK_TIMEOUT=120

export SGLANG_USE_LIGHTOP=1
export SGLANG_OPT_USE_TOPK_V2=0
export SGLANG_ENABLE_HCU_CONCAT_MLA_ABSORB_Q=1
# Accuracy must use real speculation and expert routing.
unset SGLANG_SIMULATE_ACC_LEN SGLANG_SIMULATE_ACC_METHOD 
unset SGLANG_SIMULATE_UNIFORM_EXPERTS SGLANG_SIMULATE_ROUND_ROBIN_EXPERTS
unset SGLANG_SIMULATED_EXPERT_BALANCE

# Prefill operator settings adapted from the local GLM-5.3 FP8 P/D cookbook.
export HIP_GRAPH_USE_CMD_CACHE=0
export SGLANG_USE_DEEPGEMM_MOE=1
export SGLANG_DISAGGREGATION_ALL_CP_RANKS_TRANSFER=1
# A/B controls: original dequant grid=0; grouped MQA can be disabled with 0.
export SGLANG_DEQUANT_K_CACHE_BLOCK_T="${SGLANG_DEQUANT_K_CACHE_BLOCK_T:-16}"
export SGLANG_DSA_MQA_SPLIT_BY_SEQ="${SGLANG_DSA_MQA_SPLIT_BY_SEQ:-1}"
export SGLANG_NSA_MQA_LOGITS_MEMORY_BUDGET_GB="${SGLANG_NSA_MQA_LOGITS_MEMORY_BUDGET_GB:-2}"
export SGLANG_DSA_HCU_REUSE_SORTED_TOPK=1

# INT4 normal-mode DeepEP requires the HIPC weight layout and GEMM together.
export SGLANG_USE_LIGHTOP_W4A8_MARLIN_MOE=0
export SGLANG_USE_W4A8_CONTIGUOUS_HIPC=1

PORT="${PREFILL_PORT:-30032}"
DIST_PORT="${DIST_PORT:-5000}"
DIST_INIT_ADDR="${DIST_INIT_HOST:-${HOST}}:${DIST_PORT}"
DEEPEP_ARGS=()
DEEPEP_CONFIG="${DEEPEP_CONFIG:-${SCRIPT_DIR}/ep_config.json}"
if [[ -f "${DEEPEP_CONFIG}" ]]; then
    DEEPEP_ARGS+=(--deepep-config "${DEEPEP_CONFIG}")
elif [[ "${DEEPEP_CONFIG}" != "${SCRIPT_DIR}/ep_config.json" ]]; then
    echo "DeepEP config not found: ${DEEPEP_CONFIG}" >&2
    exit 1
fi

launch=(
    sglang serve
    --model-path "${MODEL_PATH}"
    --trust-remote-code
    --host "${HOST}"
    --port "${PORT}"
    --dist-init-addr "${DIST_INIT_ADDR}"
    --nnodes 1
    --node-rank 0
    --tp-size 8
    --ep-size 8
    --moe-dense-tp-size 1
    --moe-a2a-backend deepep
    --deepep-mode normal
    --attn-cp-size 8
    --enable-prefill-cp
    --cp-strategy interleave
    --context-length 167936
    --kv-cache-dtype fp8_e4m3
    --dtype bfloat16
    --mem-fraction-static 0.8
    --chunked-prefill-size 32768
    --max-prefill-tokens 32768
    --max-running-requests 96
    --disable-cuda-graph
    --page-size 64
    --nsa-prefill-backend flashmla_sparse
    --nsa-decode-backend flashmla_kv
    --quantization slimquant_w4a8_marlin
    --enable-cache-report
    --disaggregation-mode prefill
    --disaggregation-transfer-backend mooncake
    --disaggregation-bootstrap-port 8199
    --disaggregation-ib-device "${IB_DEVICES}"
    --json-model-override-args '{"index_share_for_mtp_iteration": false}'
    --enable-dsa-cache-layer-split
    --speculative-algorithm EAGLE
    --speculative-num-steps 5
    --speculative-eagle-topk 1
    --speculative-num-draft-tokens 6
    "${DEEPEP_ARGS[@]}"
)
    # --speculative-draft-model-path "${DRAFT_MODEL_PATH:-${SCRIPT_DIR}/models/glm53-mtp-bf16}"
if [[ "${DRY_RUN:-0}" == "1" ]]; then
    printf '%q ' "${launch[@]}"
    printf '\n'
    exit 0
fi

LOG_DIR="${LOG_DIR:-${SCRIPT_DIR}/logs/$(date +%Y%m%d)/${NODE}}"
mkdir -p "${LOG_DIR}"
LOG_FILE="${LOG_FILE:-${LOG_DIR}/prefill-cp8ep8_$(date +%Y%m%d_%H%M%S).log}"
echo "prefill-cp8ep8 node: ${NODE}; model: ${MODEL_PATH}; log: ${LOG_FILE}"
cd "${SCRIPT_DIR}"
export PYTHONUNBUFFERED=1
"${launch[@]}" 2>&1 | tee "${LOG_FILE}"
```

## d8.sh

```bash
#!/usr/bin/env bash
set -euo pipefail

# All inference requests use local or private worker addresses.
export NO_PROXY="*" no_proxy="*"

# Standalone DP8/EP8, rank 0/1; MTP 5/1/6.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
NODE="$(printf '%s' "${1:-${SGLANG_NODE:-s9}}" | tr '[:upper:]' '[:lower:]')"
case "${NODE}" in
    s5)
        NODE_HOST=10.41.103.19
        NODE_IFNAME=enp10s0f4u1
        ;;
    s6)
        NODE_HOST=10.41.103.11
        NODE_IFNAME=enp10s0f4u2
        ;;
    s7)
        NODE_HOST=10.41.103.8
        NODE_IFNAME=enp10s0f4u1
        ;;
    s9)
        NODE_HOST=10.41.103.6
        NODE_IFNAME=enp10s0f4u2
        ;;
    *)
        echo "Usage: $0 [s5|s6|s7|s9]" >&2
        exit 1
        ;;
esac

HOST="${HOST:-${NODE_HOST}}"
SOCKET_IFNAME="${SOCKET_IFNAME:-${NODE_IFNAME}}"
IB_DEVICES="${IB_DEVICES:-mlx5_0,mlx5_1,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7}"
# Local INT4 weights; the launch command selects the W4A8 backend.
MODEL_PATH="${MODEL_PATH:-/model/GLM-5.3-Channel-INT4-w4a16}"
CODE_DIR="${CODE_DIR:-${SCRIPT_DIR}/sglang-das}"
# Use the verified native MQA barrier fix without changing image packages.
LIGHTOP_OVERLAY="${LIGHTOP_OVERLAY:-${SCRIPT_DIR}/lightop-mqa-barrier-overlay}"
export PYTHONPATH="${LIGHTOP_OVERLAY}:${CODE_DIR}/python${PYTHONPATH:+:${PYTHONPATH}}"
if [[ ! -f "${LIGHTOP_OVERLAY}/lightop/op.cpython-310-x86_64-linux-gnu.so" ]]; then
    echo "Verified LightOp library not found: ${LIGHTOP_OVERLAY}" >&2
    exit 1
fi

if [[ ! -f "${CODE_DIR}/python/sglang/__init__.py" ]]; then
    echo "SGLang source not found: ${CODE_DIR}" >&2
    exit 1
fi
if [[ ! -f "${MODEL_PATH}/config.json" ]]; then
    echo "Model config not found: ${MODEL_PATH}/config.json; set MODEL_PATH." >&2
    exit 1
fi

export NCCL_SOCKET_IFNAME="${NCCL_SOCKET_IFNAME:-${SOCKET_IFNAME}}"
export GLOO_SOCKET_IFNAME="${GLOO_SOCKET_IFNAME:-${SOCKET_IFNAME}}"

# Keep deployment-specific IB selection for RCCL, DeepEP, and Mooncake.
export NCCL_IB_HCA="${IB_DEVICES}"
export ROCSHMEM_ALLOWED_IBV_DEVICES="${IB_DEVICES}"
export ROCSHMEM_IB_GID_INDEX=0
export ROCSHMEM_GDR_DISABLE_XDP=0
export MC_TE_FILTERS="${IB_DEVICES}"
export MC_GID_INDEX=0
export MC_ENABLE_DEST_DEVICE_AFFINITY=1

# Shared HCU runtime settings from the local GLM-5.3 FP8 P/D cookbook.
export GLIBC_TUNABLES=glibc.rtld.optional_static_tls=0x40000
export HIP_KERNEL_EVENT_SYSTENFENCE=1
export HIP_KERNEL_BATCH_CEILING=100
export GPU_FORCE_BLIT_COPY_SIZE=16
export HSA_KERNARG_POOL_SIZE=8388608
export ROC_AQL_QUEUE_SIZE=131072
export HIP_GRAPH_ACCUMULATE_DISPATCH=1
export ALLREDUCE_STREAM_WITH_COMPUTE=1
export SGLANG_DISAGGREGATION_BOOTSTRAP_TIMEOUT=1200
export SGLANG_UVICORN_WORKER_HEALTHCHECK_TIMEOUT=120

export SGLANG_USE_LIGHTOP=1
export SGLANG_OPT_USE_TOPK_V2=0
export SGLANG_ENABLE_HCU_CONCAT_MLA_ABSORB_Q=1
# Accuracy must use real speculation and expert routing.
unset SGLANG_SIMULATE_ACC_LEN SGLANG_SIMULATE_ACC_METHOD 
unset SGLANG_SIMULATE_UNIFORM_EXPERTS SGLANG_SIMULATE_ROUND_ROBIN_EXPERTS
unset SGLANG_SIMULATED_EXPERT_BALANCE

# Decode operator settings adapted from the local GLM-5.3 FP8 P/D cookbook.
export GPU_MAX_HW_QUEUES=3
export HIP_GRAPH_USE_CMD_CACHE=1
export SGLANG_DSA_HCU_LIGHTOP_MASK_TOPK="${SGLANG_DSA_HCU_LIGHTOP_MASK_TOPK:-1}"
export SGLANG_SCHEDULER_SKIP_ALL_GATHER=1

# RCCL stays within this node; DeepEP and Mooncake still use the selected IB NICs.
export NCCL_IB_DISABLE=1
# Graph BS16 expands to 96 rows with MTP 5/1/6; use the default 128-row buffer.
unset SGLANG_DEEPEP_NUM_MAX_DISPATCH_TOKENS_PER_RANK
export SGLANG_USE_DEEPGEMM_MOE=1
export SGLANG_DISAGGREGATION_ALL_CP_RANKS_TRANSFER=1
export LIGHTOP_SPARSE_MQA_GROUP6_ROWS_PER_CTA=3

if [[ -n "${TOPO_FILE:-}" ]]; then
    if [[ ! -r "${TOPO_FILE}" ]]; then
        echo "Topology file not readable: ${TOPO_FILE}" >&2
        exit 1
    fi
    export ROCSHMEM_TOPO_FILE_FORCE="${TOPO_FILE}"
fi

PORT="${DECODE_PORT:-30032}"
DIST_PORT="${DIST_PORT:-5000}"
DIST_INIT_ADDR="${DIST_INIT_HOST:-${HOST}}:${DIST_PORT}"

launch=(
    sglang serve
    --model-path "${MODEL_PATH}"
    --trust-remote-code
    --host "${HOST}"
    --port "${PORT}"
    --dist-init-addr "${DIST_INIT_ADDR}"
    --nnodes 1
    --node-rank 0
    --tp-size 8
    --moe-dense-tp-size 1
    --dp-size 8
    --ep-size 8
    --enable-dp-attention
    --moe-a2a-backend deepep
    --enable-dp-lm-head
    --deepep-mode low_latency
    --context-length 167936
    --speculative-draft-lm-head-vp-size 8
    --page-size 64
    --nsa-prefill-backend flashmla_auto
    --nsa-decode-backend flashmla_kv
    --quantization slimquant_w4a8_marlin
    --dtype bfloat16
    --dist-timeout 10000
    --watchdog-timeout 3600
    --kv-cache-dtype fp8_e4m3
    --mem-fraction-static 0.858
    --disable-radix-cache
    --chunked-prefill-size -1
    --cuda-graph-max-bs 16
    --max-running-requests 128
    --reasoning-parser glm45
    --tool-call-parser glm47
    --speculative-algorithm EAGLE
    --speculative-draft-model-path "${DRAFT_MODEL_PATH:-${SCRIPT_DIR}/models/glm53-mtp-bf16}"
    --speculative-draft-model-quantization unquant
    --json-model-override-args '{"index_share_for_mtp_iteration": false}'
    --speculative-num-steps 5
    --speculative-eagle-topk 1
    --speculative-num-draft-tokens 6
    --tokenizer-worker-num 1
    --enable-cache-report
    --enable-request-time-stats-logging
    --enable-metrics
    --expert-balancedness-report-mode both
    --disaggregation-mode decode
    --disaggregation-transfer-backend mooncake
    --disaggregation-ib-device "${IB_DEVICES}"
)

if [[ "${DRY_RUN:-0}" == "1" ]]; then
    printf '%q ' "${launch[@]}"
    printf '\n'
    exit 0
fi

LOG_DIR="${LOG_DIR:-${SCRIPT_DIR}/logs/$(date +%Y%m%d)/${NODE}}"
mkdir -p "${LOG_DIR}"
LOG_FILE="${LOG_FILE:-${LOG_DIR}/decode-dp8ep8-rank0_$(date +%Y%m%d_%H%M%S).log}"
echo "decode-dp8ep8-rank0 node: ${NODE}; model: ${MODEL_PATH}; log: ${LOG_FILE}"
cd "${SCRIPT_DIR}"
export PYTHONUNBUFFERED=1
"${launch[@]}" 2>&1 | tee "${LOG_FILE}"
```

## d0.sh

```bash
#!/usr/bin/env bash
set -euo pipefail

# All inference requests use local or private worker addresses.
export NO_PROXY="*" no_proxy="*"

# Standalone DP16/EP16, rank 0/2; MTP 5/1/6.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
NODE="$(printf '%s' "${1:-${SGLANG_NODE:-s9}}" | tr '[:upper:]' '[:lower:]')"
case "${NODE}" in
    s5)
        NODE_HOST=10.41.103.19
        NODE_IFNAME=enp10s0f4u1
        ;;
    s6)
        NODE_HOST=10.41.103.11
        NODE_IFNAME=enp10s0f4u2
        ;;
    s7)
        NODE_HOST=10.41.103.8
        NODE_IFNAME=enp10s0f4u1
        ;;
    s9)
        NODE_HOST=10.41.103.6
        NODE_IFNAME=enp10s0f4u2
        ;;
    *)
        echo "Usage: $0 [s5|s6|s7|s9]" >&2
        exit 1
        ;;
esac

HOST="${HOST:-${NODE_HOST}}"
SOCKET_IFNAME="${SOCKET_IFNAME:-${NODE_IFNAME}}"
IB_DEVICES="${IB_DEVICES:-mlx5_0,mlx5_1,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7}"
# Local INT4 weights; the launch command selects the W4A8 backend.
MODEL_PATH="${MODEL_PATH:-/model/GLM-5.3-Channel-INT4-w4a16}"
CODE_DIR="${CODE_DIR:-${SCRIPT_DIR}/sglang-das}"
# Use the verified native MQA barrier fix without changing image packages.
LIGHTOP_OVERLAY="${LIGHTOP_OVERLAY:-${SCRIPT_DIR}/lightop-mqa-barrier-overlay}"
export PYTHONPATH="${LIGHTOP_OVERLAY}:${CODE_DIR}/python${PYTHONPATH:+:${PYTHONPATH}}"
if [[ ! -f "${LIGHTOP_OVERLAY}/lightop/op.cpython-310-x86_64-linux-gnu.so" ]]; then
    echo "Verified LightOp library not found: ${LIGHTOP_OVERLAY}" >&2
    exit 1
fi

if [[ ! -f "${CODE_DIR}/python/sglang/__init__.py" ]]; then
    echo "SGLang source not found: ${CODE_DIR}" >&2
    exit 1
fi
if [[ ! -f "${MODEL_PATH}/config.json" ]]; then
    echo "Model config not found: ${MODEL_PATH}/config.json; set MODEL_PATH." >&2
    exit 1
fi

export NCCL_SOCKET_IFNAME="${NCCL_SOCKET_IFNAME:-${SOCKET_IFNAME}}"
export GLOO_SOCKET_IFNAME="${GLOO_SOCKET_IFNAME:-${SOCKET_IFNAME}}"

# Keep deployment-specific IB selection for RCCL, DeepEP, and Mooncake.
export NCCL_IB_HCA="${IB_DEVICES}"
export ROCSHMEM_ALLOWED_IBV_DEVICES="${IB_DEVICES}"
export ROCSHMEM_IB_GID_INDEX=0
export ROCSHMEM_GDR_DISABLE_XDP=0
export MC_TE_FILTERS="${IB_DEVICES}"
export MC_GID_INDEX=0
export MC_ENABLE_DEST_DEVICE_AFFINITY=1

# Shared HCU runtime settings from the local GLM-5.3 FP8 P/D cookbook.
export GLIBC_TUNABLES=glibc.rtld.optional_static_tls=0x40000
export HIP_KERNEL_EVENT_SYSTENFENCE=1
export HIP_KERNEL_BATCH_CEILING=100
export GPU_FORCE_BLIT_COPY_SIZE=16
export HSA_KERNARG_POOL_SIZE=8388608
export ROC_AQL_QUEUE_SIZE=131072
export HIP_GRAPH_ACCUMULATE_DISPATCH=1
export ALLREDUCE_STREAM_WITH_COMPUTE=1
export SGLANG_DISAGGREGATION_BOOTSTRAP_TIMEOUT=1200
export SGLANG_UVICORN_WORKER_HEALTHCHECK_TIMEOUT=120

export SGLANG_USE_LIGHTOP=1
export SGLANG_OPT_USE_TOPK_V2=0
export SGLANG_ENABLE_HCU_CONCAT_MLA_ABSORB_Q=1
# Accuracy must use real speculation and expert routing.
unset SGLANG_SIMULATE_ACC_LEN SGLANG_SIMULATE_ACC_METHOD 
unset SGLANG_SIMULATE_UNIFORM_EXPERTS SGLANG_SIMULATE_ROUND_ROBIN_EXPERTS
unset SGLANG_SIMULATED_EXPERT_BALANCE

# Decode operator settings adapted from the local GLM-5.3 FP8 P/D cookbook.
export GPU_MAX_HW_QUEUES=3
export HIP_GRAPH_USE_CMD_CACHE=1
export SGLANG_DSA_HCU_LIGHTOP_MASK_TOPK="${SGLANG_DSA_HCU_LIGHTOP_MASK_TOPK:-1}"
export SGLANG_SCHEDULER_SKIP_ALL_GATHER=1

# Cross-node RCCL is required for this DP16/EP16 group.
export NCCL_IB_DISABLE=0
export DEEPEP_ENABLE_LL_LAYERED_OPT=1
# Graph BS16 expands to 96 rows with MTP 5/1/6; use the default 128-row buffer.
unset SGLANG_DEEPEP_NUM_MAX_DISPATCH_TOKENS_PER_RANK
export SGLANG_USE_DEEPGEMM_MOE=1
export SGLANG_DISAGGREGATION_ALL_CP_RANKS_TRANSFER=1
export LIGHTOP_SPARSE_MQA_GROUP6_ROWS_PER_CTA=3

if [[ -n "${TOPO_FILE:-}" ]]; then
    if [[ ! -r "${TOPO_FILE}" ]]; then
        echo "Topology file not readable: ${TOPO_FILE}" >&2
        exit 1
    fi
    export ROCSHMEM_TOPO_FILE_FORCE="${TOPO_FILE}"
fi

PORT="${DECODE_PORT:-30032}"
DIST_PORT="${DIST_PORT:-5000}"
DIST_INIT_ADDR="${DIST_INIT_HOST:-10.41.103.6}:${DIST_PORT}"

launch=(
    sglang serve
    --model-path "${MODEL_PATH}"
    --trust-remote-code
    --host "${HOST}"
    --port "${PORT}"
    --dist-init-addr "${DIST_INIT_ADDR}"
    --nnodes 2
    --node-rank 0
    --tp-size 16
    --moe-dense-tp-size 1
    --dp-size 16
    --ep-size 16
    --enable-dp-attention
    --moe-a2a-backend deepep
    --enable-dp-lm-head
    --deepep-mode low_latency
    --context-length 167936
    --speculative-draft-lm-head-vp-size 8
    --page-size 64
    --nsa-prefill-backend flashmla_auto
    --nsa-decode-backend flashmla_kv
    --quantization slimquant_w4a8_marlin
    --dtype bfloat16
    --dist-timeout 10000
    --watchdog-timeout 3600
    --kv-cache-dtype fp8_e4m3
    --mem-fraction-static 0.858
    --disable-radix-cache
    --chunked-prefill-size -1
    --cuda-graph-max-bs 16
    --max-running-requests 128
    --reasoning-parser glm45
    --tool-call-parser glm47
    --speculative-algorithm EAGLE
    --speculative-draft-model-path "${DRAFT_MODEL_PATH:-${SCRIPT_DIR}/models/glm53-mtp-bf16}"
    --speculative-draft-model-quantization unquant
    --json-model-override-args '{"index_share_for_mtp_iteration": false}'
    --speculative-num-steps 5
    --speculative-eagle-topk 1
    --speculative-num-draft-tokens 6
    --tokenizer-worker-num 1
    --enable-cache-report
    --enable-request-time-stats-logging
    --enable-metrics
    --expert-balancedness-report-mode both
    --disaggregation-mode decode
    --disaggregation-transfer-backend mooncake
    --disaggregation-ib-device "${IB_DEVICES}"
)

if [[ "${DRY_RUN:-0}" == "1" ]]; then
    printf '%q ' "${launch[@]}"
    printf '\n'
    exit 0
fi

LOG_DIR="${LOG_DIR:-${SCRIPT_DIR}/logs/$(date +%Y%m%d)/${NODE}}"
mkdir -p "${LOG_DIR}"
LOG_FILE="${LOG_FILE:-${LOG_DIR}/decode-dp16ep16-rank0_$(date +%Y%m%d_%H%M%S).log}"
echo "decode-dp16ep16-rank0 node: ${NODE}; model: ${MODEL_PATH}; log: ${LOG_FILE}"
cd "${SCRIPT_DIR}"
export PYTHONUNBUFFERED=1
"${launch[@]}" 2>&1 | tee "${LOG_FILE}"
```

## d1.sh

```bash
#!/usr/bin/env bash
set -euo pipefail

# All inference requests use local or private worker addresses.
export NO_PROXY="*" no_proxy="*"

# Standalone DP16/EP16, rank 1/2; MTP 5/1/6.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
NODE="$(printf '%s' "${1:-${SGLANG_NODE:-s6}}" | tr '[:upper:]' '[:lower:]')"
case "${NODE}" in
    s5)
        NODE_HOST=10.41.103.19
        NODE_IFNAME=enp10s0f4u1
        ;;
    s6)
        NODE_HOST=10.41.103.11
        NODE_IFNAME=enp10s0f4u2
        ;;
    s7)
        NODE_HOST=10.41.103.8
        NODE_IFNAME=enp10s0f4u1
        ;;
    s9)
        NODE_HOST=10.41.103.6
        NODE_IFNAME=enp10s0f4u2
        ;;
    *)
        echo "Usage: $0 [s5|s6|s7|s9]" >&2
        exit 1
        ;;
esac

HOST="${HOST:-${NODE_HOST}}"
SOCKET_IFNAME="${SOCKET_IFNAME:-${NODE_IFNAME}}"
IB_DEVICES="${IB_DEVICES:-mlx5_0,mlx5_1,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7}"
# Local INT4 weights; the launch command selects the W4A8 backend.
MODEL_PATH="${MODEL_PATH:-/model/GLM-5.3-Channel-INT4-w4a16}"
CODE_DIR="${CODE_DIR:-${SCRIPT_DIR}/sglang-das}"
# Use the verified native MQA barrier fix without changing image packages.
LIGHTOP_OVERLAY="${LIGHTOP_OVERLAY:-${SCRIPT_DIR}/lightop-mqa-barrier-overlay}"
export PYTHONPATH="${LIGHTOP_OVERLAY}:${CODE_DIR}/python${PYTHONPATH:+:${PYTHONPATH}}"
if [[ ! -f "${LIGHTOP_OVERLAY}/lightop/op.cpython-310-x86_64-linux-gnu.so" ]]; then
    echo "Verified LightOp library not found: ${LIGHTOP_OVERLAY}" >&2
    exit 1
fi

if [[ ! -f "${CODE_DIR}/python/sglang/__init__.py" ]]; then
    echo "SGLang source not found: ${CODE_DIR}" >&2
    exit 1
fi
if [[ ! -f "${MODEL_PATH}/config.json" ]]; then
    echo "Model config not found: ${MODEL_PATH}/config.json; set MODEL_PATH." >&2
    exit 1
fi

export NCCL_SOCKET_IFNAME="${NCCL_SOCKET_IFNAME:-${SOCKET_IFNAME}}"
export GLOO_SOCKET_IFNAME="${GLOO_SOCKET_IFNAME:-${SOCKET_IFNAME}}"

# Keep deployment-specific IB selection for RCCL, DeepEP, and Mooncake.
export NCCL_IB_HCA="${IB_DEVICES}"
export ROCSHMEM_ALLOWED_IBV_DEVICES="${IB_DEVICES}"
export ROCSHMEM_IB_GID_INDEX=0
export ROCSHMEM_GDR_DISABLE_XDP=0
export MC_TE_FILTERS="${IB_DEVICES}"
export MC_GID_INDEX=0
export MC_ENABLE_DEST_DEVICE_AFFINITY=1

# Shared HCU runtime settings from the local GLM-5.3 FP8 P/D cookbook.
export GLIBC_TUNABLES=glibc.rtld.optional_static_tls=0x40000
export HIP_KERNEL_EVENT_SYSTENFENCE=1
export HIP_KERNEL_BATCH_CEILING=100
export GPU_FORCE_BLIT_COPY_SIZE=16
export HSA_KERNARG_POOL_SIZE=8388608
export ROC_AQL_QUEUE_SIZE=131072
export HIP_GRAPH_ACCUMULATE_DISPATCH=1
export ALLREDUCE_STREAM_WITH_COMPUTE=1
export SGLANG_DISAGGREGATION_BOOTSTRAP_TIMEOUT=1200
export SGLANG_UVICORN_WORKER_HEALTHCHECK_TIMEOUT=120

export SGLANG_USE_LIGHTOP=1
export SGLANG_OPT_USE_TOPK_V2=0
export SGLANG_ENABLE_HCU_CONCAT_MLA_ABSORB_Q=1
# Accuracy must use real speculation and expert routing.
unset SGLANG_SIMULATE_ACC_LEN SGLANG_SIMULATE_ACC_METHOD 
unset SGLANG_SIMULATE_UNIFORM_EXPERTS SGLANG_SIMULATE_ROUND_ROBIN_EXPERTS
unset SGLANG_SIMULATED_EXPERT_BALANCE

# Decode operator settings adapted from the local GLM-5.3 FP8 P/D cookbook.
export GPU_MAX_HW_QUEUES=3
export HIP_GRAPH_USE_CMD_CACHE=1
export SGLANG_DSA_HCU_LIGHTOP_MASK_TOPK="${SGLANG_DSA_HCU_LIGHTOP_MASK_TOPK:-1}"
export SGLANG_SCHEDULER_SKIP_ALL_GATHER=1

# Cross-node RCCL is required for this DP16/EP16 group.
export NCCL_IB_DISABLE=0
export DEEPEP_ENABLE_LL_LAYERED_OPT=1
# Graph BS16 expands to 96 rows with MTP 5/1/6; use the default 128-row buffer.
unset SGLANG_DEEPEP_NUM_MAX_DISPATCH_TOKENS_PER_RANK
export SGLANG_USE_DEEPGEMM_MOE=1
export SGLANG_DISAGGREGATION_ALL_CP_RANKS_TRANSFER=1
export LIGHTOP_SPARSE_MQA_GROUP6_ROWS_PER_CTA=3

if [[ -n "${TOPO_FILE:-}" ]]; then
    if [[ ! -r "${TOPO_FILE}" ]]; then
        echo "Topology file not readable: ${TOPO_FILE}" >&2
        exit 1
    fi
    export ROCSHMEM_TOPO_FILE_FORCE="${TOPO_FILE}"
fi

PORT="${DECODE_PORT:-30032}"
DIST_PORT="${DIST_PORT:-5000}"
DIST_INIT_ADDR="${DIST_INIT_HOST:-10.41.103.6}:${DIST_PORT}"

launch=(
    sglang serve
    --model-path "${MODEL_PATH}"
    --trust-remote-code
    --host "${HOST}"
    --port "${PORT}"
    --dist-init-addr "${DIST_INIT_ADDR}"
    --nnodes 2
    --node-rank 1
    --tp-size 16
    --moe-dense-tp-size 1
    --dp-size 16
    --ep-size 16
    --enable-dp-attention
    --moe-a2a-backend deepep
    --enable-dp-lm-head
    --deepep-mode low_latency
    --context-length 167936
    --speculative-draft-lm-head-vp-size 8
    --page-size 64
    --nsa-prefill-backend flashmla_auto
    --nsa-decode-backend flashmla_kv
    --quantization slimquant_w4a8_marlin
    --dtype bfloat16
    --dist-timeout 10000
    --watchdog-timeout 3600
    --kv-cache-dtype fp8_e4m3
    --mem-fraction-static 0.858
    --disable-radix-cache
    --chunked-prefill-size -1
    --cuda-graph-max-bs 16
    --max-running-requests 128
    --reasoning-parser glm45
    --tool-call-parser glm47
    --speculative-algorithm EAGLE
    --speculative-draft-model-path "${DRAFT_MODEL_PATH:-${SCRIPT_DIR}/models/glm53-mtp-bf16}"
    --speculative-draft-model-quantization unquant
    --json-model-override-args '{"index_share_for_mtp_iteration": false}'
    --speculative-num-steps 5
    --speculative-eagle-topk 1
    --speculative-num-draft-tokens 6
    --tokenizer-worker-num 1
    --enable-cache-report
    --enable-request-time-stats-logging
    --enable-metrics
    --expert-balancedness-report-mode both
    --disaggregation-mode decode
    --disaggregation-transfer-backend mooncake
    --disaggregation-ib-device "${IB_DEVICES}"
)

if [[ "${DRY_RUN:-0}" == "1" ]]; then
    printf '%q ' "${launch[@]}"
    printf '\n'
    exit 0
fi

LOG_DIR="${LOG_DIR:-${SCRIPT_DIR}/logs/$(date +%Y%m%d)/${NODE}}"
mkdir -p "${LOG_DIR}"
LOG_FILE="${LOG_FILE:-${LOG_DIR}/decode-dp16ep16-rank1_$(date +%Y%m%d_%H%M%S).log}"
echo "decode-dp16ep16-rank1 node: ${NODE}; model: ${MODEL_PATH}; log: ${LOG_FILE}"
cd "${SCRIPT_DIR}"
export PYTHONUNBUFFERED=1
"${launch[@]}" 2>&1 | tee "${LOG_FILE}"
```

## ifb_tp8.sh

```bash
#!/usr/bin/env bash
set -euo pipefail

# All inference requests use local or private worker addresses.
export NO_PROXY="*" no_proxy="*"

# Standalone TP8 IFB; MTP 5/1/6.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
NODE="$(printf '%s' "${1:-${SGLANG_NODE:-s7}}" | tr '[:upper:]' '[:lower:]')"
case "${NODE}" in
    s5)
        NODE_HOST=10.41.103.19
        NODE_IFNAME=enp10s0f4u1
        ;;
    s6)
        NODE_HOST=10.41.103.11
        NODE_IFNAME=enp10s0f4u2
        ;;
    s7)
        NODE_HOST=10.41.103.8
        NODE_IFNAME=enp10s0f4u1
        ;;
    s9)
        NODE_HOST=10.41.103.6
        NODE_IFNAME=enp10s0f4u2
        ;;
    *)
        echo "Usage: $0 [s5|s6|s7|s9]" >&2
        exit 1
        ;;
esac

HOST="${HOST:-${NODE_HOST}}"
SOCKET_IFNAME="${SOCKET_IFNAME:-${NODE_IFNAME}}"
IB_DEVICES="${IB_DEVICES:-mlx5_0,mlx5_1,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7}"
# Local INT4 weights; the launch command selects the W4A8 backend.
MODEL_PATH="${MODEL_PATH:-/model/GLM-5.3-Channel-INT4-w4a16}"
CODE_DIR="${CODE_DIR:-${SCRIPT_DIR}/sglang-das}"
# Use the verified native MQA barrier fix without changing image packages.
LIGHTOP_OVERLAY="${LIGHTOP_OVERLAY:-${SCRIPT_DIR}/lightop-mqa-barrier-overlay}"
export PYTHONPATH="${LIGHTOP_OVERLAY}:${CODE_DIR}/python${PYTHONPATH:+:${PYTHONPATH}}"
if [[ ! -f "${LIGHTOP_OVERLAY}/lightop/op.cpython-310-x86_64-linux-gnu.so" ]]; then
    echo "Verified LightOp library not found: ${LIGHTOP_OVERLAY}" >&2
    exit 1
fi

if [[ ! -f "${CODE_DIR}/python/sglang/__init__.py" ]]; then
    echo "SGLang source not found: ${CODE_DIR}" >&2
    exit 1
fi
if [[ ! -f "${MODEL_PATH}/config.json" ]]; then
    echo "Model config not found: ${MODEL_PATH}/config.json; set MODEL_PATH." >&2
    exit 1
fi

export NCCL_SOCKET_IFNAME="${NCCL_SOCKET_IFNAME:-${SOCKET_IFNAME}}"
export GLOO_SOCKET_IFNAME="${GLOO_SOCKET_IFNAME:-${SOCKET_IFNAME}}"

# RCCL socket and local HCU runtime settings.
export NCCL_IB_HCA="${IB_DEVICES}"

# Shared HCU runtime settings from the local GLM-5.3 FP8 P/D cookbook.
export GLIBC_TUNABLES=glibc.rtld.optional_static_tls=0x40000
export HIP_KERNEL_EVENT_SYSTENFENCE=1
export HIP_KERNEL_BATCH_CEILING=100
export GPU_FORCE_BLIT_COPY_SIZE=16
export HSA_KERNARG_POOL_SIZE=8388608
export ROC_AQL_QUEUE_SIZE=131072
export HIP_GRAPH_ACCUMULATE_DISPATCH=1
export ALLREDUCE_STREAM_WITH_COMPUTE=1
export SGLANG_UVICORN_WORKER_HEALTHCHECK_TIMEOUT=120

export SGLANG_USE_LIGHTOP=1
export SGLANG_ROCM_USE_AITER_MOE=0
export SGLANG_USE_LIGHTOP_W4A8_MARLIN_MOE=1
export SGLANG_W4A8_TPMOE_BACKEND=lightop
export SGLANG_OPT_USE_TOPK_V2=0
export SGLANG_ENABLE_HCU_CONCAT_MLA_ABSORB_Q=1
# Accuracy must use real speculation and expert routing.
unset SGLANG_SIMULATE_ACC_LEN SGLANG_SIMULATE_ACC_METHOD 
unset SGLANG_SIMULATE_UNIFORM_EXPERTS SGLANG_SIMULATE_ROUND_ROBIN_EXPERTS
unset SGLANG_SIMULATED_EXPERT_BALANCE

# TP8 integrated forward batching uses the INT4 TP MoE backend.
export HIP_GRAPH_USE_CMD_CACHE=1
export SGLANG_NSA_MQA_LOGITS_MEMORY_BUDGET_GB="${SGLANG_NSA_MQA_LOGITS_MEMORY_BUDGET_GB:-2}"
export SGLANG_DEQUANT_K_CACHE_BLOCK_T="${SGLANG_DEQUANT_K_CACHE_BLOCK_T:-16}"
export SGLANG_DSA_MQA_SPLIT_BY_SEQ="${SGLANG_DSA_MQA_SPLIT_BY_SEQ:-1}"
export SGLANG_DSA_HCU_LIGHTOP_MASK_TOPK=1
export LIGHTOP_SPARSE_MQA_GROUP6_ROWS_PER_CTA=3
export NCCL_IB_DISABLE=1
PORT="${IFB_PORT:-30030}"
launch=(
    sglang serve
    --model-path "${MODEL_PATH}"
    --trust-remote-code
    --host "${HOST}"
    --port "${PORT}"
    --dist-init-addr "${HOST}:${DIST_PORT:-5000}"
    --nnodes 1
    --node-rank 0
    --tp-size 8
    --custom-all-reduce-backend native
    --context-length 167936
    --kv-cache-dtype fp8_e4m3
    --dtype bfloat16
    --mem-fraction-static 0.858
    --chunked-prefill-size 32768
    --max-prefill-tokens 32768
    --page-size 64
    --nsa-prefill-backend flashmla_sparse
    --nsa-decode-backend flashmla_kv
    --quantization slimquant_w4a8_marlin
    --cuda-graph-max-bs 16
    --max-running-requests 128
    --reasoning-parser glm45
    --tool-call-parser glm47
    --enable-cache-report
    --enable-metrics
    --json-model-override-args '{"index_share_for_mtp_iteration": false}'
    --speculative-algorithm EAGLE
    --speculative-num-steps 5
    --speculative-eagle-topk 1
    --speculative-num-draft-tokens 6
)

if [[ "${DRY_RUN:-0}" == "1" ]]; then
    printf '%q ' "${launch[@]}"
    printf '\n'
    exit 0
fi

LOG_DIR="${LOG_DIR:-${SCRIPT_DIR}/logs/$(date +%Y%m%d)/${NODE}}"
mkdir -p "${LOG_DIR}"
LOG_FILE="${LOG_FILE:-${LOG_DIR}/ifb-tp8_$(date +%Y%m%d_%H%M%S).log}"
echo "ifb-tp8 node: ${NODE}; model: ${MODEL_PATH}; log: ${LOG_FILE}"
cd "${SCRIPT_DIR}"
export PYTHONUNBUFFERED=1
"${launch[@]}" 2>&1 | tee "${LOG_FILE}"
```
