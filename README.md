# sglang-scripts

用于 SGLang 模型服务的启动、性能测试、性能分析和精度验证。

## 目录结构

```text
sglang-scripts/
├── code/                       # 源码：sglang-das、DeepEP、LightOP、DeepGEMM 等
├── container/                  # 镜像、容器配置与启动命令
│   └── start_container.sh      # 启动容器并设置 CONTAINER_IMAGE
├── nmz/                        # 按模型组织的服务配置
│   └── <模型名>/
│       ├── launch_ifb*.sh      # IFB 启动脚本
│       ├── launch_p*.sh        # PD 分离：Prefill 启动脚本
│       ├── launch_d*.sh        # PD 分离：Decode 启动脚本
│       └── <日志目录>/         # 模型运行日志
├── router/                     # PD 分离的请求路由
├── perf/                       # 性能测试脚本与测试日志
│   ├── bench.sh                # 统一性能测试入口，按参数选择数据集
│   ├── bench_decode.sh         # 原 Decode 性能测试，保留供对照
│   ├── bench_e2e.sh            # 原 E2E 性能测试，保留供对照
│   ├── decode_json_to_excel.py # Decode 结果转 Excel
│   └── e2e_json_to_excel.py    # E2E 结果转 Excel
├── prof/                       # 性能分析
│   ├── auto_capture_prof.py    # 自动捕获 Profile
│   └── merge_prof.py           # 合并 Profile
├── precision/                  # 精度与回复检查
│   ├── test_precision.py       # 使用 EvalScope 测试模型精度
│   └── chat.sh                 # 使用 curl 检查对话回复
├── tools/                      # 通用工具
│   ├── proxy_profile.sh        # 代理配置
│   ├── log_run.py              # 日志记录与运行环境采集
│   └── network.py              # 默认网卡、IPv4 和活动 IB 设备检测
├── docs/                       # 公共配置与环境说明
├── diagnostics/                # 问题排查记录
└── tmp/                        # 临时文件
```

模型目录为组织示例；不同模型的脚本、日志目录以实际配置为准。

## 架构约定

- **源码集中放在 `code/`**：从源码启动服务，方便阅读、修改和构建单元测试。
- **模型配置放在 `nmz/<模型名>/`**：每个模型维护自己的启动脚本和日志，支持 IFB 或 PD 分离部署。
- **通用能力放在 `tools/`**：复用代理、日志和网络配置；多节点使用同一套启动脚本，按节点配置 IP 和网卡。
- **验证按目的拆分**：`perf/` 测速度，`prof/` 分析瓶颈，`precision/` 检查精度和回复。

## 使用流程

1. **准备环境**：在 `code/` 放置源码，通过 `container/` 配置并启动容器。
2. **启动服务**：选择 `nmz/<模型名>/` 下的脚本；PD 分离时分别启动 Prefill、Decode 和路由。
3. **检查回复**：使用 `precision/chat.sh`，确认服务回复正常。
4. **按需验证**：运行性能测试、采集 Profile，或使用 EvalScope 评估精度。

具体参数见模型目录内的说明和启动脚本；公共配置见 [`docs/config.md`](docs/config.md) 与 [`docs/env.md`](docs/env.md)。

集群 hostname、IP 地址和默认网卡见 [集群网络清单](docs/CLUSTER_NETWORK.md)。

## 路径配置

