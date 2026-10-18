#!/usr/bin/env bash
set -eo pipefail

# FP8 服务入口；按 docs/env.md 和 docs/config.md 的功能类别排版。
# 网络检测与日志复用 tools/ 下的工具；默认配置取自 original_scripts.md。
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"
LOG_ARGS=()
RUNTIME_MODE=source
NETWORK_ARGS=()
USE_NETWORK=0
# 原文分布式初始化端口固定为 2000；只在显式网络检测时覆盖。
FP8_DIST_PORT=2000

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
用法：bash launch_d.sh [参数]
  默认：使用脚本中的网络值，日志写到当前模型目录的 logs/。
  --network [-r RANK] [--master IP] [--interface IFACE]
            [--port PORT] [--dist-port PORT] [--ib-devices DEVICES]
            调用 network.py；映射到本角色端口、socket 网卡和 Mooncake HCA。
            单节点 TP8/EP8 入口只支持 rank 0；默认 HTTP 绑定仍为 0.0.0.0。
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

# ==================== 环境变量：按功能分类 ====================

# 入口配置 / 模型与 PD 服务地址
export MODEL_PATH="${MODEL_PATH:-/home/work/GLM-5.3-Flash-Channel-FP8-w8a8}"
export PREFILL_HOST="${PREFILL_HOST:-10.16.1.16}"
export PREFILL_PORT="${PREFILL_PORT:-8080}"
export DECODE_HOST="${DECODE_HOST:-10.16.1.26}"
export DECODE_PORT="${DECODE_PORT:-8080}"
export ROUTER_PORT="${ROUTER_PORT:-30005}"

# 模型与量化 / 长上下文（共享；保留原文两次声明）
export SGLANG_ALLOW_OVERWRITE_LONGER_CONTEXT_LEN=1
export SGLANG_ALLOW_OVERWRITE_LONGER_CONTEXT_LEN=1

# 模型与量化 / dense GEMM 实现（共享）
export W8A8_SUPPORT_METHODS=3

# 模型与量化 / 激活与量化融合（共享）
export SGLANG_OPT_SWIGLU_CLAMP_FUSION=0
export SGLANG_USE_FUSED_RMS_QUANT=1
export SGLANG_USE_FUSED_SILU_MUL_QUANT=1
export SGLANG_USE_FUSED_SILU_MUL_CLAMP_QUANT=1

# 模型与量化 / mHC 前后处理（共享）
export SGLANG_ROCM_USE_AITER_TILELANG_MHC=1
export SGLANG_OPT_USE_TILELANG_MHC_PRE=1
export SGLANG_OPT_USE_TILELANG_MHC_POST=1
export SGLANG_OPT_DEEPGEMM_HC_PRENORM=0

# Attention / DSA、FlashMLA KV 索引（共享）
export SGLANG_CREATE_FLASHMLA_KV_INDICES_TRITON=1

# Attention / DSA prefill dequant（prefill）
export SGLANG_USE_LIGHTOP_PREFILL_DEQUANT=1

# Attention / 线性 attention chunk 计算（prefill）
export SGLANG_USE_AITER_CHUNK_GATED_DELTA_H_HIP=1

# Attention / decode DSA top-k 与 MTP metadata
export SGLANG_NSA_FUSE_TOPK=1
export SGLANG_DSA_ENABLE_MTP_PRECOMPUTE_METADATA=0
export SGLANG_DSA_KPOOL_LIGHTOP_TOPK=1

# KV 与状态缓存 / prefix cache 与地址映射（共享）
export SGLANG_CHUNKED_PREFIX_CACHE_THRESHOLD=0
export SGLANG_KVALLOC_KERNEL=1
export SGLANG_ASSIGN_EXTEND_CACHE_LOCS=1
export SGLANG_ASSIGN_REQ_TO_TOKEN_POOL=1
export SGLANG_GET_LAST_LOC=1
export SGLANG_CREATE_CHUNKED_PREFIX_CACHE_KV_INDICES=1

# KV 与状态缓存 / HiCache 搬运实现（共享）
export SGLANG_USE_HICACHE_OPTIMIZATION_KERNEL=1

# MoE / 路由与专家 GEMM（共享）
export SGLANG_USE_LIGHTOP=1
export SGLANG_ROCM_USE_AITER_MOE=0
export SGLANG_USE_DEEPGEMM_MOE=1
export SGLANG_USE_FP8_W8A8_MOE=1

# 推测解码 / decode 后 extend 缓存信息
export SGLANG_CREATE_EXTEND_AFTER_DECODE_SPEC_INFO=1

