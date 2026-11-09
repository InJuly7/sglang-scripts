#!/usr/bin/env bash
set -eo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"
LOG_ARGS=()
RUNTIME_MODE=source
USE_NETWORK=1
TRANSFER_BACKEND=mooncake
PORT="${PORT:-30032}"
DIST_PORT="${DIST_PORT:-5000}"
BOOTSTRAP_PORT="${BOOTSTRAP_PORT:-8199}"
MODEL_PATH="${MODEL_PATH:-/model/GLM-5.3-Channel-INT4-w4a8}"
SOCKET_IFNAME="${SOCKET_IFNAME-}"
IB_DEVICES="${IB_DEVICES-}"
LOCAL_IP="${LOCAL_IP-}"
MASTER_IP="${MASTER_IP:-}"
TP_SIZE="${TP_SIZE:-8}"
DP_SIZE="${DP_SIZE:-2}"
DCP_SIZE="${DCP_SIZE:-4}"
EP_SIZE="${EP_SIZE:-8}"
NODE_RANK="${NODE_RANK:-}"
NNODES="${NNODES:-}"


while (( $# > 0 )); do
    case "$1" in
        --fake-prefill) TRANSFER_BACKEND=fake; shift ;;
        --master-ip)
            if (( $# < 2 )) || [[ -z "$2" || "$2" == -* ]]; then
                printf '%s 需要主节点 IP\n' "$1" >&2; exit 2
            fi
            MASTER_IP="$2"; shift 2 ;;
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
用法：bash launch_d.sh [参数]
  默认：使用脚本中的网络值，日志写到 codex-output/MMDD/glm53_int4_pd/脚本名_HHMMSS.log。
  环境变量：TP_SIZE=8，DP_SIZE=8，EP_SIZE=8，NNODES=1；分别独立设置。
  --fake-prefill              使用 fake 后端，模拟接受长度默认 4
  --tp SIZE           设置 TP_SIZE（正整数）
  --dp SIZE           设置 DP_SIZE（正整数）
  --ep SIZE           设置 EP_SIZE（正整数）
            并行参数命令行优先于环境变量和脚本默认值。
  --rank RANK | -r RANK       设置 NODE_RANK（非负整数，默认 0）
  --nodes NODES | -n NODES    设置 NNODES（正整数，默认 1）
  --master-ip IP             设置 MASTER_IP，覆盖同名环境变量
            命令行优先于同名环境变量；非零 rank 必须设置 MASTER_IP。
  --network [--ib-devices DEVICES] [--socket-ifname IFACE] [--local-ip IP]
            只检测值为空的项；脚本默认值或显式指定的值直接使用。
            这三个参数任意一个也会启用网络工具。
            支持同名环境变量 IB_DEVICES、SOCKET_IFNAME、LOCAL_IP；命令行优先。
            端口由 Shell 环境变量配置；MASTER_IP 可用 --master-ip 设置。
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

if (( $USE_NETWORK )); then
    NETWORK_EXPORTS=$(python3 "${PROJECT_DIR}/tools/network.py" \
        --ib-devices "$IB_DEVICES" \
        --socket-ifname "$SOCKET_IFNAME" \
        --local-ip "$LOCAL_IP")
    eval "$NETWORK_EXPORTS"
fi

if [[ "$NODE_RANK" == 0 ]]; then
    MASTER_IP="${MASTER_IP:-${LOCAL_IP}}"
fi

case "$EP_SIZE" in
    32) MEM_FRACTION_STATIC="${MEM_FRACTION_STATIC:-0.90}" ;;
    16) MEM_FRACTION_STATIC="${MEM_FRACTION_STATIC:-0.85}" ;;
    8)  MEM_FRACTION_STATIC="${MEM_FRACTION_STATIC:-0.85}" ;;
    *) printf '未知参数：%s\n' "$EP_SIZE" >&2; exit 2 ;;
esac

if [[ "${RUNTIME_MODE}" == images ]]; then
    unset PYTHONPATH
else
    if [[ ! -f "${PROJECT_DIR}/code/sglang-das/python/sglang/__init__.py" ]]; then
        printf 'SGLang 源码不存在：%s；请放置源码，或用 --images 使用已安装的包\n' "${PROJECT_DIR}/code/sglang-das" >&2
        exit 2
    fi
    export PYTHONPATH="${PROJECT_DIR}/code/sglang-das/python"
fi

