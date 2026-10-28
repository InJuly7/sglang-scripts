#!/usr/bin/env bash
set -eo pipefail

# 服务配置与启动总入口；网络检测和日志实现由独立 Python 工具负责。
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"
LOG_ARGS=()
RUNTIME_MODE=source
NETWORK_ARGS=()
USE_NETWORK=0
TRANSFER_BACKEND=mooncake

# 可选工具参数；不传网络参数时直接使用下面的默认网络配置。
while (( $# > 0 )); do
    case "$1" in
        --fake-prefill) TRANSFER_BACKEND=fake; shift ;;
        --network) USE_NETWORK=1; shift ;;
        -r|--rank|--master|--interface|--port|--dist-port|--ib-devices)
            if (( $# < 2 )) || [[ -z "$2" || "$2" == --* ]]; then
                printf '%s 需要值\n' "$1" >&2; exit 2
            fi
            USE_NETWORK=1
            NETWORK_ARGS+=("$1" "$2"); shift 2 ;;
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
  默认：使用脚本中的网络值，日志写到当前模型目录的 logs/。
  环境变量：TP_SIZE=8，DP_SIZE=8，EP_SIZE=8，NNODES=1；分别独立设置。
  --fake-prefill              使用 fake 后端，模拟接受长度默认 4
  --network [-r RANK] [--master IP] [--interface IFACE]
            [--port PORT] [--dist-port PORT] [--ib-devices DEVICES]
            调用 network.py 检测并覆盖网络环境；以上任一参数也会启用检测。
  环境变量：CONTAINER_IMAGE 自动记录当前容器镜像
  --source | --images          源码模式（默认）/ 已安装包模式；自动切换 PYTHONPATH
  --log-dir DIR | --log-file FILE  指定日志目录或文件（文件追加写入）
  --dry-run                    只生成启动前日志，不启动 SGLang
HELP
            exit 0 ;;
        *) printf '未知参数：%s\n' "$1" >&2; exit 2 ;;
    esac
done

if (( USE_NETWORK )); then
    # 显式提供角色端口，避免 network.py 的默认端口覆盖 INT4 配置。
    # 网卡/IP 检测和参数接口与 INT8 模板相同。
    NETWORK_EXPORTS=$(python3 "${PROJECT_DIR}/tools/network.py" \
        --rank "${NODE_RANK:-0}" --port "${PORT:-30032}" \
        --dist-port "${DIST_PORT:-5000}" \
        --ib-devices "${IB_DEVICES:-mlx5_0,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7,mlx5_8,mlx5_9}" \
        "${NETWORK_ARGS[@]}")
    eval "$NETWORK_EXPORTS"
fi

# ==================== 基础变量 ====================
# 默认地址保留原角色所在节点；更换机器通过网络参数或环境变量覆盖。
LOCAL_IP="${LOCAL_IP:-10.41.103.6}"
PORT="${PORT:-30032}"
MASTER_IP="${MASTER_IP:-${LOCAL_IP}}"
DIST_PORT="${DIST_PORT:-5000}"
BOOTSTRAP_PORT="${BOOTSTRAP_PORT:-8199}"
NNODES="${NNODES:-1}"
NODE_RANK="${NODE_RANK:-0}"

TP_SIZE="${TP_SIZE:-8}"
DP_SIZE="${DP_SIZE:-8}"
EP_SIZE="${EP_SIZE:-8}"
case "$EP_SIZE" in
    16) MEM_FRACTION_STATIC="${MEM_FRACTION_STATIC:-0.90}" ;;
    8)  MEM_FRACTION_STATIC="${MEM_FRACTION_STATIC:-0.85}" ;;
    *) printf '未知参数：%s\n' "$EP_SIZE" >&2; exit 2 ;;
esac

MODEL_PATH="${MODEL_PATH:-/model/GLM-5.3-Channel-INT4-w4a8}"
SOCKET_IFNAME="${SOCKET_IFNAME:-enp10s0f4u2}"
IB_DEVICES="${IB_DEVICES:-mlx5_0,mlx5_1,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7}"