# Graph 与执行 / HIP Graph runtime（共享）
export HIP_GRAPH_ACCUMULATE_DISPATCH=1
export HIP_GRAPH_USE_CMD_CACHE=0

# Graph 与执行 / HIP 提交、copy、event 与 HSA 队列（共享）
export HIP_KERNEL_EVENT_SYSTENFENCE=1
export HIP_KERNEL_BATCH_CEILING=100
export GPU_FORCE_BLIT_COPY_SIZE=16
export HSA_KERNARG_POOL_SIZE=8388608
export ROC_AQL_QUEUE_SIZE=131072

# 通信与 PD / socket、HCA 与 collective channel
export NCCL_SOCKET_IFNAME="${NCCL_SOCKET_IFNAME:-enp113s0f0np0}"
export GLOO_SOCKET_IFNAME="${GLOO_SOCKET_IFNAME:-enp113s0f0np0}"
export NCCL_IB_HCA="${NCCL_IB_HCA:-mlx5_2:1,mlx5_3:1,mlx5_4:1,mlx5_5:1,mlx5_6:1,mlx5_7:1,mlx5_8:1,mlx5_9:1}"
unset NCCL_TOPO_FILE RCCL_TOPO_FILE
export NCCL_MIN_NCHANNELS=16
export NCCL_MAX_NCHANNELS=16

# 通信与 PD / AllReduce stream 与 fence
export USE_DCU_CUSTOM_ALLREDUCE=0
export SGLANG_USE_AITER_AR=0
export SGLANG_CUSTOM_ALLREDUCE_INPUT_FENCE=thread0
export ALLREDUCE_STREAM_WITH_COMPUTE=1

# 通信与 PD / ROCSHMEM 拓扑与 RDMA 资源
export ROCSHMEM_TOPO_FILE_FORCE="${ROCSHMEM_TOPO_FILE_FORCE:-/home/work/deepseekv4/topo.config}"
# export ROCSHMEM_ALLOWED_IBV_DEVICES="${ROCSHMEM_ALLOWED_IBV_DEVICES:-mlx5_0,mlx5_1,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_8,mlx5_9}"
export ROCSHMEM_IB_GID_INDEX="${ROCSHMEM_IB_GID_INDEX:-0}"
export ROCSHMEM_GDA_NUM_QPS_DEFAULT_CTX=288
export ROCSHMEM_MAX_NUM_CONTEXTS=60
export ROCSHMEM_HEAP_SIZE=3173741824

# 通信与 PD / DeepEP low-latency tuning（decode）
export DEEPEP_ENABLE_LL_LAYERED_OPT=1
export SGLANG_DEEPEP_NUM_MAX_DISPATCH_TOKENS_PER_RANK=96

# 通信与 PD / Mooncake KV 传输与超时
export MC_ALLOWED_IBV_DEVICES="${MC_ALLOWED_IBV_DEVICES:-mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7,mlx5_8,mlx5_9}"
export MC_ENABLE_DEST_DEVICE_AFFINITY=1
export SGLANG_DISAGGREGATION_WAITING_TIMEOUT=3000
export SGLANG_DISAGGREGATION_BOOTSTRAP_TIMEOUT=3000
export SGLANG_DISAGGREGATION_TRANSFER_TIMEOUT=3000

# 服务与观测 / 健康检查、HTTP worker 与 Encoder header
export SGLANG_HEALTH_CHECK_TIMEOUT=3001
export SGLANG_ENABLE_HEALTH_ENDPOINT_GENERATION=1
export GLM_ENABLE_ENCODER_SESSION_ID_HEADER=1
export SGLANG_HTTP_WORKER_REUSE_PORT=1

# 服务与观测 / HSA 故障诊断
export HSA_ENABLE_COREDUMP=1

# 部署环境 / GPU 可见性
export HIP_VISIBLE_DEVICES="${HIP_VISIBLE_DEVICES:-0,1,2,3,4,5,6,7}"
export ROCR_VISIBLE_DEVICES="${ROCR_VISIBLE_DEVICES:-0,1,2,3,4,5,6,7}"
export CUDA_VISIBLE_DEVICES="${CUDA_VISIBLE_DEVICES:-0,1,2,3,4,5,6,7}"

# 部署环境 / glibc static TLS 与动态库
export GLIBC_TUNABLES=glibc.rtld.optional_static_tls=0x40000
export LD_LIBRARY_PATH=/home/work/dtk-26.10-blas-nightly-0914/lib/:$LD_LIBRARY_PATH

