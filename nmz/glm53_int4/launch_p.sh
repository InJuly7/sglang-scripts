#!/usr/bin/env bash
set -eo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"
LOG_ARGS=()
RUNTIME_MODE=source
USE_NETWORK=1
LOCAL_IP="${LOCAL_IP-}"
PORT="${PORT:-30032}"
MASTER_IP="${MASTER_IP:-}"
DIST_PORT="${DIST_PORT:-5000}"
BOOTSTRAP_PORT="${BOOTSTRAP_PORT:-8199}"
MODEL_PATH="${MODEL_PATH:-/model/GLM-5.3-Channel-INT4-w4a8}"
SOCKET_IFNAME="${SOCKET_IFNAME-}"
IB_DEVICES="${IB_DEVICES-}"
NODE_RANK="${NODE_RANK:-}"
NNODES="${NNODES:-}"
CP_SIZE="${CP_SIZE:-8}"
TP_SIZE="${TP_SIZE:-8}"
PP_SIZE="${PP_SIZE:-1}"
EP_SIZE="${EP_SIZE:-8}"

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
        --tp|--ep|--cp|--pp)
            if (( $# < 2 )) || [[ ! "$2" =~ ^[1-9][0-9]*$ ]]; then
                printf '%s 需要正整数\n' "$1" >&2; exit 2
            fi
            case "$1" in
                --tp) TP_SIZE="$2" ;;
                --pp) PP_SIZE="$2" ;;
                --ep) EP_SIZE="$2" ;;
                --cp) CP_SIZE="$2" ;;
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
用法：bash launch_p.sh [参数]
  默认：使用脚本中的网络值，日志写到 codex-output/MMDD/glm53_int4_pd/脚本名_HHMMSS.log。
  环境变量：CP_SIZE=8，TP_SIZE=8，EP_SIZE=8，PP_SIZE=1；分别独立设置。
  --pp SIZE                设置 PP_SIZE（正整数，默认 1）
  --tp SIZE           设置 TP_SIZE（正整数）
  --ep SIZE           设置 EP_SIZE（正整数）
  --cp SIZE           设置 CP_SIZE（正整数）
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

# 先激活 DTK，后续网络检测、环境采集和服务进程继承该环境。
source /opt/dtk/env.sh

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
export SGLANG_NSA_FUSE_TOPK=1
export SGLANG_KVALLOC_KERNEL=1
export SGLANG_GET_LAST_LOC=1
export SGLANG_ENABLE_SPEC_V2=1
export SGLANG_ENABLE_HCU_CONCAT_MLA_ABSORB_Q=1
export SGLANG_NSA_MQA_LOGITS_MEMORY_BUDGET_GB=8
export SGLANG_DEQUANT_K_CACHE_BLOCK_T=16
export SGLANG_CREATE_EXTEND_AFTER_DECODE_SPEC_INFO=1
export SGLANG_ASSIGN_EXTEND_CACHE_LOCS=1
export SGLANG_ASSIGN_REQ_TO_TOKEN_POOL=1
export SGLANG_CREATE_FLASHMLA_KV_INDICES_TRITON=1
export SGLANG_CREATE_CHUNKED_PREFIX_CACHE_KV_INDICES=1
export SGLANG_DEBUG_RADIX_CACHE_TIME=0
export SGLANG_UVICORN_WORKER_HEALTHCHECK_TIMEOUT=120
export SGLANG_DSA_MQA_SPLIT_BY_SEQ=1
export SGLANG_DSA_HCU_REUSE_SORTED_TOPK=1
export SGLANG_NSA_HCU_REUSE_SORTED_TOPK=1
export SGLANG_SCHEDULER_SKIP_ALL_GATHER=1
export SGLANG_DISAGGREGATION_ALL_CP_RANKS_TRANSFER=1
export SGLANG_DISAGGREGATION_BOOTSTRAP_TIMEOUT=1200
export SGLANG_NCCL_ALL_GATHER_IN_OVERLAP_SCHEDULER_SYNC_BATCH=1
export SGL_CHUNKED_PREFIX_CACHE_THRESHOLD=0
export SGLANG_SET_CPU_AFFINITY=1
export USE_DCU_CUSTOM_ALLREDUCE=0
export W8A8_SUPPORT_METHODS=3
export ALLREDUCE_STREAM_WITH_COMPUTE=1
export SGLANG_HCU_MEGA_MOE_RUNTIME=megamoe
export SGLANG_OPT_DEEPGEMM_MEGA_MOE_NUM_MAX_TOKENS_PER_RANK=32768
export SGLANG_HCU_W4A8_SHARED_OVERLAP=1
export MEGAMOE_W4A8_LDS_SWIZZLE=1
export MEGAMOE_W4A8_LOCAL_SCATTER=1
export MEGAMOE_W4A8_HOST_SYNC_ROWS=1
export K3_USE_ASM_TAIL_REDUCE=0


# NCCL
export NCCL_MAX_NCHANNELS=16
export NCCL_MIN_NCHANNELS=16
export NCCL_IB_HCA="${IB_DEVICES}"
export NCCL_SOCKET_IFNAME="${NCCL_SOCKET_IFNAME:-${SOCKET_IFNAME}}"
export GLOO_SOCKET_IFNAME="${GLOO_SOCKET_IFNAME:-${SOCKET_IFNAME}}"

