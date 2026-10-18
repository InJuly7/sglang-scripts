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
用法：bash launch_p.sh [参数]
  默认：使用脚本中的网络值，日志写到当前模型目录的 logs/。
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
# 服务地址与模型并行实例；默认单节点。PP、DP 未显式设置。
LOCAL_IP="${LOCAL_IP:-10.41.103.19}"
PORT="${PORT:-30032}"
MASTER_IP="${MASTER_IP:-10.41.103.19}"
DIST_PORT="${DIST_PORT:-5000}"
NNODES="${NNODES:-1}"
NODE_RANK="${NODE_RANK:-0}"

# 目标模型与 MTP draft 的 checkpoint 来源。
MODEL_PATH="/model/GLM-5.3-Flash-CHANNEL-INT8-w8a8-v3-same-as-iter_0033200"
DRAFT_MODEL_PATH="/model/GLM-5.3-Flash-CHANNEL-INT8-w8a8-v3-same-as-iter_0033200"

# 网络控制变量
export SOCKET_IFNAME="${SOCKET_IFNAME:-enp10s0f4u1}"
export IB_DEVICES="${IB_DEVICES:-mlx5_0,mlx5_1,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7}"

# ==================== 框架侧策略 ====================
# PD 分离、HiCache 容量/布局、MoE 后端和 Graph 策略主要在启动参数中设置。

# 模型 / 长上下文策略
export SGLANG_ALLOW_OVERWRITE_LONGER_CONTEXT_LEN=1

# MTP / HCU 调度策略
export SGLANG_HCU_SPEC_ASYNC_SCHEDULING=1
unset SGLANG_SIMULATE_ACC_LEN SGLANG_SIMULATE_ACC_METHOD

# prefix cache 与 KV 地址管理
export SGLANG_CHUNKED_PREFIX_CACHE_THRESHOLD=0
export SGLANG_KVALLOC_KERNEL=1
export SGLANG_ASSIGN_EXTEND_CACHE_LOCS=1
export SGLANG_ASSIGN_REQ_TO_TOKEN_POOL=1
export SGLANG_GET_LAST_LOC=1

# HiCache / HCU 搬运实现选择
export SGLANG_USE_HICACHE_OPTIMIZATION_KERNEL=1

# MoE / workspace 与激活处理策略
# workspace 是整数容量；0 表示不复用，不是布尔默认。
export SGLANG_REUSE_W8A8_INT8_EP_MOE_WORKSPACE=0
export SGLANG_OPT_SWIGLU_CLAMP_FUSION=0
unset SGLANG_SIMULATED_EXPERT_BALANCE

# 输入 logprob 分块 / 显存策略
# 保留原脚本的旧名称别名；新 LOGPROB 名称若已设置，会优先被源码读取。
export SGLANG_ENABLE_LOGITS_PROCESSER_CHUNK=1
export SGLANG_LOGITS_PROCESSER_CHUNK_SIZE=1024

# 请求调度策略
export SGLANG_SCHEDULER_MAX_RECV_PER_POLL=8

# ==================== 外部库与算子实现 ====================

# FlashMLA / KV 与 KPool 索引
export SGLANG_CREATE_FLASHMLA_KV_INDICES_TRITON=1
export SGLANG_KERNEL_KPOOL_TOPK_SORT_WRITEBACK=1

# LightOp / routing、量化融合与 prefill dequant
# 各入口独立受模型、平台与库可用性约束；MQA workspace 按 GiB 换算。
export SGLANG_USE_LIGHTOP=1
export SGLANG_USE_FUSED_RMS_QUANT=1
export SGLANG_USE_FUSED_SILU_MUL_QUANT=1
export SGLANG_USE_FUSED_SILU_MUL_CLAMP_QUANT=1
export SGLANG_USE_LIGHTOP_PREFILL_DEQUANT=1
export SGLANG_DSA_HCU_MQA_LOGITS_WORKSPACE_GB=1

# AITER / MoE、AllReduce、mHC、KPool、线性 attention
export SGLANG_ROCM_USE_AITER_MOE=0
export SGLANG_USE_AITER_AR=0
export SGLANG_ROCM_USE_AITER_TILELANG_MHC=1
export SGLANG_DSA_KPOOL_AITER_TOPK=1
export SGLANG_USE_AITER_CHUNK_GATED_DELTA_H_HIP=1

# TileLang / mHC pre、post
export SGLANG_OPT_USE_TILELANG_MHC_PRE=1
export SGLANG_OPT_USE_TILELANG_MHC_POST=1

