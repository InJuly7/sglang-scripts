#!/usr/bin/env bash
set -eo pipefail

# Decode 统一入口；网络检测和日志采集共用 tools/ 下的工具。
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
  MEM_FRACTION_STATIC 可覆盖显存比例，默认 EP16=0.90，其余 EP=0.80。
  --fake-prefill              使用 fake 后端，模拟接受长度默认 4（可覆盖）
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
    # network.py 只输出固定变量名和经过 shell 引用的 export 语句。
    NETWORK_EXPORTS=$(python3 "${PROJECT_DIR}/tools/network.py" \
        --rank "${NODE_RANK:-0}" "${NETWORK_ARGS[@]}")
    eval "$NETWORK_EXPORTS"
fi

# ==================== 基础变量 ====================
# 默认地址与节点数支持环境覆盖；模型路径保持现有配置。
LOCAL_IP="${LOCAL_IP:-10.41.103.19}"
PORT="${PORT:-30032}"
MASTER_IP="${MASTER_IP:-10.41.103.19}"
DIST_PORT="${DIST_PORT:-5000}"
NNODES="${NNODES:-1}"
NODE_RANK="${NODE_RANK:-0}"
export TP_SIZE="${TP_SIZE:-8}"
export DP_SIZE="${DP_SIZE:-8}"
export EP_SIZE="${EP_SIZE:-8}"

for name in TP_SIZE DP_SIZE EP_SIZE NNODES; do
    if [[ ! "${!name}" =~ ^[1-9][0-9]*$ ]]; then
        printf '%s 必须是正整数\n' "$name" >&2; exit 2
    fi
done

# 显存预算按 EP 选择默认值；显式环境变量优先。
case "$EP_SIZE" in
    16) export MEM_FRACTION_STATIC="${MEM_FRACTION_STATIC:-0.90}" ;;
    *)  export MEM_FRACTION_STATIC="${MEM_FRACTION_STATIC:-0.80}" ;;
esac
MODEL_PATH="/model/GLM-5.3-Flash-CHANNEL-INT8-w8a8-v3-same-as-iter_0033200"
DRAFT_MODEL_PATH="/model/GLM-5.3-Flash-CHANNEL-INT8-w8a8-v3-same-as-iter_0033200"

# 网络控制值先定义，供后续网卡 / HCA 选项展开。
export SOCKET_IFNAME="${SOCKET_IFNAME:-enp10s0f4u1}"
export IB_DEVICES="${IB_DEVICES:-mlx5_0,mlx5_1,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7}"

# ==================== 环境变量：按功能与外部库分类 ====================

# 模型 / KV 与 prefix cache
export SGLANG_CHUNKED_PREFIX_CACHE_THRESHOLD=0
export SGLANG_KVALLOC_KERNEL=1
export SGLANG_ASSIGN_EXTEND_CACHE_LOCS=1
export SGLANG_ASSIGN_REQ_TO_TOKEN_POOL=1
export SGLANG_GET_LAST_LOC=1

# HCU 调度
# ENABLE_SPEC_V2 是保留的旧开关，当前本地分支只提供移除提示。
export SGLANG_HCU_SPEC_ASYNC_SCHEDULING=1
export SGLANG_ENABLE_SPEC_V2=1

# MTP 接受长度策略
# 只在 --fake-prefill 模式启用模拟，真实 PD 模式清除继承值。
if [[ "$TRANSFER_BACKEND" == fake ]]; then
    export SGLANG_SIMULATE_ACC_LEN="${SGLANG_SIMULATE_ACC_LEN:-4}"
    export SGLANG_SIMULATE_ACC_METHOD=match-expected
else
    unset SGLANG_SIMULATE_ACC_LEN SGLANG_SIMULATE_ACC_METHOD
fi

# 专家均衡模拟始终清除。
unset SGLANG_SIMULATED_EXPERT_BALANCE

# 并行配置 / DP 调度同步
export SGLANG_NCCL_ALL_GATHER_IN_OVERLAP_SCHEDULER_SYNC_BATCH=1
export SGLANG_SCHEDULER_SKIP_ALL_GATHER=1

# Attention / DSA top-k 与 MTP metadata
export SGLANG_NSA_FUSE_TOPK=1
export SGLANG_DSA_FUSE_TOPK=1
export SGLANG_DSA_ENABLE_MTP_PRECOMPUTE_METADATA=0

# MoE / workspace 与激活策略
# workspace 为整数 token 容量，不是布尔开关。
export SGLANG_OPT_SWIGLU_CLAMP_FUSION=0
export SGLANG_REUSE_W8A8_INT8_EP_MOE_WORKSPACE=65536

# 旧配置 / runtime fast path
export SGLANG_ENABLE_RUNTIME_FAST_PATH=1

