# INT4 Decode：EP8 与 EP16 完整对比

> 本文是合并前的历史记录。当前已统一为 `launch_d.sh`，用 `--fake-prefill` 切换 fake；TP/DP/EP/NNODES 可赋值，NCCL_IB_DISABLE 固定 0，DEEPEP_ENABLE_LL_LAYERED_OPT 固定 1。下文的行号对应合并前状态。

## 恢复状态与范围

两个脚本均已恢复到本次合并前的逐字节备份（文件修改时间为 2026-10-15 19:49:28），并通过 cmp 核对。
这里的“之前状态”指合并操作之前的本地状态，不是更早的 S9 快照或 Git HEAD。

- EP8：`nmz/glm53_int4/launch_d.sh`
- EP16：`nmz/glm53_int4/launch_d_ep16.sh`
- 只比较本地两个脚本；未更改模型参数、通信设置或源码版本，未启动服务。
- 对比实际启用的声明、unset、参数和覆盖逻辑；注释中的命令不算启用项。

## 有效配置差异（全部）

| 项目 | EP8 | EP16 |
| --- | --- | --- |
| `MASTER_IP` 未设置或为空时 | 跟随 `LOCAL_IP` | 固定为 `10.41.103.6` |
| `NNODES` 默认值 | `1`，允许环境变量覆盖 | `2`，允许环境变量覆盖 |
| `SGLANG_SIMULATE_ACC_LEN` | unset，清除父环境 | 默认 `4`；允许非空环境变量覆盖 |
| `SGLANG_SIMULATE_ACC_METHOD` | unset，清除父环境 | 强制 `match-expected` |
| `DEEPEP_ENABLE_LL_LAYERED_OPT` | 未设置、未清除，继承父环境 | 强制 `1` |
| `NCCL_IB_DISABLE` | 强制 `1` | 强制 `0` |
| `--tp-size` | 固定 `8` | 固定 `16` |
| `--dp-size` | 固定 `8` | 固定 `16` |
| `--ep-size` | 固定 `8` | 固定 `16` |
| `--disaggregation-transfer-backend` | `mooncake` | `fake` |

除了这些有效配置差异，只有帮助中的脚本名称和几处说明注释不同。

## 容易漏掉的行为

- **默认值相同不代表规则相同**：默认 LOCAL_IP 都是 10.41.103.6，因此默认 MASTER_IP 看起来相同。但只改 LOCAL_IP 时，EP8 的 MASTER_IP 跟随变化，EP16 仍是 10.41.103.6。
- **网络选项优先产生配置**：`--network` 或任一网络参数会运行同一个 `tools/network.py`；它设置 LOCAL_IP、MASTER_IP、NODE_RANK、端口和网卡，再进入脚本默认值。rank 0 使用本机 IP 作为 master，非零 rank 必须提供 `--master`。
- **节点数与通信开关目前没有联动**：EP8 即使 NNODES=2 仍强制 NCCL_IB_DISABLE=1；EP16 即使 NNODES=1 仍强制 NCCL_IB_DISABLE=0，并强制开启 layered。不能说现有脚本会按节点数自动切换。
- **“未设置”与“关闭”不同**：EP8 未声明 layered，父环境如已开启，它仍可能开启。EP16 的 1 会覆盖父环境的 0。
- **两个脚本都没有设置或清除 `SGLANG_SIMULATE_ACC_TOKEN_MODE`**：都会继承父环境。没有默认写入 fixed。
- **两个脚本都 unset `SGLANG_DEEPEP_NUM_MAX_DISPATCH_TOKENS_PER_RANK`**，不会保留父环境对它的设置。
- **拓扑文件规则相同**：都直接 `export ROCSHMEM_TOPO_FILE_FORCE=${TOPO_FILE}`，不检测文件是否存在。TOPO_FILE 未设置时会得到空值（脚本没有 set -u）。
- **TP/DP/EP 写死，NNODES 可覆盖**：恢复后没有 TP_SIZE、DP_SIZE、EP_SIZE 变量，也没有 --fake 选项。
- **Graph 配置相同**：两边都传 `--cuda-graph-max-bs 16`，都没有显式传 `--cuda-graph-backend-decode disabled`。

## 共同配置速查