if [[ "$TRANSFER_BACKEND" == fake ]]; then
    export SGLANG_SIMULATE_ACC_LEN="${SGLANG_SIMULATE_ACC_LEN:-4}"
    export SGLANG_SIMULATE_ACC_METHOD=match-expected
else
    unset SGLANG_SIMULATE_ACC_LEN SGLANG_SIMULATE_ACC_METHOD
fi


# ==================== 环境变量 ====================
export NO_PROXY="*" no_proxy="*"
export TORCH_CPP_LOG_LEVEL=ERROR
export PYTHONWARNINGS="ignore"
export PYTHONUNBUFFERED=1

# Sglang
export SGLANG_ENABLE_SPEC_V2=1
export USE_DCU_CUSTOM_ALLREDUCE=0
export SGLANG_USE_AITER_AR=0
export ALLREDUCE_STREAM_WITH_COMPUTE=1
export SGLANG_CHUNKED_PREFIX_CACHE_THRESHOLD=0
export W8A8_SUPPORT_METHODS=3
export SGLANG_KVALLOC_KERNEL=1
export SGLANG_CREATE_EXTEND_AFTER_DECODE_SPEC_INFO=1
export SGLANG_CREATE_FLASHMLA_KV_INDICES_TRITON=1
export SGLANG_CREATE_CHUNKED_PREFIX_CACHE_KV_INDICES=1
export SGLANG_ASSIGN_EXTEND_CACHE_LOCS=1
export SGLANG_ASSIGN_REQ_TO_TOKEN_POOL=1
export SGLANG_GET_LAST_LOC=1
export SGLANG_DISAGGREGATION_ALL_CP_RANKS_TRANSFER=1
export SGLANG_DISAGGREGATION_BOOTSTRAP_TIMEOUT=1200
export SGLANG_DEBUG_RADIX_CACHE_TIME=0
export SGLANG_UVICORN_WORKER_HEALTHCHECK_TIMEOUT=120
export SGLANG_DSA_FUSE_TOPK=0
export SGLANG_NSA_FUSE_TOPK=0
export SGLANG_OPT_USE_TOPK_V2=0
export SGLANG_SCHEDULER_SKIP_ALL_GATHER=1
export SGLANG_ENABLE_HCU_CONCAT_MLA_ABSORB_Q=1
export SGLANG_DEBUG_DECODE_RADIX_CACHE=0
# export SGLANG_EXPERT_DISTRIBUTION_RECORDER_DIR=${PROJECT_DIR}/eplb/fakeprefill/records
# export SGLANG_EXPERIMENTAL_LPLB_STATIC_PROBS=${PROJECT_DIR}/eplb/fakeprefill/records/static_lp_probabilities_110K_bs1-12.pt

# NCCL
export NCCL_SOCKET_IFNAME="${SOCKET_IFNAME}"
export GLOO_SOCKET_IFNAME="${SOCKET_IFNAME}"
export NCCL_IB_HCA="${IB_DEVICES}"
# export NCCL_IB_DISABLE=0
export NCCL_MIN_NCHANNELS=16
export NCCL_MAX_NCHANNELS=16

# Lightop/Aiter
export SGLANG_USE_LIGHTOP=1
# export SGLANG_DSA_HCU_LIGHTOP_MASK_TOPK=1
# export LIGHTOP_SPARSE_MQA_GROUP6_ROWS_PER_CTA=3
export LIGHTOP_MQA_LOGITS_BETA_FP8=1
export SGLANG_USE_LIGHTOP_W4A8_MARLIN_MOE=0
export SGLANG_ROCM_USE_AITER_MOE=0

# DeepGEMM
# export SGLANG_USE_DEEPGEMM_MOE=1
export SGLANG_USE_W4A8_MASKED_HIPC=1

# DeepEP
export ROCSHMEM_ALLOWED_IBV_DEVICES="${IB_DEVICES}"
export ROCSHMEM_IB_GID_INDEX=0
export ROCSHMEM_GDR_DISABLE_XDP=0
export ROCSHMEM_BOOTSTRAP_SOCKET_IFNAME="${SOCKET_IFNAME}"
export SGLANG_DEEPEP_NUM_MAX_DISPATCH_TOKENS_PER_RANK=256
export DEEPEP_ENABLE_LL_LAYERED_OPT=1