# FlashMLA / KV 索引
export SGLANG_CREATE_FLASHMLA_KV_INDICES_TRITON=1

# LightOp / routing、量化与 KV gather
export SGLANG_USE_LIGHTOP=1
export SGLANG_USE_LEGACY_FUSED_RMS_QUANT=0
export SGLANG_USE_FUSED_RMS_QUANT=1
export SGLANG_USE_FUSED_SILU_MUL_QUANT=1
export SGLANG_DSA_KPOOL_LIGHTOP_TOPK=1
export SGLANG_USE_LIGHTOP_PREFILL_DEQUANT=1
export SGLANG_DSA_HCU_USE_LIGHTOP_DECODE_GATHER=1
export SGLANG_USE_FUSED_SILU_MUL_CLAMP_QUANT=1

# AITER / MoE、AllReduce、mHC 与线性 attention
export SGLANG_USE_AITER_AR=0
export SGLANG_ROCM_USE_AITER_MOE=0
export SGLANG_ROCM_USE_AITER_TILELANG_MHC=1
unset PRINT_MOE_ARGS
export SGLANG_USE_AITER_CHUNK_GATED_DELTA_H_HIP=1

# TileLang / mHC 前后处理
export SGLANG_OPT_USE_TILELANG_MHC_PRE=1
export SGLANG_OPT_USE_TILELANG_MHC_POST=1

# DeepGEMM / MoE 与 mHC prenorm
export SGLANG_OPT_DEEPGEMM_HC_PRENORM=0
export SGLANG_USE_DEEPGEMM_MOE=1

# DeepEP / low-latency tuning
export SGLANG_DEEPEP_NUM_MAX_DISPATCH_TOKENS_PER_RANK=96
export DEEPEP_ENABLE_LL_LAYERED_OPT=1

# Mooncake / PD 传输
export MC_ENABLE_DEST_DEVICE_AFFINITY=1

# W8A8 dense GEMM / 实现策略
export W8A8_SUPPORT_METHODS=3

# hipBLASLt / tuning 与日志
unset HIPBLASLT_LOG_MASK
unset HIPBLASLT_LOG_FILE
export HIPBLASLT_TUNING_OVERRIDE_FILE=/home/song/glm53_flash/tunning_hipblaslt/hipblaslt.config

# rocBLAS / Tensile tuning 与日志
unset ROCBLAS_LAYER
unset ROCBLAS_LOG_PATH
unset ROCBLAS_LOG_TRACE_PATH
unset ROCBLAS_LOG_BENCH_PATH
unset ROCBLAS_LOG_PROFILE_PATH
unset TENSILE_DB
export ROCBLAS_TENSILE_LIBPATH=/home/song/glm53_flash/tunning_rocblas/library_gpu6

# ROCSHMEM / 拓扑与 RDMA 资源
# 拓扑路径保持由 TOPO_FILE 传入；与 Mooncake 的设备选择独立。
export ROCSHMEM_TOPO_FILE_FORCE=${TOPO_FILE}
unset ROCSHMEM_DISABLE_HDP_FLUSH
export ROCSHMEM_GDA_NUM_QPS_DEFAULT_CTX=288
export ROCSHMEM_MAX_NUM_CONTEXTS=96
export ROCSHMEM_HEAP_SIZE=1073741824
export ROCSHMEM_ALLOWED_IBV_DEVICES=${IB_DEVICES}
export ROCSHMEM_IB_GID_INDEX=0

# NCCL / RCCL 与 Gloo 网卡及 channel tuning
export NCCL_SOCKET_IFNAME="${SOCKET_IFNAME}"
export GLOO_SOCKET_IFNAME="${SOCKET_IFNAME}"
export NCCL_MIN_NCHANNELS=16
export NCCL_MAX_NCHANNELS=16
export NCCL_IB_DISABLE=0

# DCU / AllReduce stream 与 fence
export USE_DCU_CUSTOM_ALLREDUCE=0
export SGLANG_CUSTOM_ALLREDUCE_INPUT_FENCE=thread0
export ALLREDUCE_STREAM_WITH_COMPUTE=1

# HIP / kernel 提交、copy 与 Graph runtime
export HIP_KERNEL_EVENT_SYSTENFENCE=1
export HIP_KERNEL_BATCH_CEILING=100
export GPU_FORCE_BLIT_COPY_SIZE=16
export HIP_GRAPH_ACCUMULATE_DISPATCH=0
export HIP_GRAPH_USE_CMD_CACHE=0

# HSA / core dump、kernarg 与 AQL 队列
export HSA_ENABLE_COREDUMP=1
export HSA_KERNARG_POOL_SIZE=8388608
export ROC_AQL_QUEUE_SIZE=131072

# glibc / static TLS
export GLIBC_TUNABLES=glibc.rtld.optional_static_tls=0x40000

