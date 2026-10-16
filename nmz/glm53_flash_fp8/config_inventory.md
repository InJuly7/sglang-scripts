# GLM-5.3-Flash FP8 环境变量与配置项清单

以 [original_scripts.md](original_scripts.md) 的原文为基准，按 [env.md](../../docs/env.md) 和 [config.md](../../docs/config.md) 的功能类别整理。表内值是脚本中的表达式，不是源码默认值；共享表示原文两端都设置，计算阶段以各功能说明为准。详细用法见 [README.md](README.md)。

## 公共环境与入口控制值

以下设置在两个入口中相同。`MODEL_PATH`、PD 地址与端口属于入口控制值；即使被 export，实际服务配置仍通过 CLI 传递。

| 功能 | 环境变量 / 控制值 | 原始值 / 行为 |
| --- | --- | --- |
| 入口配置 / 模型与 PD 服务地址 | `MODEL_PATH` | `"${MODEL_PATH:-/home/work/GLM-5.3-Flash-Channel-FP8-w8a8}"` |
| 入口配置 / 模型与 PD 服务地址 | `PREFILL_HOST` | `"${PREFILL_HOST:-10.16.1.16}"` |
| 入口配置 / 模型与 PD 服务地址 | `PREFILL_PORT` | `"${PREFILL_PORT:-8080}"` |
| 入口配置 / 模型与 PD 服务地址 | `DECODE_HOST` | `"${DECODE_HOST:-10.16.1.26}"` |
| 入口配置 / 模型与 PD 服务地址 | `DECODE_PORT` | `"${DECODE_PORT:-8080}"` |
| 入口配置 / 模型与 PD 服务地址 | `ROUTER_PORT` | `"${ROUTER_PORT:-30005}"` |
| 模型与量化 / 长上下文（共享；保留原文两次声明） | `SGLANG_ALLOW_OVERWRITE_LONGER_CONTEXT_LEN` | `1` |
| 模型与量化 / 长上下文（共享；保留原文两次声明） | `SGLANG_ALLOW_OVERWRITE_LONGER_CONTEXT_LEN` | `1` |
| 模型与量化 / dense GEMM 实现（共享） | `W8A8_SUPPORT_METHODS` | `3` |
| 模型与量化 / 激活与量化融合（共享） | `SGLANG_OPT_SWIGLU_CLAMP_FUSION` | `0` |
| 模型与量化 / 激活与量化融合（共享） | `SGLANG_USE_FUSED_RMS_QUANT` | `1` |
| 模型与量化 / 激活与量化融合（共享） | `SGLANG_USE_FUSED_SILU_MUL_QUANT` | `1` |
| 模型与量化 / 激活与量化融合（共享） | `SGLANG_USE_FUSED_SILU_MUL_CLAMP_QUANT` | `1` |
| 模型与量化 / mHC 前后处理（共享） | `SGLANG_ROCM_USE_AITER_TILELANG_MHC` | `1` |
| 模型与量化 / mHC 前后处理（共享） | `SGLANG_OPT_USE_TILELANG_MHC_PRE` | `1` |
| 模型与量化 / mHC 前后处理（共享） | `SGLANG_OPT_USE_TILELANG_MHC_POST` | `1` |
| 模型与量化 / mHC 前后处理（共享） | `SGLANG_OPT_DEEPGEMM_HC_PRENORM` | `0` |
| Attention / DSA、FlashMLA KV 索引（共享） | `SGLANG_CREATE_FLASHMLA_KV_INDICES_TRITON` | `1` |
| Attention / DSA prefill dequant（prefill） | `SGLANG_USE_LIGHTOP_PREFILL_DEQUANT` | `1` |
| Attention / 线性 attention chunk 计算（prefill） | `SGLANG_USE_AITER_CHUNK_GATED_DELTA_H_HIP` | `1` |
| KV 与状态缓存 / prefix cache 与地址映射（共享） | `SGLANG_CHUNKED_PREFIX_CACHE_THRESHOLD` | `0` |
| KV 与状态缓存 / prefix cache 与地址映射（共享） | `SGLANG_KVALLOC_KERNEL` | `1` |
| KV 与状态缓存 / prefix cache 与地址映射（共享） | `SGLANG_ASSIGN_EXTEND_CACHE_LOCS` | `1` |
| KV 与状态缓存 / prefix cache 与地址映射（共享） | `SGLANG_ASSIGN_REQ_TO_TOKEN_POOL` | `1` |
| KV 与状态缓存 / prefix cache 与地址映射（共享） | `SGLANG_GET_LAST_LOC` | `1` |
| KV 与状态缓存 / prefix cache 与地址映射（共享） | `SGLANG_CREATE_CHUNKED_PREFIX_CACHE_KV_INDICES` | `1` |
| KV 与状态缓存 / HiCache 搬运实现（共享） | `SGLANG_USE_HICACHE_OPTIMIZATION_KERNEL` | `1` |
| MoE / 路由与专家 GEMM（共享） | `SGLANG_USE_LIGHTOP` | `1` |
| MoE / 路由与专家 GEMM（共享） | `SGLANG_ROCM_USE_AITER_MOE` | `0` |
| MoE / 路由与专家 GEMM（共享） | `SGLANG_USE_DEEPGEMM_MOE` | `1` |
| MoE / 路由与专家 GEMM（共享） | `SGLANG_USE_FP8_W8A8_MOE` | `1` |
| 推测解码 / decode 后 extend 缓存信息 | `SGLANG_CREATE_EXTEND_AFTER_DECODE_SPEC_INFO` | `1` |
| Graph 与执行 / HIP Graph runtime（共享） | `HIP_GRAPH_ACCUMULATE_DISPATCH` | `1` |
| Graph 与执行 / HIP Graph runtime（共享） | `HIP_GRAPH_USE_CMD_CACHE` | `0` |
| Graph 与执行 / HIP 提交、copy、event 与 HSA 队列（共享） | `HIP_KERNEL_EVENT_SYSTENFENCE` | `1` |
| Graph 与执行 / HIP 提交、copy、event 与 HSA 队列（共享） | `HIP_KERNEL_BATCH_CEILING` | `100` |
| Graph 与执行 / HIP 提交、copy、event 与 HSA 队列（共享） | `GPU_FORCE_BLIT_COPY_SIZE` | `16` |
| Graph 与执行 / HIP 提交、copy、event 与 HSA 队列（共享） | `HSA_KERNARG_POOL_SIZE` | `8388608` |
| Graph 与执行 / HIP 提交、copy、event 与 HSA 队列（共享） | `ROC_AQL_QUEUE_SIZE` | `131072` |
| 通信与 PD / socket、HCA 与 collective channel | `NCCL_SOCKET_IFNAME` | `"${NCCL_SOCKET_IFNAME:-enp113s0f0np0}"` |
| 通信与 PD / socket、HCA 与 collective channel | `GLOO_SOCKET_IFNAME` | `"${GLOO_SOCKET_IFNAME:-enp113s0f0np0}"` |
| 通信与 PD / socket、HCA 与 collective channel | `NCCL_IB_HCA` | `"${NCCL_IB_HCA:-mlx5_2:1,mlx5_3:1,mlx5_4:1,mlx5_5:1,mlx5_6:1,mlx5_7:1,mlx5_8:1,mlx5_9:1}"` |
| 通信与 PD / socket、HCA 与 collective channel | `NCCL_TOPO_FILE RCCL_TOPO_FILE` | `unset`，清除继承值 |
| 通信与 PD / socket、HCA 与 collective channel | `NCCL_MIN_NCHANNELS` | `16` |
| 通信与 PD / socket、HCA 与 collective channel | `NCCL_MAX_NCHANNELS` | `16` |
| 通信与 PD / AllReduce stream 与 fence | `USE_DCU_CUSTOM_ALLREDUCE` | `0` |
| 通信与 PD / AllReduce stream 与 fence | `SGLANG_USE_AITER_AR` | `0` |
| 通信与 PD / AllReduce stream 与 fence | `SGLANG_CUSTOM_ALLREDUCE_INPUT_FENCE` | `thread0` |
| 通信与 PD / AllReduce stream 与 fence | `ALLREDUCE_STREAM_WITH_COMPUTE` | `1` |
| 通信与 PD / ROCSHMEM 拓扑与 RDMA 资源 | `ROCSHMEM_TOPO_FILE_FORCE` | `"${ROCSHMEM_TOPO_FILE_FORCE:-/home/work/deepseekv4/topo.config}"` |
| 通信与 PD / ROCSHMEM 拓扑与 RDMA 资源 | `ROCSHMEM_ALLOWED_IBV_DEVICES` | `注释，未启用："${ROCSHMEM_ALLOWED_IBV_DEVICES:-mlx5_0,mlx5_1,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_8,mlx5_9}"` |
| 通信与 PD / ROCSHMEM 拓扑与 RDMA 资源 | `ROCSHMEM_IB_GID_INDEX` | `"${ROCSHMEM_IB_GID_INDEX:-0}"` |
| 通信与 PD / ROCSHMEM 拓扑与 RDMA 资源 | `ROCSHMEM_GDA_NUM_QPS_DEFAULT_CTX` | `288` |
| 通信与 PD / ROCSHMEM 拓扑与 RDMA 资源 | `ROCSHMEM_MAX_NUM_CONTEXTS` | `60` |
| 通信与 PD / ROCSHMEM 拓扑与 RDMA 资源 | `ROCSHMEM_HEAP_SIZE` | `3173741824` |
| 通信与 PD / Mooncake KV 传输与超时 | `MC_ALLOWED_IBV_DEVICES` | `"${MC_ALLOWED_IBV_DEVICES:-mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7,mlx5_8,mlx5_9}"` |
| 通信与 PD / Mooncake KV 传输与超时 | `MC_ENABLE_DEST_DEVICE_AFFINITY` | `1` |
| 通信与 PD / Mooncake KV 传输与超时 | `SGLANG_DISAGGREGATION_WAITING_TIMEOUT` | `3000` |
| 通信与 PD / Mooncake KV 传输与超时 | `SGLANG_DISAGGREGATION_BOOTSTRAP_TIMEOUT` | `3000` |
| 通信与 PD / Mooncake KV 传输与超时 | `SGLANG_DISAGGREGATION_TRANSFER_TIMEOUT` | `3000` |
| 服务与观测 / 健康检查、HTTP worker 与 Encoder header | `SGLANG_HEALTH_CHECK_TIMEOUT` | `3001` |
| 服务与观测 / 健康检查、HTTP worker 与 Encoder header | `SGLANG_ENABLE_HEALTH_ENDPOINT_GENERATION` | `1` |
| 服务与观测 / 健康检查、HTTP worker 与 Encoder header | `GLM_ENABLE_ENCODER_SESSION_ID_HEADER` | `1` |
| 服务与观测 / 健康检查、HTTP worker 与 Encoder header | `SGLANG_HTTP_WORKER_REUSE_PORT` | `1` |
| 服务与观测 / HSA 故障诊断 | `HSA_ENABLE_COREDUMP` | `1` |
| 部署环境 / GPU 可见性 | `HIP_VISIBLE_DEVICES` | `"${HIP_VISIBLE_DEVICES:-0,1,2,3,4,5,6,7}"` |
| 部署环境 / GPU 可见性 | `ROCR_VISIBLE_DEVICES` | `"${ROCR_VISIBLE_DEVICES:-0,1,2,3,4,5,6,7}"` |
| 部署环境 / GPU 可见性 | `CUDA_VISIBLE_DEVICES` | `"${CUDA_VISIBLE_DEVICES:-0,1,2,3,4,5,6,7}"` |
| 部署环境 / glibc static TLS 与动态库 | `GLIBC_TUNABLES` | `glibc.rtld.optional_static_tls=0x40000` |
| 部署环境 / glibc static TLS 与动态库 | `LD_LIBRARY_PATH` | `/home/work/dtk-26.10-blas-nightly-0914/lib/:$LD_LIBRARY_PATH` |
| 部署环境 / Tokenizers、OpenMP 与 Rayon CPU 线程 | `TOKENIZERS_PARALLELISM` | `false` |
| 部署环境 / Tokenizers、OpenMP 与 Rayon CPU 线程 | `OMP_NUM_THREADS` | `1` |
| 部署环境 / Tokenizers、OpenMP 与 Rayon CPU 线程 | `RAYON_NUM_THREADS` | `1` |
| 部署环境 / Python 源码搜索路径（优先使用部署 checkout） | `PYTHONPATH` | `"${SGLANG_SOURCE_ROOT:-/home/work/code/sglang-das}/python${PYTHONPATH:+:${PYTHONPATH}}"` |