| 类别 | 两边相同的设置 |
| --- | --- |
| 模型与量化 | 同一个 INT4 模型路径；bfloat16；slimquant_w4a8_marlin；context=1048576 |
| 地址默认值 | LOCAL_IP=10.41.103.6；PORT=30032；DIST_PORT=5000；NODE_RANK=0；socket 网卡 enp10s0f4u2 |
| 并行策略 | moe-dense-tp-size=1；enable-dp-attention；enable-dp-lm-head |
| Attention | flashmla_auto / flashmla_kv；SGLANG_OPT_USE_TOPK_V2=0；MLA absorb=1 |
| LightOp | SGLANG_USE_LIGHTOP=1；mask top-k 默认 1；GROUP6_ROWS_PER_CTA=3 |
| DeepEP | low_latency；moe-a2a-backend=deepep；清除 dispatch token 容量覆盖 |
| KV cache | page-size=64；fp8_e4m3；disable-radix-cache |
| MTP | EAGLE；steps=5；topk=1；draft tokens=6；draft lm head vp=8；index_share_for_mtp_iteration=false |
| 调度 | SGLANG_SCHEDULER_SKIP_ALL_GATHER=1；max-running-requests=128；chunked-prefill-size=-1 |
| 显存与 Graph | mem-fraction-static=0.858；cuda-graph-max-bs=16；HIP_GRAPH_USE_CMD_CACHE=1 |
| 通信 | IB 设备列表相同；Mooncake、ROCSHMEM、NCCL/Gloo 网卡声明相同，除表中 NCCL_IB_DISABLE 与 layered 差异 |
| 服务与观测 | decode 角色；dist-timeout=10000；watchdog=3600；glm45 / glm47 parser；tokenizer-worker-num=1；metrics 和统计开关相同 |
| 通用运行环境 | HIP/HSA、glibc、代理、日志和源码路径声明相同，完整值见下面逐项清单 |

## 逐项清单

以下保留 Shell 原始表达式，不将“继承父环境”误写为固定值。源码路径和日志虽然不是本次重点，也核对为一致。

### 环境变量与基础配置

相同 45 项，差异 6 项。