# Mooncake
export MC_TE_FILTERS="${IB_DEVICES}"
export MC_ALLOWED_IBV_DEVICES=${IB_DEVICES}
export MC_GID_INDEX=0
export MC_ENABLE_DEST_DEVICE_AFFINITY=1

# HIP/HSA/GPU
export HIP_KERNEL_EVENT_SYSTENFENCE=1
export HIP_KERNEL_BATCH_CEILING=100
export HIP_VISIBLE_DEVICES="0,1,2,3,4,5,6,7"
export HIP_GRAPH_ACCUMULATE_DISPATCH=1
export HIP_GRAPH_USE_CMD_CACHE=1
export GPU_FORCE_BLIT_COPY_SIZE=16
export GPU_MAX_HW_QUEUES=3
export HSA_KERNARG_POOL_SIZE=8388608
export HSA_FORCE_FINE_GRAIN_PCIE=1
export HSA_USE_SVM=0
export ROC_AQL_QUEUE_SIZE=131072
export GLIBC_TUNABLES=glibc.rtld.optional_static_tls=0x40000


SERVER_ARGS=(
    # Model/Quantization/Sglang
    --model-path "${MODEL_PATH}"
    --trust-remote-code
    --context-length 1048576
    --quantization slimquant_w4a8_marlin
    --dtype bfloat16
    --host "${LOCAL_IP}"
    --port "${PORT}"
    --tokenizer-worker-num 8
    --page-size 64
    --max-running-requests 256
    # --cuda-graph-max-bs 16
    --cuda-graph-backend-decode disabled
    --dist-timeout 10000
    --watchdog-timeout 3600
    --reasoning-parser glm45
    --tool-call-parser glm47
    --enable-request-time-stats-logging
    # --load-balance-method total_tokens
    --load-balance-method round_robin
    --decode-log-interval 20
    --enable-metrics

    # Parallel
    --dist-init-addr "${MASTER_IP}:${DIST_PORT}"
    --nnodes "${NNODES}"
    --node-rank "${NODE_RANK}"
    --tp-size "${TP_SIZE}"
    --moe-dense-tp-size 1
    --dp-size "${DP_SIZE}"
    # --dcp-size "${DCP_SIZE}"
    # --dcp-comm-backend ag_rs 
    --enable-dp-attention
    --enable-dp-lm-head
    --ep-size "${EP_SIZE}"

    # Attention/KV cache
    --kv-cache-dtype fp8_e4m3
    --disable-radix-cache
    # --disaggregation-decode-enable-radix-cache
    --mem-fraction-static "${MEM_FRACTION_STATIC}"
    --enable-cache-report
    --dsa-decode-backend flashmla_kv

    # MOE/DeepEP
    --moe-a2a-backend deepep
    --deepep-mode low_latency
    


    # EPLB/LPLB
    # --expert-balancedness-report-mode both
    # --ep-num-redundant-experts 64
    # --ep-dispatch-algorithm static
    # --expert-distribution-recorder-mode stat
    # --expert-distribution-recorder-buffer-size -1
    
    # --init-expert-location ${PROJECT_DIR}/eplb/fakeprefill/records/static_mapping_110K_bs1-12.pt
    # --ep-dispatch-algorithm lp
    # --init-expert-location ${PROJECT_DIR}/eplb/fakeprefill/records/expert_distribution_recorder_110K_bs1-12.pt
    # --eplb-algorithm auto
    # --ep-dispatch-algorithm static
    # --ep-num-redundant-experts 64


    # MTP
    # --speculative-draft-lm-head-vp-size 8
    --speculative-algorithm EAGLE
    --json-model-override-args '{"index_share_for_mtp_iteration": false}'
    --speculative-num-steps 5
    --speculative-eagle-topk 1
    --speculative-num-draft-tokens 6

    # PD Disaggregation
    --disaggregation-mode decode
    --disaggregation-transfer-backend "${TRANSFER_BACKEND}"
    --disaggregation-ib-device "${IB_DEVICES}"
    --disaggregation-bootstrap-port "${BOOTSTRAP_PORT}"
)

export LOCAL_IP PORT MASTER_IP DIST_PORT NNODES NODE_RANK MODEL_PATH
export LOG_LAUNCH_SCRIPT="${SCRIPT_DIR}/$(basename -- "${BASH_SOURCE[0]}")"
exec python3 "${PROJECT_DIR}/tools/log_run.py" "${LOG_ARGS[@]}" -- \
    python3 -m sglang.launch_server "${SERVER_ARGS[@]}"