# Lightop/Aiter
export SGLANG_USE_LIGHTOP=1
export LIGHTOP_MQA_LOGITS_BETA_FP8=1
export SGLANG_USE_LIGHTOP_W4A8_MARLIN_MOE=0
export SGLANG_USE_AITER_AR=0
export SGLANG_ROCM_USE_AITER_MOE=0
# export SGLANG_W4A8_TPMOE_BACKEND=aiter


# DeepGEMM
export SGLANG_USE_DEEPGEMM_MOE=1
export SGLANG_USE_W4A8_CONTIGUOUS_HIPC=1

# DeepEP
DEEPEP_ARGS=()
DEEPEP_CONFIG="${DEEPEP_CONFIG:-${SCRIPT_DIR}/ep_config.json}"
if [[ -f "${DEEPEP_CONFIG}" ]]; then
    DEEPEP_ARGS+=(--deepep-config "${DEEPEP_CONFIG}")
fi
export ROCSHMEM_ALLOWED_IBV_DEVICES="${IB_DEVICES}"
export ROCSHMEM_IB_GID_INDEX=0
export ROCSHMEM_GDR_DISABLE_XDP=0

# Mooncake
export MC_TE_FILTERS="${IB_DEVICES}"
export MC_ALLOWED_IBV_DEVICES="${IB_DEVICES}"
export MC_GID_INDEX=0
export MC_ENABLE_DEST_DEVICE_AFFINITY=1


# HIP/HSA/GPU
export HIP_KERNEL_EVENT_SYSTENFENCE=1
export HIP_KERNEL_BATCH_CEILING=100
export HIP_GRAPH_ACCUMULATE_DISPATCH=1
export HIP_GRAPH_USE_CMD_CACHE=0
export HIP_VISIBLE_DEVICES="0,1,2,3,4,5,6,7"
export HIP_H2D_DISABLE_COPY_BUFFER=0
export HIP_D2H_DISABLE_COPY_BUFFER=0
export HIP_H2D_DIRECT_COPY_THRESHOLD=32768
export HIP_H2D_HSAAPI_COPY_THRESHOLD=32768
export HIP_D2H_DIRECT_COPY_THRESHOLD=512
export HIP_D2H_HSAAPI_COPY_THRESHOLD=512
export HSA_KERNARG_POOL_SIZE=8388608
export HSA_FORCE_FINE_GRAIN_PCIE=1
export ROC_AQL_QUEUE_SIZE=131072
export GLIBC_TUNABLES=glibc.rtld.optional_static_tls=0x40000
export GPU_FORCE_BLIT_COPY_SIZE=16
export GPU_MAX_HW_QUEUES=3


SERVER_ARGS=(
    # Model/Quantization/Sglang
    --model-path "${MODEL_PATH}"
    --trust-remote-code
    --context-length 1048576
    --chunked-prefill-size 32768
    --max-prefill-tokens 32768
    --max-running-requests 96
    --dtype bfloat16
    --quantization slimquant_w4a8_marlin
    --page-size 64
    --host "${LOCAL_IP}"
    --port "${PORT}"
    --disable-cuda-graph

    # Parallel
    --dist-init-addr "${MASTER_IP}:${DIST_PORT}"
    --nnodes "$NNODES"
    --node-rank "$NODE_RANK"
    --attn-cp-size "${CP_SIZE}"
    --enable-nsa-prefill-context-parallel
    --nsa-prefill-cp-mode round-robin-split
    --tp-size "${TP_SIZE}"
    --pp-size "${PP_SIZE}"
    --moe-dense-tp-size 1
    --ep-size "${EP_SIZE}"

    # Attention/KV cache
    --kv-cache-dtype fp8_e4m3
    --mem-fraction-static 0.85
    --enable-cache-report
    --enable-dsa-cache-layer-split
    --nsa-prefill-backend flashmla_sparse

    # DeepEP
    --moe-a2a-backend megamoe
    --deepep-mode normal
    "${DEEPEP_ARGS[@]}"

    # MTP
    --json-model-override-args '{"index_share_for_mtp_iteration": false}'
    --speculative-algorithm EAGLE
    --speculative-num-steps 3
    --speculative-eagle-topk 1
    --speculative-num-draft-tokens 4

    # PD Disaggregation
    --disaggregation-mode prefill
    --disaggregation-transfer-backend mooncake
    --disaggregation-bootstrap-port "${BOOTSTRAP_PORT}"
    --disaggregation-ib-device "${IB_DEVICES}"
)


export LOCAL_IP PORT MASTER_IP DIST_PORT NNODES NODE_RANK MODEL_PATH CP_SIZE TP_SIZE EP_SIZE PP_SIZE
export LOG_LAUNCH_SCRIPT="${SCRIPT_DIR}/$(basename -- "${BASH_SOURCE[0]}")"
exec python3 "${PROJECT_DIR}/tools/log_run.py" "${LOG_ARGS[@]}" -- \
    python3 -m sglang.launch_server "${SERVER_ARGS[@]}"