| 项目 | EP8 声明 | EP16 声明 |
| --- | --- | --- |
| [LOCAL_IP](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:63) | `"${LOCAL_IP:-10.41.103.6}"` | 相同 |
| [PORT](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:64) | `"${PORT:-30032}"` | 相同 |
| [MASTER_IP](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:65) | `"${MASTER_IP:-${LOCAL_IP}}"` | **`"${MASTER_IP:-10.41.103.6}"`** |
| [DIST_PORT](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:66) | `"${DIST_PORT:-5000}"` | 相同 |
| [NNODES](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:67) | `"${NNODES:-1}"` | **`"${NNODES:-2}"`** |
| [NODE_RANK](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:68) | `"${NODE_RANK:-0}"` | 相同 |
| [MODEL_PATH](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:71) | `"${MODEL_PATH:-/model/GLM-5.3-Channel-INT4-w4a16}"` | 相同 |
| [SOCKET_IFNAME](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:74) | `export "${SOCKET_IFNAME:-enp10s0f4u2}"` | 相同 |
| [IB_DEVICES](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:75) | `export "${IB_DEVICES:-mlx5_0,mlx5_1,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7}"` | 相同 |
| [SGLANG_SIMULATE_ACC_LEN](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:81) | `unset（清除继承值）` | **`export "${SGLANG_SIMULATE_ACC_LEN:-4}"`** |
| [SGLANG_SIMULATE_ACC_METHOD](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:81) | `unset（清除继承值）` | **`export match-expected`** |
| [SGLANG_SIMULATE_UNIFORM_EXPERTS](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:84) | `unset（清除继承值）` | 相同 |
| [SGLANG_SIMULATE_ROUND_ROBIN_EXPERTS](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:84) | `unset（清除继承值）` | 相同 |
| [SGLANG_SIMULATED_EXPERT_BALANCE](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:85) | `unset（清除继承值）` | 相同 |
| [SGLANG_SCHEDULER_SKIP_ALL_GATHER](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:88) | `export 1` | 相同 |
| [SGLANG_OPT_USE_TOPK_V2](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:91) | `export 0` | 相同 |
| [SGLANG_ENABLE_HCU_CONCAT_MLA_ABSORB_Q](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:92) | `export 1` | 相同 |
| [SGLANG_USE_LIGHTOP](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:95) | `export 1` | 相同 |
| [SGLANG_DSA_HCU_LIGHTOP_MASK_TOPK](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:96) | `export "${SGLANG_DSA_HCU_LIGHTOP_MASK_TOPK:-1}"` | 相同 |
| [LIGHTOP_SPARSE_MQA_GROUP6_ROWS_PER_CTA](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:97) | `export 3` | 相同 |
| [SGLANG_USE_DEEPGEMM_MOE](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:100) | `export 1` | 相同 |
| [SGLANG_DEEPEP_NUM_MAX_DISPATCH_TOKENS_PER_RANK](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:104) | `unset（清除继承值）` | 相同 |
| [MC_TE_FILTERS](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:107) | `export "${IB_DEVICES}"` | 相同 |
| [MC_GID_INDEX](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:108) | `export 0` | 相同 |
| [MC_ENABLE_DEST_DEVICE_AFFINITY](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:109) | `export 1` | 相同 |
| [SGLANG_DISAGGREGATION_ALL_CP_RANKS_TRANSFER](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:110) | `export 1` | 相同 |
| [SGLANG_DISAGGREGATION_BOOTSTRAP_TIMEOUT](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:111) | `export 1200` | 相同 |
| [ROCSHMEM_TOPO_FILE_FORCE](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:115) | `export ${TOPO_FILE}` | 相同 |
| [ROCSHMEM_ALLOWED_IBV_DEVICES](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:116) | `export "${IB_DEVICES}"` | 相同 |
| [ROCSHMEM_IB_GID_INDEX](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:117) | `export 0` | 相同 |
| [ROCSHMEM_GDR_DISABLE_XDP](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:118) | `export 0` | 相同 |
| [NCCL_SOCKET_IFNAME](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:122) | `export "${NCCL_SOCKET_IFNAME:-${SOCKET_IFNAME}}"` | 相同 |
| [GLOO_SOCKET_IFNAME](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:123) | `export "${GLOO_SOCKET_IFNAME:-${SOCKET_IFNAME}}"` | 相同 |
| [NCCL_IB_HCA](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:124) | `export "${IB_DEVICES}"` | 相同 |
| [NCCL_IB_DISABLE](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:125) | `export 1` | **`export 0`** |
| [ALLREDUCE_STREAM_WITH_COMPUTE](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:128) | `export 1` | 相同 |
| [HIP_KERNEL_EVENT_SYSTENFENCE](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:131) | `export 1` | 相同 |
| [HIP_KERNEL_BATCH_CEILING](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:132) | `export 100` | 相同 |
| [GPU_FORCE_BLIT_COPY_SIZE](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:133) | `export 16` | 相同 |
| [GPU_MAX_HW_QUEUES](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:134) | `export 3` | 相同 |
| [HIP_GRAPH_ACCUMULATE_DISPATCH](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:137) | `export 1` | 相同 |
| [HIP_GRAPH_USE_CMD_CACHE](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:138) | `export 1` | 相同 |
| [HSA_KERNARG_POOL_SIZE](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:141) | `export 8388608` | 相同 |
| [ROC_AQL_QUEUE_SIZE](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:142) | `export 131072` | 相同 |
| [GLIBC_TUNABLES](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:145) | `export glibc.rtld.optional_static_tls=0x40000` | 相同 |
| [SGLANG_SOURCE](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:148) | `"${SGLANG_SOURCE:-${SGLANG_SOURCE_ROOT:-${PROJECT_DIR}/code/sglang-das}}"` | 相同 |
| [PYTHONPATH](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:149) | `export "${SGLANG_SOURCE}/python${PYTHONPATH:+:${PYTHONPATH}}"` | 相同 |
| [NO_PROXY](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:152) | `export "*"` | 相同 |
| [no_proxy](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:152) | `export "*"` | 相同 |
| [SGLANG_UVICORN_WORKER_HEALTHCHECK_TIMEOUT](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:155) | `export 120` | 相同 |
| DEEPEP_ENABLE_LL_LAYERED_OPT | `未声明` | **`export 1`** |

### CLI 启动参数

相同 41 项，差异 4 项。