export NO_PROXY="*" no_proxy="*"
export TORCH_CPP_LOG_LEVEL=ERROR
export PYTHONWARNINGS="ignore"
# 让标准输出和标准错误不经过 Python 的缓冲，及时输出日志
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
export SGLANG_NSA_FUSE_TOPK=1
export SGLANG_OPT_USE_TOPK_V2=0
export SGLANG_SCHEDULER_SKIP_ALL_GATHER=1
export SGLANG_ENABLE_HCU_CONCAT_MLA_ABSORB_Q=1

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
export SGLANG_DEEPEP_NUM_MAX_DISPATCH_TOKENS_PER_RANK=64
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

# Python / 部署源码搜索路径
# 先设置环境，再启动日志工具；日志采集与服务进程继承相同的搜索路径。
if [[ "${RUNTIME_MODE}" == images ]]; then
    unset PYTHONPATH
else
    if [[ ! -f "${PROJECT_DIR}/code/sglang-das/python/sglang/__init__.py" ]]; then
        printf 'SGLang 源码不存在：%s；请放置源码，或用 --images 使用已安装的包\n' "${PROJECT_DIR}/code/sglang-das" >&2
        exit 2
    fi
    export PYTHONPATH="${PROJECT_DIR}/code/sglang-das/python"
fi


# MTP / 接受长度策略
# --fake-prefill 使用模拟接受长度，默认模式清除模拟变量。
if [[ "$TRANSFER_BACKEND" == fake ]]; then
    export SGLANG_SIMULATE_ACC_LEN="${SGLANG_SIMULATE_ACC_LEN:-4}"
    export SGLANG_SIMULATE_ACC_METHOD=match-expected
else
    unset SGLANG_SIMULATE_ACC_LEN SGLANG_SIMULATE_ACC_METHOD
fi



SERVER_ARGS=(
    # 模型/量化/sglang
    --model-path "${MODEL_PATH}"
    --trust-remote-code
    --context-length 1048576
    --quantization slimquant_w4a8_marlin
    --dtype bfloat16
    --host "${LOCAL_IP}"
    --port "${PORT}"
    --tokenizer-worker-num 8
    --page-size 64
    --max-running-requests 128
    --cuda-graph-max-bs 16
    --dist-timeout 10000
    --watchdog-timeout 3600
    --reasoning-parser glm45
    --tool-call-parser glm47
    --enable-request-time-stats-logging
    --load-balance-method total_tokens

    # 并行方式
    --dist-init-addr "${MASTER_IP}:${DIST_PORT}"
    --nnodes "${NNODES}"
    --node-rank "${NODE_RANK}"
    --tp-size "${TP_SIZE}"
    --moe-dense-tp-size 1
    --dp-size "${DP_SIZE}"
    --enable-dp-attention
    --enable-dp-lm-head
    --ep-size "${EP_SIZE}"

    # Attention/KV cache
    --kv-cache-dtype fp8_e4m3
    --disable-radix-cache
    --mem-fraction-static "${MEM_FRACTION_STATIC}"
    --enable-cache-report
    --nsa-decode-backend flashmla_kv

    # MOE/DeepEP
    --moe-a2a-backend deepep
    --deepep-mode low_latency
    --expert-balancedness-report-mode both
    --enable-metrics

    # MTP
    --speculative-draft-lm-head-vp-size 8
    --speculative-algorithm EAGLE
    --json-model-override-args '{"index_share_for_mtp_iteration": false}'
    --speculative-num-steps 3
    --speculative-eagle-topk 1
    --speculative-num-draft-tokens 4

    # pd disaggregation
    --disaggregation-mode decode
    --disaggregation-transfer-backend "${TRANSFER_BACKEND}"
    --disaggregation-ib-device "${IB_DEVICES}"
    --disaggregation-bootstrap-port "${BOOTSTRAP_PORT}"
)

export LOCAL_IP PORT MASTER_IP DIST_PORT NNODES NODE_RANK MODEL_PATH
export LOG_LAUNCH_SCRIPT="${SCRIPT_DIR}/$(basename -- "${BASH_SOURCE[0]}")"
exec python3 "${PROJECT_DIR}/tools/log_run.py" "${LOG_ARGS[@]}" -- \
    python3 -m sglang.launch_server "${SERVER_ARGS[@]}"