# 部署环境 / Tokenizers、OpenMP 与 Rayon CPU 线程
export TOKENIZERS_PARALLELISM=false
export OMP_NUM_THREADS=1
export RAYON_NUM_THREADS=1

# 部署环境 / Python 源码搜索路径（优先使用部署 checkout）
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

# ==================== 可选网络检测 ====================
# 显式传入 FP8 默认端口 / HCA，避免 network.py 的 INT8 默认值改变配置。
# 检测不改变 --host 0.0.0.0，不添加原文没有的 nnodes/node-rank 等 CLI。
if (( USE_NETWORK )); then
    NETWORK_EXPORTS=$(python3 "${PROJECT_DIR}/tools/network.py" \
        --rank 0 --port "${DECODE_PORT}" --dist-port 2000 \
        --ib-devices "${MC_ALLOWED_IBV_DEVICES}" "${NETWORK_ARGS[@]}")
    eval "$NETWORK_EXPORTS"
    if [[ "$NODE_RANK" != 0 ]]; then
        printf '%s\n' '此单节点 TP8/EP8 入口只支持 --rank 0' >&2
        exit 2
    fi
    export DECODE_PORT="${PORT}"
    export MC_ALLOWED_IBV_DEVICES="${IB_DEVICES}"
    export DECODE_HOST="${MASTER_IP}"
    FP8_DIST_PORT="${DIST_PORT}"
fi

# ==================== 启动配置项：按功能分类 ====================
# 原始 NSA CLI 名称保留；不从 INT8 入口复制或增加模型参数。
# 只修复公共环境中的粘行，保留每个变量的原始值。
ulimit -s 67108864

SERVER_ARGS=(
    # 模型与量化 / 模型加载、上下文与 dtype
    --model-path "$MODEL_PATH"
    --trust-remote-code
    --context-length 1048576
    --dtype bfloat16

    # 并行布局 / TP、DP、EP、attention CP 与 NUMA
    --dist-init-addr "${DECODE_HOST}:${FP8_DIST_PORT}"
    --tp-size 8
    --dp-size 8
    --ep-size 8
    --moe-dense-tp-size 1
    --enable-dp-attention
    --enable-dp-lm-head
    --numa-node 0 3 2 1 4 7 6 5

    # Attention / DSA 与 prefill CP
    --attention-backend nsa
    --nsa-prefill-backend flashmla_auto
    --nsa-decode-backend flashmla_kv
    --linear-attn-backend triton

    # KV 与状态缓存 / KV 存储与 prefix cache
    --kv-cache-dtype fp8_e4m3
    --page-size 64
    --disable-chunked-prefix-cache
    --disable-radix-cache

    # KV 与状态缓存 / 线性 attention 状态
    --max-mamba-cache-size 320
    --mamba-scheduler-strategy no_buffer

    # MoE / 共享专家与计算重叠
    --disable-shared-experts-fusion

    # 推测解码 / EAGLE 与 MTP index 共享
    --speculative-algorithm EAGLE
    --speculative-num-steps 5
    --speculative-eagle-topk 1
    --speculative-num-draft-tokens 6
    --json-model-override-args '{"index_share_for_mtp_iteration": true}'

    # 调度与内存 / prefill 预算、并发与显存
    --max-running-requests 64
    --mem-fraction-static 0.85

    # Graph 与执行 / prefill、decode capture
    --disable-piecewise-cuda-graph
    --cuda-graph-bs 1 2 4 6 8 10 12

    # 通信与 PD / DeepEP token dispatch 与 combine
    --moe-a2a-backend deepep
    --deepep-mode low_latency
    --deepep-config "$(dirname "$0")/ep_config.json"

    # 通信与 PD / PD 角色与 Mooncake KV 传输
    --disaggregation-mode decode
    --disaggregation-transfer-backend mooncake

    # 服务与观测 / HTTP、随机种子、parser、worker 与指标
    --host 0.0.0.0
    --port "$DECODE_PORT"
    --random-seed 42
    --reasoning-parser glm45
    --tool-call-parser glm47
    --enable-cache-report
    --enable-metrics
    --tokenizer-worker-num=8

)

# ==================== 日志与启动 ====================
# 所有服务配置已完成；日志按本文件的注释和声明顺序展示。
export LOG_LAUNCH_SCRIPT="${SCRIPT_DIR}/$(basename -- "${BASH_SOURCE[0]}")"
exec python3 "${PROJECT_DIR}/tools/log_run.py" "${LOG_ARGS[@]}" -- \
    python3 -m sglang.launch_server "${SERVER_ARGS[@]}"