# CPU tuning / Tokenizers、Rayon、OpenMP 与数值计算库
export TOKENIZERS_PARALLELISM=false
export RAYON_NUM_THREADS=1
export OMP_NUM_THREADS=1
export MKL_NUM_THREADS=1
export OPENBLAS_NUM_THREADS=1
export NUMEXPR_NUM_THREADS=1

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

# HTTP 客户端 / 代理与绕过列表
unset HTTP_PROXY
unset HTTPS_PROXY
unset ALL_PROXY
unset http_proxy
unset https_proxy
unset all_proxy
export NO_PROXY="127.0.0.1,localhost,${LOCAL_IP},${MASTER_IP}"
export no_proxy="${NO_PROXY}"

# 观测 / kernel API 与 py-spy 诊断
unset SGLANG_KERNEL_API_LOGLEVEL
unset SGLANG_KERNEL_API_LOGDEST
export SGLANG_PYSPY_DUMP_BEFORE_CRASH=0

# 可选 INT8 ASM 未主动设置。
# export SGLANG_INT8_DEEPGEMM_ASM=1

# ==================== 启动配置项：按功能分类 ====================
SERVER_ARGS=(
    # 基础 / 模型与服务
    --model-path "${MODEL_PATH}"
    --trust-remote-code
    --host "${LOCAL_IP}"
    --port "${PORT}"
    --dtype bfloat16
    --quantization w8a8_int8

    # 并行配置 / TP、DP、EP、节点与 NUMA
    --dist-init-addr "${MASTER_IP}:${DIST_PORT}"
    --nnodes "${NNODES}"
    --node-rank "${NODE_RANK}"
    --tp-size "${TP_SIZE}"
    --dp-size "${DP_SIZE}"
    --ep-size "${EP_SIZE}"
    --moe-dense-tp-size 1
    --enable-dp-attention
    --enable-dp-lm-head
    --numa-node 0 0 0 0 1 1 1 1

    # 框架策略 / PD decode 角色
    --disaggregation-mode decode

    # MTP / draft、verify 与 DSA index 共享
    --speculative-algorithm EAGLE
    --speculative-num-steps 5
    --speculative-eagle-topk 1
    --speculative-num-draft-tokens 6
    --speculative-draft-model-path ${DRAFT_MODEL_PATH}
    --json-model-override-args '{"index_share_for_mtp_iteration": true}'
    --speculative-draft-lm-head-vp-size 8
    --enable-kda-replayssm-spec

    # Attention / DSA 与 KV layout
    --page-size 64
    --attention-backend nsa
    --kv-cache-dtype fp8_e4m3

    # 缓存 / prefix 与线性 attention 状态
    --disable-chunked-prefix-cache
    --disable-radix-cache
    --max-mamba-cache-size 320
    --mamba-scheduler-strategy no_buffer

    # MoE / token 通信与共享专家
    --disable-shared-experts-fusion
    --moe-a2a-backend deepep

    # Graph / prefill 与 decode capture
    --disable-piecewise-cuda-graph
    --cuda-graph-bs 1 2 3 4 5 6 7 8

    # 调度与内存 / 上下文、并发与静态预算
    --max-running-requests 128
    --mem-fraction-static "${MEM_FRACTION_STATIC}"
    --context-length 1048576
    --glm-adaptive-max-tokens

    # FlashMLA / DSA prefill 与 decode kernel
    --nsa-prefill-backend flashmla_auto
    --nsa-decode-backend flashmla_kv

    # Triton / 线性 attention kernel
    --linear-attn-backend triton

    # DeepEP / low-latency token dispatch 与 combine
    --deepep-mode low_latency

    # PD 传输 / Mooncake 或 fake 测试后端
    --disaggregation-bootstrap-port 8998
    --disaggregation-transfer-backend "${TRANSFER_BACKEND}"
    --disaggregation-ib-device ${IB_DEVICES}

    # XGrammar / 约束采样
    --grammar-backend xgrammar

    # 服务与观测 / parser、tokenizer worker 与指标
    --reasoning-parser glm45
    --tool-call-parser glm47
    --enable-cache-report
    --enable-metrics
    --tokenizer-worker-num=16

)

# ==================== 日志与启动 ====================
# 记录最终环境与完整参数；dry-run 在日志生成后返回，不启动模型进程。
export LOCAL_IP PORT MASTER_IP DIST_PORT NNODES NODE_RANK MODEL_PATH DRAFT_MODEL_PATH
export LOG_LAUNCH_SCRIPT="${SCRIPT_DIR}/$(basename -- "${BASH_SOURCE[0]}")"
exec python3 "${PROJECT_DIR}/tools/log_run.py" "${LOG_ARGS[@]}" -- \
    python3 -m sglang.launch_server "${SERVER_ARGS[@]}"
