#!/usr/bin/env bash
set -eo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"
LOG_ARGS=()
RUNTIME_MODE=source
USE_NETWORK=1
LOCAL_IP="${LOCAL_IP-}"
PORT="${PORT:-30030}"
MASTER_IP="${MASTER_IP:-}"
DIST_PORT="${DIST_PORT:-5000}"
MODEL_PATH="${MODEL_PATH:-/model/GLM-5.3-Channel-INT4-w4a8}"
SOCKET_IFNAME="${SOCKET_IFNAME-}"
IB_DEVICES="${IB_DEVICES-}"
NODE_RANK="${NODE_RANK:-}"
NNODES="${NNODES:-}"
TP_SIZE="${TP_SIZE:-8}"
EP_SIZE="${EP_SIZE:-1}"
DP_SIZE="${DP_SIZE:-1}"

while (( $# > 0 )); do
    case "$1" in
        --rank|-r)
            if (( $# < 2 )) || [[ ! "$2" =~ ^(0|[1-9][0-9]*)$ ]]; then
                printf '%s 需要非负整数\n' "$1" >&2; exit 2
            fi
            NODE_RANK="$2"; shift 2 ;;
        --nodes|-n)
            if (( $# < 2 )) || [[ ! "$2" =~ ^[1-9][0-9]*$ ]]; then
                printf '%s 需要正整数\n' "$1" >&2; exit 2
            fi
            NNODES="$2"; shift 2 ;;
        --tp|--dp|--ep)
            if (( $# < 2 )) || [[ ! "$2" =~ ^[1-9][0-9]*$ ]]; then
                printf '%s 需要正整数\n' "$1" >&2; exit 2
            fi
            case "$1" in
                --tp) TP_SIZE="$2" ;;
                --dp) DP_SIZE="$2" ;;
                --ep) EP_SIZE="$2" ;;
            esac
            shift 2 ;;
        --network) USE_NETWORK=1; shift ;;
        --ib-devices|--socket-ifname|--local-ip)
            if (( $# < 2 )) || [[ -z "$2" || "$2" == --* ]]; then
                printf '%s 需要值\n' "$1" >&2; exit 2
            fi
            USE_NETWORK=1
            case "$1" in
                --ib-devices) IB_DEVICES="$2" ;;
                --socket-ifname) SOCKET_IFNAME="$2" ;;
                --local-ip) LOCAL_IP="$2" ;;
            esac
            shift 2 ;;
        --log-dir|--temp|--log-file)
            if (( $# < 2 )) || [[ -z "$2" || "$2" == --* ]]; then
                printf '%s 需要值\n' "$1" >&2; exit 2
            fi
            LOG_ARGS+=("$1" "$2"); shift 2 ;;
        --images|--source)
            if [[ "$1" == --images ]]; then RUNTIME_MODE=images; else RUNTIME_MODE=source; fi
            LOG_ARGS+=("$1"); shift ;;
        --dry-run) LOG_ARGS+=("$1"); shift ;;
        -h|--help)
            cat <<'HELP'
用法：bash launch_ifb_tp8.sh [参数]
  默认：使用脚本中的网络值，日志写到 codex-output/MMDD/glm53_int4_ifb/脚本名_HHMMSS.log。
  环境变量：TP_SIZE=8，EP_SIZE=1，DP_SIZE=1；分别独立设置。
  --tp SIZE           设置 TP_SIZE（正整数）
  --dp SIZE           设置 DP_SIZE（正整数）
  --ep SIZE           设置 EP_SIZE（正整数）
            并行参数命令行优先于环境变量和脚本默认值。
  --rank RANK | -r RANK       设置 NODE_RANK（非负整数，默认 0）
  --nodes NODES | -n NODES    设置 NNODES（正整数，默认 1）
            命令行优先于同名环境变量；非零 rank 必须设置 MASTER_IP。
  --network [--ib-devices DEVICES] [--socket-ifname IFACE] [--local-ip IP]
            只检测值为空的项；脚本默认值或显式指定的值直接使用。
            这三个参数任意一个也会启用网络工具。
            支持同名环境变量 IB_DEVICES、SOCKET_IFNAME、LOCAL_IP；命令行优先。
            端口、MASTER_IP 由 Shell 环境变量配置；NODE_RANK 可用 --rank 设置。
            NODE_RANK > 0 时必须显式设置非空 MASTER_IP。
  环境变量：CONTAINER_IMAGE 自动记录当前容器镜像
  --source | --images          源码模式（默认）/ 已安装包模式；自动切换 PYTHONPATH
  --log-dir DIR | --log-file FILE  指定日志目录或文件（文件追加写入）
  --dry-run                    只生成启动前日志，不启动 SGLang
HELP
            exit 0 ;;
        *) printf '未知参数：%s\n' "$1" >&2; exit 2 ;;
    esac
done


if [[ "$NODE_RANK" != 0 && -z "${MASTER_IP:-}" ]]; then
    printf '%s\n' 'NODE_RANK > 0 时必须手动设置 MASTER_IP（rank 0 的 IP）' >&2
    exit 2
fi

if (( USE_NETWORK )); then
    NETWORK_EXPORTS=$(python3 "${PROJECT_DIR}/tools/network.py" \
        --ib-devices "$IB_DEVICES" \
        --socket-ifname "$SOCKET_IFNAME" \
        --local-ip "$LOCAL_IP")
    eval "$NETWORK_EXPORTS"
