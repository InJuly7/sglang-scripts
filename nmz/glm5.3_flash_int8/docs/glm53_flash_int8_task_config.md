# GLM-5.3-Flash INT8 策略任务配置

DeepGEMM 采集通过运行时接口控制。MTP 和 fake prefill 配置需要修改对应启动脚本并重新启动服务；已有同名 `export`、`unset` 或配置项时直接替换原行，外部终端的环境变量可能被脚本覆盖。

### Task：dump DeepGEMM shape

服务运行期间，在每轮压测前调用一次 prefill 服务的运行时接口：

```shell
curl --noproxy '*' -fsS -X POST \
  http://10.41.103.19:30032/debug/deepgemm-shapes/start \
  -H 'Content-Type: application/json' \
  -d '{"output_dir":"/tmp/deepgemm_shapes","max_forwards":2,"prefill_tokens":32768,"ranks":[0],"include_mtp":false}'
```

串行发送两个各含 32768 个 token ID 的请求，避免 prefix cache 命中，每个请求只执行一次完整 prefill forward。step 按 forward 计数，达到两次后自动停止。省略 `ranks` 保存全部 rank；省略 `prefill_tokens` 不限制新增 token 数。

压测完成后查询；需要提前停止时调用 stop：

```shell
curl --noproxy '*' -fsS http://10.41.103.19:30032/debug/deepgemm-shapes/status
curl --noproxy '*' -fsS -X POST http://10.41.103.19:30032/debug/deepgemm-shapes/stop
```

每轮创建独立目录，例如 `/tmp/deepgemm_shapes/12_1530/rank_0.jsonl`；同一分钟重复采集追加目录序号。记录包含时间戳、会话 ID、step 和 rank。下一轮重新 start，step 从 1 开始；删除文件不重置计数。

首次应用新代码需要重启一次 prefill，此后采集无需重启。默认不采集，启动预热和健康检查不写 dump；原来的 `SGLANG_DEEPGEMM_I8_SHAPE_DUMP_DIR/STEPS` 已不再触发自动采集。当前支持 DP1、PP1、EP=TP（包含 CP），沿用 gfx938、非 ASM、DeepEP normal 的 INT8 dump 范围。

完整需求见 [运行时采集需求](deepgemm_runtime_capture_requirements.md)。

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

服务端在统一入口追加 `--fake-prefill`，自动使用以下配置，保留 decode 角色：

```shell
--disaggregation-mode decode
--disaggregation-transfer-backend fake
```

压测端同时配置：

```shell
--fake-prefill
```

不启动 prefill 服务或 router，压测直接连接 decode 的 rank 0 HTTP 地址。该策略跳过真实 prefill/KV 传输，用于 decode 性能测试；不能用于验证真实 PD 传输或生成质量。

统一入口为 `launch_d.sh`。传入 `--fake-prefill` 时使用 `fake` 并启用可覆盖的模拟接受长度；不传时使用 `mooncake` 并清除模拟接受变量。TP/DP/EP/NNODES 分别通过环境变量设置；压测端也需选择对应的 fake / 真实 PD 模式。
