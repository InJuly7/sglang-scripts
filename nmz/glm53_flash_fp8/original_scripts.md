# GLM-5.3-Flash FP8 原始部署资料与启动脚本

来源：[飞书参考文档](https://kcnm6g5dkw5p.feishu.cn/wiki/SUtzwNbTQia1hOk8ik8cxPzJnCb)，以用户粘贴的原文为准。

本文件仅按二级标题拆分原始资料，脚本内的环境变量、配置项、声明顺序与注释保持原样，尚未进行功能重排。

## 基础环境

- 硬件：bw1101 72cu mlx网卡
- 镜像：`10.16.1.152:5000/jenkins/model_test_env/sglang:0.5.18-ubuntu22.04-dtk2604-py3.10-20260908-0235`

## 替换组件

DAS组件可从DAS Hub下载。

| 组件 | 版本 / 安装方式 |
| --- | --- |
| transformers | `5.16.1` |
| mooncake | `0.3.10.post1+das185.dtk2604.2608171032.g676b15` |
| lightop | `0.6.0+dtk2604.torch2110.2609091740.g3a803e` |
| Aiter | `0.1.6+dtk2604.torch2110.2609141923.g14d854` |
| sgl-kernel | 从源码编译安装 |

## 代码

GitHub - Alone-wl/sglang-das at `fix/remove-glm5-tool-parsers`

## 公共环境：common.sh

```bash
#!/usr/bin/env bash
# Shared environment for the HCU GLM-5.3-Flash FP8 recipes.
set -eo pipefail

# Prefer the checkout pulled by the deployment over the image's preinstalled
# sglang package.  The latter contains the same registration without
# ``exist_ok=True`` and otherwise masks the source fix below.
export PYTHONPATH="${SGLANG_SOURCE_ROOT:-/home/work/code/sglang-das}/python${PYTHONPATH:+:${PYTHONPATH}}"
export MODEL_PATH="${MODEL_PATH:-/home/work/GLM-5.3-Flash-Channel-FP8-w8a8}"
export PREFILL_HOST="${PREFILL_HOST:-10.16.1.16}"
export PREFILL_PORT="${PREFILL_PORT:-8080}"
export DECODE_HOST="${DECODE_HOST:-10.16.1.26}"
export DECODE_PORT="${DECODE_PORT:-8080}"
export ROUTER_PORT="${ROUTER_PORT:-30005}"

export SGLANG_ALLOW_OVERWRITE_LONGER_CONTEXT_LEN=1
export SGLANG_DISAGGREGATION_WAITING_TIMEOUT=3000
export SGLANG_DISAGGREGATION_BOOTSTRAP_TIMEOUT=3000
export SGLANG_DISAGGREGATION_TRANSFER_TIMEOUT=3000
export ROCSHMEM_TOPO_FILE_FORCE="${ROCSHMEM_TOPO_FILE_FORCE:-/home/work/deepseekv4/topo.config}"
export SGLANG_HEALTH_CHECK_TIMEOUT=3001

# Keep the device/network settings from the remote reference environment.  Set
# them in the shell before sourcing this file when a host uses different HCAs.
export HIP_VISIBLE_DEVICES="${HIP_VISIBLE_DEVICES:-0,1,2,3,4,5,6,7}"
export ROCR_VISIBLE_DEVICES="${ROCR_VISIBLE_DEVICES:-0,1,2,3,4,5,6,7}"
export CUDA_VISIBLE_DEVICES="${CUDA_VISIBLE_DEVICES:-0,1,2,3,4,5,6,7}"
export NCCL_SOCKET_IFNAME="${NCCL_SOCKET_IFNAME:-enp113s0f0np0}"
export GLOO_SOCKET_IFNAME="${GLOO_SOCKET_IFNAME:-enp113s0f0np0}"
export NCCL_IB_HCA="${NCCL_IB_HCA:-mlx5_2:1,mlx5_3:1,mlx5_4:1,mlx5_5:1,mlx5_6:1,mlx5_7:1,mlx5_8:1,mlx5_9:1}"
# export ROCSHMEM_ALLOWED_IBV_DEVICES="${ROCSHMEM_ALLOWED_IBV_DEVICES:-mlx5_0,mlx5_1,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_8,mlx5_9}"
export MC_ALLOWED_IBV_DEVICES="${MC_ALLOWED_IBV_DEVICES:-mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7,mlx5_8,mlx5_9}"export ROCSHMEM_IB_GID_INDEX="${ROCSHMEM_IB_GID_INDEX:-0}"
unset NCCL_TOPO_FILE RCCL_TOPO_FILE

export NCCL_MIN_NCHANNELS=16
export NCCL_MAX_NCHANNELS=16
export HSA_ENABLE_COREDUMP=1
export USE_DCU_CUSTOM_ALLREDUCE=0
export SGLANG_USE_AITER_AR=0
export SGLANG_CUSTOM_ALLREDUCE_INPUT_FENCE=thread0
export ALLREDUCE_STREAM_WITH_COMPUTE=1
export HIP_KERNEL_EVENT_SYSTENFENCE=1
export SGLANG_CHUNKED_PREFIX_CACHE_THRESHOLD=0
export GLIBC_TUNABLES=glibc.rtld.optional_static_tls=0x40000
export HIP_KERNEL_BATCH_CEILING=100
export GPU_FORCE_BLIT_COPY_SIZE=16
export HSA_KERNARG_POOL_SIZE=8388608
export ROC_AQL_QUEUE_SIZE=131072
export SGLANG_USE_LIGHTOP=1
export SGLANG_ROCM_USE_AITER_MOE=0
export SGLANG_KVALLOC_KERNEL=1
export SGLANG_CREATE_EXTEND_AFTER_DECODE_SPEC_INFO=1
export SGLANG_ASSIGN_EXTEND_CACHE_LOCS=1
export SGLANG_ASSIGN_REQ_TO_TOKEN_POOL=1
export SGLANG_GET_LAST_LOC=1
export SGLANG_CREATE_FLASHMLA_KV_INDICES_TRITON=1
export SGLANG_CREATE_CHUNKED_PREFIX_CACHE_KV_INDICES=1
export HIP_GRAPH_ACCUMULATE_DISPATCH=1
export HIP_GRAPH_USE_CMD_CACHE=0
export SGLANG_ROCM_USE_AITER_TILELANG_MHC=1
export SGLANG_OPT_USE_TILELANG_MHC_PRE=1
export SGLANG_OPT_USE_TILELANG_MHC_POST=1
export SGLANG_OPT_DEEPGEMM_HC_PRENORM=0
export SGLANG_OPT_SWIGLU_CLAMP_FUSION=0
export ROCSHMEM_GDA_NUM_QPS_DEFAULT_CTX=288
export ROCSHMEM_MAX_NUM_CONTEXTS=60
export ROCSHMEM_HEAP_SIZE=3173741824
export SGLANG_USE_DEEPGEMM_MOE=1
export SGLANG_USE_FP8_W8A8_MOE=1
export SGLANG_ENABLE_HEALTH_ENDPOINT_GENERATION=1
export W8A8_SUPPORT_METHODS=3
export SGLANG_ALLOW_OVERWRITE_LONGER_CONTEXT_LEN=1
export SGLANG_USE_AITER_CHUNK_GATED_DELTA_H_HIP=1
export SGLANG_USE_FUSED_RMS_QUANT=1
export SGLANG_USE_FUSED_SILU_MUL_QUANT=1
export SGLANG_USE_LIGHTOP_PREFILL_DEQUANT=1
export SGLANG_USE_FUSED_SILU_MUL_CLAMP_QUANT=1
export SGLANG_USE_HICACHE_OPTIMIZATION_KERNEL=1
export MC_ENABLE_DEST_DEVICE_AFFINITY=1
export GLM_ENABLE_ENCODER_SESSION_ID_HEADER=1
export SGLANG_HTTP_WORKER_REUSE_PORT=1
export TOKENIZERS_PARALLELISM=false
export OMP_NUM_THREADS=1
export RAYON_NUM_THREADS=1

export LD_LIBRARY_PATH=/home/work/dtk-26.10-blas-nightly-0914/lib/:$LD_LIBRARY_PATH
```

## 网卡拓扑：topo.config

```text
0000:9f:00.0 mlx5_2 2
0000:56:00.0 mlx5_3 3
0000:5d:00.0 mlx5_4 4
0000:05:00.0 mlx5_5 5
0000:e8:00.0 mlx5_6 6
0000:c1:00.0 mlx5_7 7
0000:ca:00.0 mlx5_8 8
0000:b1:00.0 mlx5_9 9
```

## DeepEP 配置：ep_config.json

```json
{
  "normal_dispatch": {
    "num_sms": 48,
    "num_max_nvl_chunked_send_tokens": 6,
    "num_max_nvl_chunked_recv_tokens": 256,
    "num_max_rdma_chunked_send_tokens": 6,
    "num_max_rdma_chunked_recv_tokens": 128
  },
  "normal_combine": {
    "num_sms": 48,
    "num_max_nvl_chunked_send_tokens": 4,
    "num_max_nvl_chunked_recv_tokens": 256,
    "num_max_rdma_chunked_send_tokens": 6,
    "num_max_rdma_chunked_recv_tokens": 128
  }
}
```

## Prefill 启动脚本

```bash
#!/usr/bin/env bash
source "$(dirname "$0")/common.sh"
ulimit -s 67108864

exec python3 -m sglang.launch_server  \
--model-path "$MODEL_PATH"  \
--trust-remote-code \
--host 0.0.0.0 \
--port "$PREFILL_PORT"  \
--random-seed 42 \
--context-length 1048576 \
--chunked-prefill-size 32768 \
--max-prefill-tokens 32768  \
--disable-shared-experts-fusion \
--disable-piecewise-cuda-graph  \
--disable-chunked-prefix-cache \
--disaggregation-mode prefill \
--disaggregation-transfer-backend mooncake  \
--mem-fraction-static 0.8 \
--max-running-requests 16 \
--max-mamba-cache-size 96  \
--mamba-scheduler-strategy extra_buffer \
--page-size 64 \
--disable-cuda-graph \
--enable-single-batch-overlap  \
--tp-size 8 \
--ep-size 8 \
--attn-cp-size 8 \
--enable-nsa-prefill-context-parallel  \
--nsa-prefill-cp-mode round-robin-split \
--moe-a2a-backend deepep \
--deepep-mode normal  \
--attention-backend nsa \
--nsa-prefill-backend flashmla_auto \
--nsa-decode-backend flashmla_kv  \
--kv-cache-dtype fp8_e4m3 \
--numa-node 0 3 2 1 4 7 6 5  \
--enable-hierarchical-cache \
--hicache-size 64 \
--hicache-write-policy write_through  \
--hicache-io-backend kernel \
--hicache-mem-layout layer_first \
--speculative-algorithm EAGLE  \
--speculative-num-steps 5 \
--speculative-eagle-topk 1 \
--speculative-num-draft-tokens 6  \
--enable-cache-report \
--enable-metrics \
--tokenizer-worker-num=8  \
--deepep-config "$(dirname "$0")/ep_config.json"  \
--json-model-override-args '{"index_share_for_mtp_iteration": true}'
```

## Decode EP8 启动脚本

```bash
#!/usr/bin/env bash
source "$(dirname "$0")/common.sh"
ulimit -s 67108864
export SGLANG_NSA_FUSE_TOPK=1
export DEEPEP_ENABLE_LL_LAYERED_OPT=1
export SGLANG_DEEPEP_NUM_MAX_DISPATCH_TOKENS_PER_RANK=96

export SGLANG_DSA_ENABLE_MTP_PRECOMPUTE_METADATA=0
export SGLANG_DSA_KPOOL_LIGHTOP_TOPK=1

exec python3 -m sglang.launch_server \
  --model-path "$MODEL_PATH" \
  --trust-remote-code \
  --host 0.0.0.0 \
  --port "$DECODE_PORT" \
  --dist-init-addr "$DECODE_HOST:2000" \
  --max-running-requests 64 \
  --random-seed 42 \
  --disable-shared-experts-fusion \
  --disable-piecewise-cuda-graph \
  --disable-chunked-prefix-cache \
  --disable-radix-cache \
  --cuda-graph-bs 1 2 4 6 8 10 12 \
  --mem-fraction-static 0.85 \
  --context-length 1048576 \
  --page-size 64 \
  --dtype bfloat16 \
  --max-mamba-cache-size 320 \
  --mamba-scheduler-strategy no_buffer \
  --tp-size 8 \
  --dp-size 8 \
  --ep-size 8 \
  --moe-dense-tp-size 1 \
  --enable-dp-attention \
  --enable-dp-lm-head \
  --moe-a2a-backend deepep \
  --deepep-mode low_latency \
  --attention-backend nsa \
  --nsa-prefill-backend flashmla_auto \
  --nsa-decode-backend flashmla_kv \
  --linear-attn-backend triton \
  --kv-cache-dtype fp8_e4m3 \
  --disaggregation-transfer-backend mooncake \
  --disaggregation-mode decode \
  --speculative-algorithm EAGLE \
  --speculative-num-steps 5 \
  --speculative-eagle-topk 1 \
  --speculative-num-draft-tokens 6 \
  --reasoning-parser glm45 \
  --tool-call-parser glm47 \
  --enable-cache-report \
  --enable-metrics \
  --tokenizer-worker-num=8 \
  --json-model-override-args '{"index_share_for_mtp_iteration": true}' \
  --numa-node 0 3 2 1 4 7 6 5 \
  --deepep-config "$(dirname "$0")/ep_config.json"
```

## Decode EP16（不推荐）：d1 / rank 0

```bash
#!/usr/bin/env bash
source "$(dirname "$0")/common.sh"
ulimit -s 67108864
export SGLANG_NSA_FUSE_TOPK=1
export DEEPEP_ENABLE_LL_LAYERED_OPT=1
export SGLANG_DEEPEP_NUM_MAX_DISPATCH_TOKENS_PER_RANK=96

export SGLANG_DSA_ENABLE_MTP_PRECOMPUTE_METADATA=0
export SGLANG_DSA_KPOOL_LIGHTOP_TOPK=1


exec python3 -m sglang.launch_server \
  --model-path "$MODEL_PATH" \
  --trust-remote-code \
  --host 0.0.0.0 \
  --port "$DECODE_PORT" \
  --dist-init-addr "$DECODE_HOST:2000" \
  --nnodes 2 \
  --node-rank 0 \
  --max-running-requests 128 \
  --random-seed 42 \
  --disable-shared-experts-fusion \
  --disable-piecewise-cuda-graph \
  --disable-chunked-prefix-cache \
  --disable-radix-cache \
  --cuda-graph-bs 1 2 4 6 8 10 12 \
  --mem-fraction-static 0.85 \
  --context-length 1048576 \
  --page-size 64 \
  --dtype bfloat16 \
  --max-mamba-cache-size 320 \
  --mamba-scheduler-strategy no_buffer \
  --tp-size 16 \
  --dp-size 16 \
  --ep-size 16 \
  --moe-dense-tp-size 1 \
  --enable-dp-attention \
  --enable-dp-lm-head \
  --moe-a2a-backend deepep \
  --deepep-mode low_latency \
  --attention-backend nsa \
  --nsa-prefill-backend flashmla_auto \
  --nsa-decode-backend flashmla_kv \
  --linear-attn-backend triton \
  --kv-cache-dtype fp8_e4m3 \
  --disaggregation-transfer-backend mooncake \
  --disaggregation-mode decode \
  --speculative-algorithm EAGLE \
  --speculative-num-steps 5 \
  --speculative-eagle-topk 1 \
  --speculative-num-draft-tokens 6 \
  --reasoning-parser glm45 \
  --tool-call-parser glm47 \
  --enable-cache-report \
  --enable-metrics \
  --tokenizer-worker-num=8 \
  --json-model-override-args '{"index_share_for_mtp_iteration": true}' \
  --numa-node 0 3 2 1 4 7 6 5 \
  --deepep-config "$(dirname "$0")/ep_config.json"
```

## Decode EP16（不推荐）：d2 / rank 1

```bash
#!/usr/bin/env bash
source "$(dirname "$0")/common.sh"
ulimit -s 67108864
export SGLANG_NSA_FUSE_TOPK=1
export DEEPEP_ENABLE_LL_LAYERED_OPT=1
export SGLANG_DEEPEP_NUM_MAX_DISPATCH_TOKENS_PER_RANK=96

export SGLANG_DSA_ENABLE_MTP_PRECOMPUTE_METADATA=0
export SGLANG_DSA_KPOOL_LIGHTOP_TOPK=1


exec python3 -m sglang.launch_server \
  --model-path "$MODEL_PATH" \
  --trust-remote-code \
  --host 0.0.0.0 \
  --port "$DECODE_PORT" \
  --dist-init-addr "$DECODE_HOST:2000" \
  --nnodes 2 \
  --node-rank 1 \
  --max-running-requests 128 \
  --random-seed 42 \
  --disable-shared-experts-fusion \
  --disable-piecewise-cuda-graph \
  --disable-chunked-prefix-cache \
  --disable-radix-cache \
  --cuda-graph-bs 1 2 4 6 8 10 12 \
  --mem-fraction-static 0.85 \
  --context-length 1048576 \
  --page-size 64 \
  --dtype bfloat16 \
  --max-mamba-cache-size 320 \
  --mamba-scheduler-strategy no_buffer \
  --tp-size 16 \
  --dp-size 16 \
  --ep-size 16 \
  --moe-dense-tp-size 1 \
  --enable-dp-attention \
  --enable-dp-lm-head \
  --moe-a2a-backend deepep \
  --deepep-mode low_latency \
  --attention-backend nsa \
  --nsa-prefill-backend flashmla_auto \
  --nsa-decode-backend flashmla_kv \
  --linear-attn-backend triton \
  --kv-cache-dtype fp8_e4m3 \
  --disaggregation-transfer-backend mooncake \
  --disaggregation-mode decode \
  --speculative-algorithm EAGLE \
  --speculative-num-steps 5 \
  --speculative-eagle-topk 1 \
  --speculative-num-draft-tokens 6 \
  --reasoning-parser glm45 \
  --tool-call-parser glm47 \
  --enable-cache-report \
  --enable-metrics \
  --tokenizer-worker-num=8 \
  --json-model-override-args '{"index_share_for_mtp_iteration": true}' \
  --numa-node 0 3 2 1 4 7 6 5 \
  --deepep-config "$(dirname "$0")/ep_config.json"
```

## Router 启动脚本

```bash
#!/usr/bin/env bash
set -eo pipefail
source "$(dirname "$0")/common.sh"
exec python3 -m sglang_router.launch_router --pd-disaggregation \
  --prefill "http://${PREFILL_HOST}:${PREFILL_PORT}" \
  --decode "http://${DECODE_HOST}:${DECODE_PORT}" \
  --policy cache_aware --port "${ROUTER_PORT}"
```

## 原文待核对项

以下仅作记录，本文件未修改对应原文：

- 公共环境中 `MC_ALLOWED_IBV_DEVICES` 与 `export ROCSHMEM_IB_GID_INDEX` 粘在同一行；后续整理需明确处理这处缺失换行。
- `SGLANG_ALLOW_OVERWRITE_LONGER_CONTEXT_LEN=1` 在公共环境中出现两次，均已保留。
- `ROCSHMEM_ALLOWED_IBV_DEVICES` 保持注释状态；`unset NCCL_TOPO_FILE RCCL_TOPO_FILE` 保持原样。
- 拓扑默认路径为 `/home/work/deepseekv4/topo.config`，不因本文件所在目录而替换。
- EP16 保留原文“不推荐”标记，d1、d2 分别保留固定的 rank 0、rank 1。
