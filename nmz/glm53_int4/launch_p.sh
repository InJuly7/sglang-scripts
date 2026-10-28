#!/usr/bin/env bash
set -eo pipefail

# 服务配置与启动总入口；网络检测和日志实现由独立 Python 工具负责。
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"
LOG_ARGS=()
RUNTIME_MODE=source
NETWORK_ARGS=()
USE_NETWORK=0

# 可选工具参数；不传网络参数时直接使用下面的默认网络配置。
while (( $# > 0 )); do
    case "$1" in
        --network) USE_NETWORK=1; shift ;;
        --rank|--master|--interface|--port|--dist-port|--ib-devices)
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
用法：bash launch_p.sh [参数]
  默认：使用脚本中的网络值，日志写到当前模型目录的 logs/。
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
        --ib-devices "${IB_DEVICES:-mlx5_0,mlx5_1,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7}" \
        "${NETWORK_ARGS[@]}")
    eval "$NETWORK_EXPORTS"
fi

# ==================== 基础变量 ====================
# 默认地址保留原角色所在节点；更换机器通过网络参数或环境变量覆盖。
LOCAL_IP="${LOCAL_IP:-10.41.103.8}"
PORT="${PORT:-30032}"
MASTER_IP="${MASTER_IP:-${LOCAL_IP}}"
DIST_PORT="${DIST_PORT:-5000}"
BOOTSTRAP_PORT="${BOOTSTRAP_PORT:-8199}"
NNODES="${NNODES:-1}"
NODE_RANK="${NODE_RANK:-0}"
MODEL_PATH="${MODEL_PATH:-/model/GLM-5.3-Channel-INT4-w4a8}"
SOCKET_IFNAME="${SOCKET_IFNAME:-enp10s0f4u1}"
IB_DEVICES="${IB_DEVICES:-mlx5_0,mlx5_1,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7}"

export NO_PROXY="*" no_proxy="*"
# 让标准输出和标准错误不经过 Python 的缓冲，及时输出日志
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


# 部署源码搜索路径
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


SERVER_ARGS=(
    # 模型/量化/sglang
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

    # 并行方式
    --dist-init-addr "${MASTER_IP}:${DIST_PORT}"
    --nnodes "$NNODES"
    --node-rank "$NODE_RANK"
    --attn-cp-size 8
    --enable-nsa-prefill-context-parallel
    --nsa-prefill-cp-mode round-robin-split
    --tp-size 8
    --moe-dense-tp-size 1
    --ep-size 8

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

    # pd disaggregation
    --disaggregation-mode prefill
    --disaggregation-transfer-backend mooncake
    --disaggregation-bootstrap-port "${BOOTSTRAP_PORT}"
    --disaggregation-ib-device "${IB_DEVICES}"
)


export LOCAL_IP PORT MASTER_IP DIST_PORT NNODES NODE_RANK MODEL_PATH
export LOG_LAUNCH_SCRIPT="${SCRIPT_DIR}/$(basename -- "${BASH_SOURCE[0]}")"
exec python3 "${PROJECT_DIR}/tools/log_run.py" "${LOG_ARGS[@]}" -- \
    python3 -m sglang.launch_server "${SERVER_ARGS[@]}"