- **服务运行模式**：默认源码模式，`PYTHONPATH` 固定为项目的 `code/sglang-das/python`，记录 Git commit / branch；传 `--images` 时清除 `PYTHONPATH`，使用已安装的 SGLang 包，不查询 Git。
- **服务日志**：默认写到 `codex-output/MMDD/<任务名>/日志名_HHMMSS.log`（INT4 P/D 为 `glm53_int4_pd`，INT4 IFB 为 `glm53_int4_ifb`，FP8 P/D 为 `glm53_flash_fp8_pd`，其余模型使用模型目录名）；可用 `--log-dir DIR` 或 `--log-file FILE` 覆盖。
- **镜像记录**：日志工具直接读取容器环境变量 `CONTAINER_IMAGE`，由 `container/start_container.sh` 创建容器时注入；未设置时记录为 `<未提供>`。
- **DTK 版本记录**：日志工具执行 `cat /opt/dtk/.dtk_version` 记录 DTK 安装版本，并在继承的运行环境中执行 `hy-smi --showdriverversion` 和 `hipcc --version`，不自行加载 DTK；采集失败记录警告。`glm53_int4` 的 P/D 启动脚本负责执行 `source /opt/dtk/env.sh`，加载失败则停止启动。
- **路径切换**：由各服务启动脚本设置并 export `PYTHONPATH`（`--images` 时 unset）；`tools/log_run.py` 只读取、记录并传递继承的环境。`--source` 可显式选择源码模式，不再接收目录参数。
- **测试与路由日志**：统一保存在 `codex-output/MMDD/perf/`、`codex-output/MMDD/route/`；精度测试与 chat 在 `precision/`，prof 抓取在 `prof/`。同秒重名会在日志名中加入序号，避免覆盖。perf 的 JSONL 与日志保持同名、同目录。

## INT4 Decode 启动

统一使用 `nmz/glm53_int4/launch_d.sh`，默认 TP/DP/EP=8、NNODES=1、Mooncake。
`TP_SIZE`、`DP_SIZE`、`EP_SIZE`、`NNODES` 分别独立赋值，默认值为 8、8、8、1。
原 `launch_d_ep16.sh` 保留原样供对照。

```bash
# 单节点 EP8，Mooncake
bash nmz/glm53_int4/launch_d.sh

# 双节点 EP16，fake；在两个节点分别执行（master 为 rank 0 的实际 IP）
TP_SIZE=16 DP_SIZE=16 EP_SIZE=16 NNODES=2 NODE_RANK=0 MASTER_IP=10.41.103.6 bash nmz/glm53_int4/launch_d.sh --fake-prefill --network
TP_SIZE=16 DP_SIZE=16 EP_SIZE=16 NNODES=2 NODE_RANK=1 MASTER_IP=10.41.103.6 bash nmz/glm53_int4/launch_d.sh --fake-prefill --network
```

`--fake-prefill` 切换 fake 后端，并模拟接受长度（默认 4，可用 `SGLANG_SIMULATE_ACC_LEN` 覆盖）。
所有模式固定 `NCCL_IB_DISABLE=0`、`DEEPEP_ENABLE_LL_LAYERED_OPT=1`。

合并前的历史对比见 [INT4 Decode 脚本对比](docs/int4_decode_comparison.md)。

## INT8 Decode 启动

统一使用 `nmz/glm5.3_flash_int8/launch_d.sh`，原 EP8、EP16 脚本保留供对照。
`TP_SIZE`、`DP_SIZE`、`EP_SIZE`、`NNODES` 独立设置，默认 8、8、8、1。
显存比例默认 EP16=0.90，其余 EP=0.80，可通过 `MEM_FRACTION_STATIC` 覆盖。

```bash
# EP8，真实 PD Decode
bash nmz/glm5.3_flash_int8/launch_d.sh

# EP16 双节点 fake；另一节点使用 NODE_RANK=1
TP_SIZE=16 DP_SIZE=16 EP_SIZE=16 NNODES=2 \
  NODE_RANK=0 MASTER_IP=10.41.103.19 bash nmz/glm5.3_flash_int8/launch_d.sh --fake-prefill --network
```

`--fake-prefill` 启用 fake 后端及模拟接受长度，默认 4，可用 `SGLANG_SIMULATE_ACC_LEN` 覆盖。
固定 `NCCL_IB_DISABLE=0`、`W8A8_SUPPORT_METHODS=3`，hipBLASLt / rocBLAS 沿用原 EP16 配置，始终清除 `SGLANG_SIMULATED_EXPERT_BALANCE`。

## 性能测试

使用 `bash perf/bench.sh DATASET_NAME` 选择数据集，通过环境变量设置总请求数、全局并发、输入输出长度及 `FAKE_PREFILL`。数据集配套参数分别放在对应 `case` 分支，其余共用同一条命令。用法与示例见 [perf/README.md](perf/README.md)。
