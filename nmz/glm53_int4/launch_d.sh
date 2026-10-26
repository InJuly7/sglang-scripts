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
        --container|--image-config|--log-dir|--temp|--log-file)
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
  --container NAME             根据容器名配置记录镜像
  --source | --images          源码模式（默认）/ 已安装包模式；自动切换 PYTHONPATH
  --image-config FILE          镜像与容器名配置文件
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
NNODES="${NNODES:-1}"
NODE_RANK="${NODE_RANK:-0}"
export TP_SIZE="${TP_SIZE:-8}"
export DP_SIZE="${DP_SIZE:-8}"
export EP_SIZE="${EP_SIZE:-8}"

case "$EP_SIZE" in
    16) export MEM_FRACTION_STATIC="${MEM_FRACTION_STATIC:-0.90}" ;;
    *)  export MEM_FRACTION_STATIC="${MEM_FRACTION_STATIC:-0.80}" ;;
esac

for name in TP_SIZE DP_SIZE EP_SIZE NNODES; do
    if [[ ! "${!name}" =~ ^[1-9][0-9]*$ ]]; then
        printf '%s 必须是正整数\n' "$name" >&2; exit 2
    fi
done

# 模型路径保持 INT4 配置。
MODEL_PATH="${MODEL_PATH:-/model/GLM-5.3-Channel-INT4-w4a16}"

# 网络控制变量
export SOCKET_IFNAME="${SOCKET_IFNAME:-enp10s0f4u2}"
export IB_DEVICES="${IB_DEVICES:-mlx5_0,mlx5_1,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7}"

# ==================== 环境变量：按功能与外部库分类 ====================

# MTP / 接受长度策略
# --fake-prefill 使用模拟接受长度，默认模式清除模拟变量。
if [[ "$TRANSFER_BACKEND" == fake ]]; then
    export SGLANG_SIMULATE_ACC_LEN="${SGLANG_SIMULATE_ACC_LEN:-4}"
    export SGLANG_SIMULATE_ACC_METHOD=match-expected
else
    unset SGLANG_SIMULATE_ACC_LEN SGLANG_SIMULATE_ACC_METHOD
fi

# MoE / 专家路由策略
unset SGLANG_SIMULATE_UNIFORM_EXPERTS SGLANG_SIMULATE_ROUND_ROBIN_EXPERTS
unset SGLANG_SIMULATED_EXPERT_BALANCE

# 并行配置 / DP 调度同步
export SGLANG_SCHEDULER_SKIP_ALL_GATHER=1

# Attention / DSA top-k 与 MLA absorb
export SGLANG_OPT_USE_TOPK_V2=0
export SGLANG_ENABLE_HCU_CONCAT_MLA_ABSORB_Q=1

# LightOp / DSA top-k 与稀疏 MQA
export SGLANG_USE_LIGHTOP=1
export SGLANG_DSA_HCU_LIGHTOP_MASK_TOPK="${SGLANG_DSA_HCU_LIGHTOP_MASK_TOPK:-1}"
export LIGHTOP_SPARSE_MQA_GROUP6_ROWS_PER_CTA=3

# DeepGEMM / MoE 算子
export SGLANG_USE_DEEPGEMM_MOE=1

# DeepEP / low-latency dispatch token 容量
# 使用部署版本的默认容量，不覆盖 token 数。
unset SGLANG_DEEPEP_NUM_MAX_DISPATCH_TOKENS_PER_RANK
export DEEPEP_ENABLE_LL_LAYERED_OPT=1

# Mooncake / PD 传输与 bootstrap 超时
export MC_TE_FILTERS="${IB_DEVICES}"
export MC_GID_INDEX=0
export MC_ENABLE_DEST_DEVICE_AFFINITY=1
export SGLANG_DISAGGREGATION_ALL_CP_RANKS_TRANSFER=1
export SGLANG_DISAGGREGATION_BOOTSTRAP_TIMEOUT=1200

# ROCSHMEM / 拓扑与 RDMA 配置
# 拓扑路径由 TOPO_FILE 传入；与 Mooncake 的设备选择独立。
export ROCSHMEM_TOPO_FILE_FORCE=${TOPO_FILE}
export ROCSHMEM_ALLOWED_IBV_DEVICES="${IB_DEVICES}"
export ROCSHMEM_IB_GID_INDEX=0
export ROCSHMEM_GDR_DISABLE_XDP=0