# DeepGEMM / MoE 与 mHC prenorm
export SGLANG_USE_DEEPGEMM_MOE=1
export SGLANG_OPT_DEEPGEMM_HC_PRENORM=0
# export SGLANG_INT8_DEEPGEMM_ASM=1
export SGLANG_DEEPGEMM_I8_SHAPE_DUMP_DIR=/tmp/deepgemm_shapes
export SGLANG_DEEPGEMM_I8_SHAPE_DUMP_STEPS=2  # 默认 2，设为 1 只采一次

# Mooncake / PD 传输
# 与 DeepEP 的 MoE dispatch/combine 分开配置。
export MC_ENABLE_DEST_DEVICE_AFFINITY=1

# hipBLASLt / dense W8A8 GEMM 与 tuning
# HCU 的 method 3 调用 hipBLASLt；具体调用路径见 p0_S5.md。
export W8A8_SUPPORT_METHODS=3
# 可选诊断未启用；仍执行下面两个 unset，清理继承值。
# export HIPBLASLT_LOG_MASK=32
unset HIPBLASLT_LOG_MASK
unset HIPBLASLT_LOG_FILE
# export HIPBLASLT_LOG_LEVEL=4

# hipBLASLt tuning 文件
export HIPBLASLT_TUNING_OVERRIDE_FILE=/home/song/glm53_flash/tunning_hipblaslt/hipblaslt.config

# rocBLAS / Tensile：以下全部保留为注释，不清理或覆盖父 shell 的同名值。
# unset ROCBLAS_LAYER
# unset ROCBLAS_LOG_PATH
# unset ROCBLAS_LOG_TRACE_PATH
# unset ROCBLAS_LOG_BENCH_PATH
# unset ROCBLAS_LOG_PROFILE_PATH
# unset TENSILE_DB
# export ROCBLAS_LAYER=3
# export ROCBLAS_LOG_TRACE_PATH="/path/to/rocblas_trace.log"
# export ROCBLAS_LOG_BENCH_PATH="/path/to/rocblas_bench.log"
# export TENSILE_DB=0x8000
export ROCBLAS_TENSILE_LIBPATH=/home/song/glm53_flash/tunning_rocblas/library_gpu6

# ==================== 通信与运行环境 ====================
# 外部 runtime 参数的默认与内部语义未在 sglang-das 中完整提供。

# ROCSHMEM / DeepEP 相关拓扑与 RDMA 资源
export ROCSHMEM_TOPO_FILE_FORCE="/home/song/glm53_flash/topo.config"
export ROCSHMEM_ALLOWED_IBV_DEVICES=${IB_DEVICES}
export ROCSHMEM_GDA_NUM_QPS_DEFAULT_CTX=288
export ROCSHMEM_MAX_NUM_CONTEXTS=60
export ROCSHMEM_IB_GID_INDEX=0

# NCCL / RCCL 与 Gloo / socket 网卡
export NCCL_SOCKET_IFNAME="${SOCKET_IFNAME}"
export GLOO_SOCKET_IFNAME="${SOCKET_IFNAME}"
unset NCCL_MIN_NCHANNELS
unset NCCL_MAX_NCHANNELS

# NCCL / RCCL channel tuning
export NCCL_SIMPLE_CHANNELS=32

# DCU AllReduce / stream 与 fence
export USE_DCU_CUSTOM_ALLREDUCE=0
export SGLANG_CUSTOM_ALLREDUCE_INPUT_FENCE=thread0
export ALLREDUCE_STREAM_WITH_COMPUTE=1

# HIP / kernel dispatch、copy、event
# SYSTENFENCE 保留原脚本拼写。
export HIP_KERNEL_EVENT_SYSTENFENCE=1
export HIP_KERNEL_BATCH_CEILING=100
export GPU_FORCE_BLIT_COPY_SIZE=16

# HIP Graph / runtime 参数
# 框架 prefill/decode Graph 仍在启动参数中显式关闭。
export HIP_GRAPH_ACCUMULATE_DISPATCH=1
export HIP_GRAPH_USE_CMD_CACHE=0

# HSA / core dump、kernarg、AQL 队列
export HSA_ENABLE_COREDUMP=1
export HSA_KERNARG_POOL_SIZE=8388608
export ROC_AQL_QUEUE_SIZE=131072

# glibc / static TLS
export GLIBC_TUNABLES=glibc.rtld.optional_static_tls=0x40000

# Python / 部署源码路径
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

# HTTP 客户端代理环境：只保留本地与集群地址的 no-proxy 列表。
unset HTTP_PROXY
unset HTTPS_PROXY
unset ALL_PROXY
unset http_proxy
unset https_proxy
unset all_proxy

# HTTP 客户端 / proxy bypass
export NO_PROXY="127.0.0.1,localhost,${LOCAL_IP},${MASTER_IP}"
export no_proxy="${NO_PROXY}"

# ==================== 服务与观测 ====================

