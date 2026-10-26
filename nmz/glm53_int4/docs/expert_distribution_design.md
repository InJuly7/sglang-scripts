# GLM53 INT4 专家分布采集

**状态：设计已完成，尚未实现和验证。**

## 核心方案

新增独立采集器，统计一段时间内：

- **逻辑专家分布**：哪些模型专家被选得多。
- **物理专家 / 各卡负载**：工作实际分配到了哪里。

EP 规模从运行时读取，不写死 EP8 / EP16 / EP32。

## 在源码哪里加

以下路径均相对 `code/sglang-das/python/sglang/srt/`。

| 位置 | 做什么 |
| --- | --- |
| `layers/moe/token_dispatcher/deepep.py` 的 `dispatch_b()` | 读取 `masked_m`：每个本地专家实际收到的 token 数 |
| `model_executor/model_runner.py` 的主模型 forward 边界 | 累计计数，在 EPLB 更新映射前完成逻辑专家转换 |
| `disaggregation/decode.py` 的调度循环 | 管理采集开始、到期和导出，空闲时也能结束 |

**不放进 INT4 GEMM 算子，也不复用 EPLB 的统计缓冲。** EPLB 会周期性清空自己的缓冲。

## 怎么用

启动 decode 服务时传入以下拟议变量：

```bash
SGLANG_EXPERT_DIST_ENABLE=1          # 默认 0：关闭
SGLANG_EXPERT_DIST_DURATION_SEC=60   # 采集 60 秒
SGLANG_EXPERT_DIST_DELAY_SEC=10      # 可选：起量后等待 10 秒
```

**服务 ready → bench 首个请求 → 等待 10 秒 → 采集 60 秒 → 自动导出。**

所有 rank 由统一控制消息触发，不能各自从收到第一份 batch 开始计时。按完整 forward 计数，时间边界允许有一个 forward 的误差。

bench 固定输入长度、输出长度和全局并发；第一版设 `WARMUP_REQUESTS=0`，用上述延迟跳过起量阶段。压测必须覆盖等待时间＋采集时间，每组实验单独采集。

## 必须保证的 4 点

1. **不干扰 EPLB/LPLB**：独立计数、独立开关，不操作它们的 start/stop/dump。
2. **映射正确**：每步用当时的物理→逻辑映射累计，不能结束时只用最后一份映射。
3. **Graph replay 能统计**：采集操作在启动 capture 时就接入，capture/warmup 本身不计入结果。
4. **口径固定**：只统计主模型 decode/target verify 的有效路由；不计 draft、shared expert、padding。fake prefill 结果只代表该压测场景。

## 结果与后续

各 rank 独立落盘，离线汇总：**逻辑专家分布、物理槽位分布、各卡负载**。保存 EP/DP/TP、EPLB/LPLB、MTP 和压测配置，便于前后对比。

先验证计数正确，再验证 EP8/16/32，最后比较开启 EPLB/LPLB 前后的分布及采集开销。

模型配置已从 nmz16 复制到 [config.json](../config.json)，与远端校验一致：**75 个 MoE 层，每层 256 个路由专家，top-k=8**。

源码基线：`89174ef0f355651a1fcf26479ff29252cfb10c48`。
