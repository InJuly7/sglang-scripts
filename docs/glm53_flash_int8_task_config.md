# GLM-5.3-Flash INT8 策略任务配置

以下片段用于修改对应启动脚本，修改后重新启动服务。脚本中已有同名 `export`、`unset` 或配置项时，直接替换原行；仅在外部终端设置环境变量会被脚本覆盖。

### Task：dump DeepGEMM shape

在 prefill 启动脚本中设置：

```shell
export SGLANG_DEEPGEMM_I8_SHAPE_DUMP_DIR=/tmp/deepgemm_shapes
export SGLANG_DEEPGEMM_I8_SHAPE_DUMP_STEPS=2
```

目录未设置时不采集；采集次数默认 2，按进程、层、GEMM 阶段分别计数。当前接口只记录 extend/prefill 路径，并跳过 graph capture；decode 的 DeepEP low-latency 路径不在这次采集范围内。

每个 rank 的进程单独写一个文件，记录中的 `ep_rank` 标识 rank：

```text
/tmp/deepgemm_shapes/deepgemm_i8_shapes.<PID>.jsonl
```

只需要一个 rank 时，取对应文件即可。每次实验使用新的 dump 目录，避免混入历史数据。

要采集两次独立的 32768-token prefill，保留以下预算：

```shell
--chunked-prefill-size 32768
--max-prefill-tokens 32768
```

串行发送两个各含 32768 个 token ID 的请求，第二个等待第一个完成后再发；避免 prefix cache 命中。核对每个请求只有一次 prefill，日志显示 `#new-token: 32768`、`#cached-token: 0`。

`STEPS=2` 不会自动跳过预热。若希望前两次采样就是目标请求，将原来的 `--warmups prefill_input_shapes` 替换为 `--skip-server-warmup`，并关闭生成式健康检查：

```shell
export SGLANG_ENABLE_HEALTH_ENDPOINT_GENERATION=0
```

也可以保留预热、提高采集上限，再按两个目标请求执行前后的文件位置截取新增记录。单 rank 两次目标模型 forward 预计 168 条；包含 MTP 的 `layer_id=0` 时预计 172 条。

### Task：设置 MTP 模拟接受长度

在 decode 启动脚本中设置这两个环境变量：

```shell
export SGLANG_SIMULATE_ACC_LEN=4
export SGLANG_SIMULATE_ACC_METHOD=match-expected
```

`SGLANG_SIMULATE_ACC_LEN` 默认 `-1`，关闭模拟；这里设置的是模拟接受长度，不是百分比接受率。`match-expected` 是默认方法：整数 4 采样为 4；小数值在相邻整数之间采样，使期望长度匹配配置值，长度受当前 speculative 上限约束。

用于固定 MTP 接受行为的性能测试，不能用结果衡量模型真实接受率或生成质量。当前 EP16 脚本已经设置上述值；EP8 脚本会清除这两个变量，使用前需要替换对应的 `unset`。

恢复真实接受行为：

```shell
unset SGLANG_SIMULATE_ACC_LEN SGLANG_SIMULATE_ACC_METHOD
```

### Task：fake prefill，单测 decode 性能

在 decode 启动脚本中，将传输后端从 `mooncake` 替换为 `fake`，保留 decode 角色：

```shell
--disaggregation-mode decode
--disaggregation-transfer-backend fake
```

压测端同时配置：

```shell
--fake-prefill
```

不启动 prefill 服务或 router，压测直接连接 decode 的 rank 0 HTTP 地址。该策略跳过真实 prefill/KV 传输，用于 decode 性能测试；不能用于验证真实 PD 传输或生成质量。

当前 `launch_d_ep16.sh` 已使用 `fake`，`perf_test/bench_decode.sh` 已带 `--fake-prefill`。回到真实 PD 测试时，服务端恢复 `mooncake`，压测端移除 `--fake-prefill`。