fi

if [[ "$NODE_RANK" == 0 ]]; then
    MASTER_IP="${MASTER_IP:-${LOCAL_IP}}"
fi

if [[ "${RUNTIME_MODE}" == images ]]; then
    unset PYTHONPATH
else
    if [[ ! -f "${PROJECT_DIR}/code/sglang-das/python/sglang/__init__.py" ]]; then
        printf 'SGLang 源码不存在：%s；请放置源码，或用 --images 使用已安装的包\n' "${PROJECT_DIR}/code/sglang-das" >&2
        exit 2
    fi
    export PYTHONPATH="${PROJECT_DIR}/code/sglang-das/python"
fi


# ==================== 环境变量 ====================
export NO_PROXY="*" no_proxy="*"
export PYTHONUNBUFFERED=1

# Sglang
export SGLANG_OPT_USE_TOPK_V2=0
export SGLANG_ENABLE_HCU_CONCAT_MLA_ABSORB_Q=1
export SGLANG_NSA_MQA_LOGITS_MEMORY_BUDGET_GB=2
export SGLANG_DEQUANT_K_CACHE_BLOCK_T=16
export SGLANG_DSA_MQA_SPLIT_BY_SEQ=1
export SGLANG_OPT_SWIGLU_CLAMP_FUSION=0
export SGLANG_ROCM_USE_MULTI_STREAM=0
export ALLREDUCE_STREAM_WITH_COMPUTE=1
export SGLANG_UVICORN_WORKER_HEALTHCHECK_TIMEOUT=120

# NCCL
export NCCL_SOCKET_IFNAME="${NCCL_SOCKET_IFNAME:-${SOCKET_IFNAME}}"
export GLOO_SOCKET_IFNAME="${GLOO_SOCKET_IFNAME:-${SOCKET_IFNAME}}"
export NCCL_IB_HCA="${IB_DEVICES}"
export NCCL_IB_DISABLE=1

# Lightop
export SGLANG_W4A8_TPMOE_BACKEND=lightop
export SGLANG_USE_LIGHTOP=1
export SGLANG_USE_LIGHTOP_W4A8_MARLIN_MOE=1
export SGLANG_DSA_HCU_LIGHTOP_MASK_TOPK=1
export LIGHTOP_SPARSE_MQA_GROUP6_ROWS_PER_CTA=3
export SGLANG_ROCM_USE_AITER_MOE=0

# HIP/HSA/GPU
export HIP_VISIBLE_DEVICES="0,1,2,3,4,5,6,7"
export HIP_BUFFER_EXTRA_SIZE=0
export HIP_KERNEL_EVENT_SYSTENFENCE=1
export HIP_KERNEL_BATCH_CEILING=100
export GPU_FORCE_BLIT_COPY_SIZE=16
export GPU_MAX_HW_QUEUES=3
export HIP_GRAPH_ACCUMULATE_DISPATCH=1
export HIP_GRAPH_USE_CMD_CACHE=1
export HSA_ENABLE_COREDUMP=0
export HSA_KERNARG_POOL_SIZE=8388608
export ROC_AQL_QUEUE_SIZE=131072
export GLIBC_TUNABLES=glibc.rtld.optional_static_tls=0x40000


SERVER_ARGS=(
    # Model/Quantization/Sglang
    --model-path "${MODEL_PATH}"
    --trust-remote-code
    --context-length 1048576
    --chunked-prefill-size 32768
    --max-prefill-tokens 32768
    --max-running-requests 8
    --dtype bfloat16
    --quantization slimquant_w4a8_marlin
    --host "${LOCAL_IP}"
    --port "${PORT}"
    --reasoning-parser glm45
    --tool-call-parser glm47
    --enable-cache-report
    --enable-metrics
    --page-size 64
    --cuda-graph-max-bs 8
    --custom-all-reduce-backend native

    # Parallel
    --dist-init-addr "${MASTER_IP}:${DIST_PORT}"
    --nnodes "${NNODES}"
    --node-rank "${NODE_RANK}"
    --tp-size "${TP_SIZE}"
    --dp-size "${DP_SIZE}"
    --ep-size "${EP_SIZE}"

    # Attention/KV cache
    --nsa-prefill-backend flashmla_sparse
    --nsa-decode-backend flashmla_kv
    --kv-cache-dtype fp8_e4m3
    --mem-fraction-static 0.84

    # DeepEP
    --moe-a2a-backend none

    # MTP
    --json-model-override-args '{"index_share_for_mtp_iteration": false}'
    --speculative-algorithm EAGLE
    --speculative-num-steps 5
    --speculative-eagle-topk 1
    --speculative-num-draft-tokens 6
)

export LOCAL_IP PORT MASTER_IP DIST_PORT NNODES NODE_RANK MODEL_PATH TP_SIZE EP_SIZE DP_SIZE
export LOG_LAUNCH_SCRIPT="${SCRIPT_DIR}/$(basename -- "${BASH_SOURCE[0]}")"
exec python3 "${PROJECT_DIR}/tools/log_run.py" "${LOG_ARGS[@]}" -- \
    python3 -m sglang.launch_server "${SERVER_ARGS[@]}"