| 项目 | EP8 声明 | EP16 声明 |
| --- | --- | --- |
| [--model-path](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:161) | `"${MODEL_PATH}"` | 相同 |
| [--trust-remote-code](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:162) | `开启（无值开关）` | 相同 |
| [--context-length](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:163) | `1048576` | 相同 |
| [--quantization](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:164) | `slimquant_w4a8_marlin` | 相同 |
| [--dtype](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:165) | `bfloat16` | 相同 |
| [--dist-init-addr](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:168) | `"${MASTER_IP}:${DIST_PORT}"` | 相同 |
| [--nnodes](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:169) | `"$NNODES"` | 相同 |
| [--node-rank](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:170) | `"$NODE_RANK"` | 相同 |
| [--tp-size](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:171) | `8` | **`16`** |
| [--moe-dense-tp-size](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:172) | `1` | 相同 |
| [--dp-size](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:173) | `8` | **`16`** |
| [--ep-size](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:174) | `8` | **`16`** |
| [--enable-dp-attention](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:175) | `开启（无值开关）` | 相同 |
| [--enable-dp-lm-head](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:176) | `开启（无值开关）` | 相同 |
| [--nsa-prefill-backend](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:179) | `flashmla_auto` | 相同 |
| [--nsa-decode-backend](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:180) | `flashmla_kv` | 相同 |
| [--page-size](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:183) | `64` | 相同 |
| [--kv-cache-dtype](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:184) | `fp8_e4m3` | 相同 |
| [--disable-radix-cache](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:185) | `开启（无值开关）` | 相同 |
| [--moe-a2a-backend](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:188) | `deepep` | 相同 |
| [--deepep-mode](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:189) | `low_latency` | 相同 |
| [--speculative-draft-lm-head-vp-size](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:192) | `8` | 相同 |
| [--speculative-algorithm](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:193) | `EAGLE` | 相同 |
| [--json-model-override-args](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:194) | `'{"index_share_for_mtp_iteration": false}'` | 相同 |
| [--speculative-num-steps](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:195) | `5` | 相同 |
| [--speculative-eagle-topk](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:196) | `1` | 相同 |
| [--speculative-num-draft-tokens](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:197) | `6` | 相同 |
| [--mem-fraction-static](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:200) | `0.858` | 相同 |
| [--chunked-prefill-size](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:201) | `-1` | 相同 |
| [--max-running-requests](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:202) | `128` | 相同 |
| [--cuda-graph-max-bs](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:205) | `16` | 相同 |
| [--disaggregation-mode](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:208) | `decode` | 相同 |
| [--disaggregation-transfer-backend](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:209) | `mooncake` | **`fake`** |
| [--disaggregation-ib-device](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:210) | `"${IB_DEVICES}"` | 相同 |
| [--host](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:213) | `"${LOCAL_IP}"` | 相同 |
| [--port](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:214) | `"${PORT}"` | 相同 |
| [--dist-timeout](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:215) | `10000` | 相同 |
| [--watchdog-timeout](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:216) | `3600` | 相同 |
| [--reasoning-parser](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:217) | `glm45` | 相同 |
| [--tool-call-parser](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:218) | `glm47` | 相同 |
| [--tokenizer-worker-num](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:219) | `1` | 相同 |
| [--enable-cache-report](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:220) | `开启（无值开关）` | 相同 |
| [--enable-request-time-stats-logging](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:221) | `开启（无值开关）` | 相同 |
| [--enable-metrics](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:222) | `开启（无值开关）` | 相同 |
| [--expert-balancedness-report-mode](/home/song/program/sglang-scripts/nmz/glm53_int4/launch_d.sh:223) | `both` | 相同 |

## 工具调用与结构

两边 Shell 选项都是 `set -eo pipefail`。参数解析逻辑相同，支持 network/rank/master/interface/port/dist-port/ib-devices、镜像/源码记录、日志位置和 dry-run；唯一帮助文本差异是脚本名。

两边的 network.py 调用完全相同（包括默认 port=30032、dist-port=5000、rank=0 和 IB 列表）。服务命令都是 `python3 -m sglang.launch_server "${SERVER_ARGS[@]}"`，经同一个 tools/log_run.py 包装。最后 export 的基础变量列表、PYTHONUNBUFFERED 和 LOG_LAUNCH_SCRIPT 计算方式均一致（脚本文件名自然不同）。

## 复核记录

- 恢复后两个脚本分别与合并前备份逐字节一致。
- 两个脚本都通过 bash -n。
- 完整文本 diff 与逐项配置对比交叉核对，避免遗漏条件默认值和继承规则。