# 生成式健康检查与 Uvicorn worker 管理
export SGLANG_ENABLE_HEALTH_ENDPOINT_GENERATION=1
export SGLANG_UVICORN_WORKER_STARTUP_TIMEOUT=1800
export SGLANG_UVICORN_WORKER_HEALTHCHECK_TIMEOUT=600

# py-spy / 故障诊断
export SGLANG_PYSPY_DUMP_BEFORE_CRASH=0

# ==================== 启动配置项 ====================
# 数组便于在参数组之间加注释；每个参数与值保留原脚本写法。
# TP8 / CP8 / EP8 共用 rank 集合，默认 PP1 / DP1，attention TP 宽度为 1。
# 未增加外部 Encoder 的 language-only 等参数。
SERVER_ARGS=(
    # 基础 / 模型与服务
    --model-path "${MODEL_PATH}"
    --trust-remote-code
    --quantization w8a8_int8
    --host "${LOCAL_IP}"
    --port "${PORT}"
    --random-seed 42

    # 基础 / 并行配置：TP、CP、EP、节点与 NUMA
    --dist-init-addr "${MASTER_IP}:${DIST_PORT}"
    --nnodes "${NNODES}"
    --node-rank "${NODE_RANK}"
    --tp-size 8
    --attn-cp-size 8
    --ep-size 8
    --numa-node 0 0 0 0 1 1 1 1

    # 框架策略 / PD prefill 角色
    --disaggregation-mode prefill

    # 框架策略 / MTP 与 DSA index 共享
    --speculative-algorithm EAGLE
    --speculative-num-steps 5
    --speculative-eagle-topk 1
    --speculative-num-draft-tokens 6
    --speculative-draft-model-path ${DRAFT_MODEL_PATH}
    --json-model-override-args '{"index_share_for_mtp_iteration": true}'

    # 框架策略 / attention、KV layout 与 prefill CP
    --attention-backend dsa
    --kv-cache-dtype fp8_e4m3
    --page-size 64
    --enable-prefill-cp
    --cp-strategy interleave
    --enable-dsa-cache-layer-split
    --mla-kv-prefetch-ring-size 1

    # 框架策略 / HiCache 与 prefix cache
    --enable-hierarchical-cache
    --hicache-size 25
    --hicache-write-policy write_through
    --hicache-io-backend kernel
    --hicache-mem-layout layer_first
    --disable-chunked-prefix-cache

    # 框架策略 / 线性 attention 状态缓存
    --mamba-full-memory-ratio 0.9
    --max-mamba-cache-size 96
    --mamba-radix-cache-strategy extra_buffer

    # 框架策略 / MoE 通信选择与执行重叠
    --moe-a2a-backend deepep
    --disable-shared-experts-fusion
    --enable-single-batch-overlap

    # 框架策略 / Graph
    --cuda-graph-backend-prefill disabled
    --cuda-graph-backend-decode disabled

    # 框架策略 / 长上下文、prefill 预算与内存调度
    --context-length 1048576
    --glm-adaptive-max-tokens
    --chunked-prefill-size 32768
    --max-prefill-tokens 32768
    --mem-fraction-static 0.8
    --max-running-requests 16

    # 外部库 / FlashMLA 的 DSA kernel
    --dsa-prefill-backend flashmla_sparse
    --dsa-decode-backend flashmla_kv

    # 外部库 / DeepEP normal 通信与 tuning
    --deepep-mode normal
    --deepep-config "/home/song/glm53_flash/ep_config.json"

    # 外部库 / Mooncake PD 传输
    --disaggregation-transfer-backend mooncake
    --disaggregation-bootstrap-port 8998
    --disaggregation-ib-device ${IB_DEVICES}

    # 外部库 / XGrammar
    --grammar-backend xgrammar

    # 服务与观测 / 预热、输出解析、worker、指标
    --warmups prefill_input_shapes
    --reasoning-parser glm45
    --tool-call-parser glm47
    --tokenizer-worker-num=8
    --enable-cache-report
    --enable-metrics

)

# ==================== 日志与启动 ====================
# 基础变量也交给日志工具；网络未启用检测时同样能记录最终值。
export LOCAL_IP PORT MASTER_IP DIST_PORT NNODES NODE_RANK MODEL_PATH DRAFT_MODEL_PATH
# 自动提供入口路径，日志按本脚本的注释和声明顺序展示。
export LOG_LAUNCH_SCRIPT="${SCRIPT_DIR}/$(basename -- "${BASH_SOURCE[0]}")"
exec python3 "${PROJECT_DIR}/tools/log_run.py" "${LOG_ARGS[@]}" -- \
    python3 -m sglang.launch_server "${SERVER_ARGS[@]}"