## Decode 独有环境变量

| 功能 | 环境变量 | 原始值 |
| --- | --- | --- |
| Attention / decode DSA top-k | `SGLANG_NSA_FUSE_TOPK` | `1` |
| Attention / MTP metadata | `SGLANG_DSA_ENABLE_MTP_PRECOMPUTE_METADATA` | `0` |
| Attention / KPool top-k | `SGLANG_DSA_KPOOL_LIGHTOP_TOPK` | `1` |
| 通信与 PD / DeepEP low-latency | `DEEPEP_ENABLE_LL_LAYERED_OPT` | `1` |
| 通信与 PD / DeepEP dispatch token 上限 | `SGLANG_DEEPEP_NUM_MAX_DISPATCH_TOKENS_PER_RANK` | `96` |

## 启动配置项：Prefill 与 Decode EP8

“未设置”表示原文没有显式传入该参数，不推断为关闭。Decode 初始化端口仍默认 2000，只有显式网络检测时才使用检测结果。

| 功能 | 配置项 | Prefill | Decode EP8 |
| --- | --- | --- | --- |
| 模型与量化 / 模型加载、上下文与 dtype | `--model-path` | `"$MODEL_PATH"` | `"$MODEL_PATH"` |
| 模型与量化 / 模型加载、上下文与 dtype | `--trust-remote-code` | `开启（无值开关）` | `开启（无值开关）` |
| 模型与量化 / 模型加载、上下文与 dtype | `--context-length` | `1048576` | `1048576` |
| 并行布局 / TP、DP、EP、attention CP 与 NUMA | `--tp-size` | `8` | `8` |
| 并行布局 / TP、DP、EP、attention CP 与 NUMA | `--ep-size` | `8` | `8` |
| 并行布局 / TP、DP、EP、attention CP 与 NUMA | `--attn-cp-size` | `8` | `未设置` |
| 并行布局 / TP、DP、EP、attention CP 与 NUMA | `--numa-node` | `0 3 2 1 4 7 6 5` | `0 3 2 1 4 7 6 5` |
| Attention / DSA 与 prefill CP | `--attention-backend` | `nsa` | `nsa` |
| Attention / DSA 与 prefill CP | `--nsa-prefill-backend` | `flashmla_auto` | `flashmla_auto` |
| Attention / DSA 与 prefill CP | `--nsa-decode-backend` | `flashmla_kv` | `flashmla_kv` |
| Attention / DSA 与 prefill CP | `--enable-nsa-prefill-context-parallel` | `开启（无值开关）` | `未设置` |
| Attention / DSA 与 prefill CP | `--nsa-prefill-cp-mode` | `round-robin-split` | `未设置` |
| KV 与状态缓存 / KV 存储与 prefix cache | `--kv-cache-dtype` | `fp8_e4m3` | `fp8_e4m3` |
| KV 与状态缓存 / KV 存储与 prefix cache | `--page-size` | `64` | `64` |
| KV 与状态缓存 / KV 存储与 prefix cache | `--disable-chunked-prefix-cache` | `开启（无值开关）` | `开启（无值开关）` |
| KV 与状态缓存 / HiCache | `--enable-hierarchical-cache` | `开启（无值开关）` | `未设置` |
| KV 与状态缓存 / HiCache | `--hicache-size` | `64` | `未设置` |
| KV 与状态缓存 / HiCache | `--hicache-write-policy` | `write_through` | `未设置` |
| KV 与状态缓存 / HiCache | `--hicache-io-backend` | `kernel` | `未设置` |
| KV 与状态缓存 / HiCache | `--hicache-mem-layout` | `layer_first` | `未设置` |
| KV 与状态缓存 / 线性 attention 状态 | `--max-mamba-cache-size` | `96` | `320` |
| KV 与状态缓存 / 线性 attention 状态 | `--mamba-scheduler-strategy` | `extra_buffer` | `no_buffer` |
| MoE / 共享专家与计算重叠 | `--disable-shared-experts-fusion` | `开启（无值开关）` | `开启（无值开关）` |
| MoE / 共享专家与计算重叠 | `--enable-single-batch-overlap` | `开启（无值开关）` | `未设置` |
| 推测解码 / EAGLE 与 MTP index 共享 | `--speculative-algorithm` | `EAGLE` | `EAGLE` |
| 推测解码 / EAGLE 与 MTP index 共享 | `--speculative-num-steps` | `5` | `5` |
| 推测解码 / EAGLE 与 MTP index 共享 | `--speculative-eagle-topk` | `1` | `1` |
| 推测解码 / EAGLE 与 MTP index 共享 | `--speculative-num-draft-tokens` | `6` | `6` |
| 推测解码 / EAGLE 与 MTP index 共享 | `--json-model-override-args` | `'{"index_share_for_mtp_iteration": true}'` | `'{"index_share_for_mtp_iteration": true}'` |
| 调度与内存 / prefill 预算、并发与显存 | `--chunked-prefill-size` | `32768` | `未设置` |
| 调度与内存 / prefill 预算、并发与显存 | `--max-prefill-tokens` | `32768` | `未设置` |
| 调度与内存 / prefill 预算、并发与显存 | `--max-running-requests` | `16` | `64` |
| 调度与内存 / prefill 预算、并发与显存 | `--mem-fraction-static` | `0.8` | `0.85` |
| Graph 与执行 / prefill、decode capture | `--disable-piecewise-cuda-graph` | `开启（无值开关）` | `开启（无值开关）` |
| Graph 与执行 / prefill、decode capture | `--disable-cuda-graph` | `开启（无值开关）` | `未设置` |
| 通信与 PD / DeepEP token dispatch 与 combine | `--moe-a2a-backend` | `deepep` | `deepep` |
| 通信与 PD / DeepEP token dispatch 与 combine | `--deepep-mode` | `normal` | `low_latency` |
| 通信与 PD / DeepEP token dispatch 与 combine | `--deepep-config` | `"$(dirname "$0")/ep_config.json"` | `"$(dirname "$0")/ep_config.json"` |
| 通信与 PD / PD 角色与 Mooncake KV 传输 | `--disaggregation-mode` | `prefill` | `decode` |
| 通信与 PD / PD 角色与 Mooncake KV 传输 | `--disaggregation-transfer-backend` | `mooncake` | `mooncake` |
| 服务与观测 / HTTP、随机种子、parser、worker 与指标 | `--host` | `0.0.0.0` | `0.0.0.0` |
| 服务与观测 / HTTP、随机种子、parser、worker 与指标 | `--port` | `"$PREFILL_PORT"` | `"$DECODE_PORT"` |
| 服务与观测 / HTTP、随机种子、parser、worker 与指标 | `--random-seed` | `42` | `42` |
| 服务与观测 / HTTP、随机种子、parser、worker 与指标 | `--enable-cache-report` | `开启（无值开关）` | `开启（无值开关）` |
| 服务与观测 / HTTP、随机种子、parser、worker 与指标 | `--enable-metrics` | `开启（无值开关）` | `开启（无值开关）` |
| 服务与观测 / HTTP、随机种子、parser、worker 与指标 | `--tokenizer-worker-num` | `8` | `8` |
| 模型与量化 / 模型加载、上下文与 dtype | `--dtype` | `未设置` | `bfloat16` |
| 并行布局 / TP、DP、EP、attention CP 与 NUMA | `--dist-init-addr` | `未设置` | `"${DECODE_HOST}:${FP8_DIST_PORT}"` |
| 并行布局 / TP、DP、EP、attention CP 与 NUMA | `--dp-size` | `未设置` | `8` |
| 并行布局 / TP、DP、EP、attention CP 与 NUMA | `--moe-dense-tp-size` | `未设置` | `1` |
| 并行布局 / TP、DP、EP、attention CP 与 NUMA | `--enable-dp-attention` | `未设置` | `开启（无值开关）` |
| 并行布局 / TP、DP、EP、attention CP 与 NUMA | `--enable-dp-lm-head` | `未设置` | `开启（无值开关）` |
| Attention / DSA 与 prefill CP | `--linear-attn-backend` | `未设置` | `triton` |
| KV 与状态缓存 / KV 存储与 prefix cache | `--disable-radix-cache` | `未设置` | `开启（无值开关）` |
| Graph 与执行 / prefill、decode capture | `--cuda-graph-bs` | `未设置` | `1 2 4 6 8 10 12` |
| 服务与观测 / HTTP、随机种子、parser、worker 与指标 | `--reasoning-parser` | `未设置` | `glm45` |
| 服务与观测 / HTTP、随机种子、parser、worker 与指标 | `--tool-call-parser` | `未设置` | `glm47` |

## 附属配置与原文修复

两端保留 `ulimit -s 67108864`。DeepEP JSON 的 `normal_dispatch` / `normal_combine` 和网卡拓扑分别落盘为 [ep_config.json](ep_config.json)、[topo.config](topo.config)，内容不变。

公共环境中粘在一行的两个 `export` 已拆行，保留 `MC_ALLOWED_IBV_DEVICES` 的原始 HCA 列表和 `ROCSHMEM_IB_GID_INDEX` 默认值 0。`SGLANG_ALLOW_OVERWRITE_LONGER_CONTEXT_LEN` 的两次声明均保留；注释中的 ROCSHMEM HCA 设置没有启用。

网络与日志辅助控制值不属于模型配置。它们仅用于入口路径定位、参数解析、检测结果映射和日志收集，具体映射见 README。