# NCCL / RCCL 与 Gloo / socket 网卡与 IB 配置
# RCCL 始终启用 IB，与并行规模、节点数和 KV 传输后端无关。
export NCCL_SOCKET_IFNAME="${NCCL_SOCKET_IFNAME:-${SOCKET_IFNAME}}"
export GLOO_SOCKET_IFNAME="${GLOO_SOCKET_IFNAME:-${SOCKET_IFNAME}}"
export NCCL_IB_HCA="${IB_DEVICES}"
export NCCL_IB_DISABLE=0

# DCU / AllReduce stream
export ALLREDUCE_STREAM_WITH_COMPUTE=1

# HIP / kernel 提交、copy 与硬件队列
export HIP_KERNEL_EVENT_SYSTENFENCE=1
export HIP_KERNEL_BATCH_CEILING=100
export GPU_FORCE_BLIT_COPY_SIZE=16
export GPU_MAX_HW_QUEUES=3

# HIP Graph / runtime 参数
export HIP_GRAPH_ACCUMULATE_DISPATCH=1
export HIP_GRAPH_USE_CMD_CACHE=1

# HSA / kernarg 与 AQL 队列
export HSA_KERNARG_POOL_SIZE=8388608
export ROC_AQL_QUEUE_SIZE=131072

# glibc / static TLS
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

# HTTP 客户端 / 代理绕过
export NO_PROXY="*" no_proxy="*"

# 服务与观测 / Uvicorn worker 健康检查
export SGLANG_UVICORN_WORKER_HEALTHCHECK_TIMEOUT=120

# ==================== 启动配置项：按功能分类 ====================
# Bash 数组保留每个参数边界，不拼接命令字符串。
SERVER_ARGS=(
    # 模型与量化 / 加载、量化与上下文
    --model-path "${MODEL_PATH}"
    --trust-remote-code
    --context-length 1048576
    --quantization slimquant_w4a8_marlin
    --dtype bfloat16

    # 并行布局 / TP、DP、EP、CP 与节点
    --dist-init-addr "${MASTER_IP}:${DIST_PORT}"
    --nnodes "$NNODES"
    --node-rank "$NODE_RANK"
    --tp-size "$TP_SIZE"
    --moe-dense-tp-size 1
    --dp-size "$DP_SIZE"
    --ep-size "$EP_SIZE"
    --enable-dp-attention
    --enable-dp-lm-head

    # Attention / prefill 与 decode backend
    --nsa-prefill-backend flashmla_auto
    --nsa-decode-backend flashmla_kv

    # KV 与状态缓存 / dtype、page 与 prefix cache
    --page-size 64
    --kv-cache-dtype fp8_e4m3
    --disable-radix-cache

    # MoE 与通信 / DeepEP dispatch 与 combine
    --moe-a2a-backend deepep
    --deepep-mode low_latency

    # 推测解码 / EAGLE、draft 与 MTP
    --speculative-draft-lm-head-vp-size 8
    --speculative-algorithm EAGLE
    --json-model-override-args '{"index_share_for_mtp_iteration": false}'
    --speculative-num-steps 5
    --speculative-eagle-topk 1
    --speculative-num-draft-tokens 6

    # 调度与内存 / token 预算、并发与显存
    --mem-fraction-static "$MEM_FRACTION_STATIC"
    --chunked-prefill-size -1
    --max-running-requests 128

    # Graph 与执行 / capture
    --cuda-graph-max-bs 16

    # 通信与 PD / 角色、bootstrap 与 KV 传输
    --disaggregation-mode decode
    --disaggregation-transfer-backend "$TRANSFER_BACKEND"
    --disaggregation-ib-device "${IB_DEVICES}"

    # 服务与观测 / HTTP、parser、超时与指标
    --host "${LOCAL_IP}"
    --port "${PORT}"
    --dist-timeout 10000
    --watchdog-timeout 3600
    --reasoning-parser glm45
    --tool-call-parser glm47
    --tokenizer-worker-num 1
    --enable-cache-report
    --enable-request-time-stats-logging
    --enable-metrics
    --expert-balancedness-report-mode both

)

# ==================== 日志与启动 ====================
# 基础变量交给日志工具，默认日志目录和工具参数与 INT8 模板相同。
export LOCAL_IP PORT MASTER_IP DIST_PORT NNODES NODE_RANK MODEL_PATH
export PYTHONUNBUFFERED=1
# 自动提供入口路径，日志按本脚本的注释和声明顺序展示。
export LOG_LAUNCH_SCRIPT="${SCRIPT_DIR}/$(basename -- "${BASH_SOURCE[0]}")"
exec python3 "${PROJECT_DIR}/tools/log_run.py" "${LOG_ARGS[@]}" -- \
    python3 -m sglang.launch_server "${SERVER_ARGS[@]}"
