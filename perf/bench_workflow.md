# 性能压测工作流

## JSONL 导出 Excel

统一使用 `perf/jsonl_to_excel.py`，只依赖 Python 标准库，读取指定目录下所有 `*.jsonl`，每条记录导出一行，按输入长度、输出长度、并发排序。

```bash
python3 perf/jsonl_to_excel.py /path/to/results --mode decode --dp-size 16 -o codex-output/decode_summary.xlsx
python3 perf/jsonl_to_excel.py /path/to/results --mode prefill -o codex-output/prefill_summary.xlsx
```

`decode` 和 `prefill` 分别导出对应的 18 列和 19 列。`e2e` 模式已预留，列定义待补充，当前调用会明确报错。省略 `-o` 时，输出到项目根目录的 `codex-output/<mode>_summary.xlsx`。

Decode 的 `Per-DP BS` 优先读取 JSONL 的 `per_dp_bs` 或旧文件名中的 `perdpN`；否则使用全局并发除以 DP 数量。DP 数量来自 `--dp-size`、JSONL 的 `dp_size` 或当前文件名中的 `dpN`，均缺失时该列留空。请求速率 `inf` 按文本写入，`Accept length` 等可选字段缺失时留空。

Prefill 的 token 列表示单请求配置长度。GSP 使用 JSONL 的 `gsp_*` 字段，缺失时从同名 `.log` 读取；random-ids 使用 `random_input_len` / `random_output_len`；random-ids-raw 的共享前缀从 JSONL 或同名日志读取。`缓存_tokens` 表示配置的共享前缀长度，新输入吞吐为 `(输入长度 - 共享前缀长度) × request_throughput`，总输入吞吐直接使用 `input_throughput`。

## 公共配置

<table>
  <tr>
    <th colspan="2" align="center">Task 性能压测公共配置</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>服务地址 (BASE_URL)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>模型或 Tokenizer 路径 (MODEL_PATH)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>服务模型名称 (SERVED_MODEL_NAME)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>总请求数列表 (REQUEST_COUNTS)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>全局并发列表 (CONCURRENCIES)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>输出长度 (OUTPUT_LEN)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>请求速率 (REQUEST_RATE)</td>
    <td>inf</td>
  </tr>
  <tr>
    <td>随机种子 (SEED)</td>
    <td>897</td>
  </tr>
  <tr>
    <td>预热请求数 (WARMUP_REQUESTS)</td>
    <td>1</td>
  </tr>
  <tr>
    <td>单个请求超时秒数 (SGLANG_BENCH_REQUEST_TIMEOUT)</td>
    <td>3600</td>
  </tr>
  <tr>
    <td>SGLang 源码路径 (SGLANG_SOURCE)</td>
    <td>sglang-script/code/sglang-das/</td>
  </tr>
  <tr>
    <td>输出目录 (OUT_DIR)</td>
    <td>sglang-script/codex-output/MMDD/perf/</td>
  </tr>
  <tr>
    <td>Fake Prefill (FAKE_PREFILL)</td>
    <td>0</td>
  </tr>
  <tr>
    <td>TPOT 超过 50 ms 时跳过剩余配对 (SKIP_DECODE_TPOT50)</td>
    <td>0，传入 --skip-decode-tpot50 或设为 1 时启用</td>
  </tr>
</table>

三个数据集均通过 `perf/bench.sh` 运行, 公共配置填写一次, 各任务的完整配置由公共配置表和对应数据集配置表组成. 表中大写配置项通过环境变量传入.

`REQUEST_COUNTS` 和 `CONCURRENCIES` 是空格分隔的等长列表，按下标配对执行。例如 `REQUEST_COUNTS="128 256"`、`CONCURRENCIES="32 64"` 只运行 `(128,32)`、`(256,64)` 两组。请求数等于并发时，将两个列表写成相同的值即可；不支持 auto 模式。`CONCURRENCIES` 是客户端全局并发上限，不是每 rank 并发。`REQUEST_RATE=inf` 表示不额外限制发送速率。

`BASE_URL` 统一填写 Router 地址. `FAKE_PREFILL=1` 时发送 Fake Prefill 标记 `bootstrap_host=2.2.2.2`, `bootstrap_room=0`; `FAKE_PREFILL=0` 时不发送这两个 Fake 字段, 正常 PD 所需的真实 Prefill 地址, Bootstrap 端口 `8199` 和每个请求的 room 由 Router 注入, 不需要用户手填真实地址.

Fake 测试经 Router 运行, 要求 Router 支持将 Fake 请求路由到 Decode, 透传 Fake 字段并跳过真实 Prefill. 当前仓库的 PD Router 实现会覆盖客户端 Bootstrap 字段并同时调度 P/D, 仅设置 `FAKE_PREFILL=1` 不能保证得到纯 Decode 压测, 需要使用支持该行为的 Router 配置或实现.

文件名前缀按压测模式自动确定: `FAKE_PREFILL=1` 使用 `decode`, 否则 `OUTPUT_LEN=1` 使用 `prefill`, `OUTPUT_LEN>1` 使用 `e2e`. 数据集只决定前缀后面的长度等信息, 不再写死任务类型.

脚本自动设置源码 `PYTHONPATH` 并关闭 HTTP 代理. 运行日志和逐请求结果默认保存在 `sglang-script/codex-output/MMDD/perf/`, 每组请求数和并发生成对应的 `.log` 和 `.jsonl` 文件, 文件名带时间戳.

## 多组输入与并发遍历

输入长度支持空格分隔的数组，单个值仍可使用。脚本先遍历输入组，每组输入依次运行按下标配对的 `(REQUEST_COUNTS, CONCURRENCIES)`，数组按给定顺序执行。

- `generated-shared-prefix`：`SYSTEM_PROMPT_TOKENS` 与 `QUESTION_TOKENS` 必须等长，按下标配对。
- `random-ids`：遍历 `INPUT_LEN`。
- `random-ids-raw`：`INPUT_LEN` 与 `SHARED_PREFIX_LEN` 必须等长，按下标配对。

例如，下面的 GSP 测试运行 `(79872, 7168)` 和 `(159744, 14336)` 两组输入，每组分别运行请求数/并发 `(8,8)`、`(16,16)`、`(32,32)`：

```bash
SYSTEM_PROMPT_TOKENS="79872 159744" QUESTION_TOKENS="7168 14336" \
REQUEST_COUNTS="8 16 32" CONCURRENCIES="8 16 32" bash perf/bench.sh generated-shared-prefix

INPUT_LEN="17408 87040" REQUEST_COUNTS="8 16 32" CONCURRENCIES="8 16 32" OUTPUT_LEN=900 \
FAKE_PREFILL=1 bash perf/bench.sh random-ids

INPUT_LEN="17408 34816" SHARED_PREFIX_LEN="5222 10444" \
REQUEST_COUNTS="8 16 32" CONCURRENCIES="8 16 32" bash perf/bench.sh random-ids-raw
```

默认不因 TPOT 超过 50 ms 跳过任何配对。使用 `bash perf/bench.sh random-ids --skip-decode-tpot50` 或 `SKIP_DECODE_TPOT50=1 bash perf/bench.sh random-ids` 启用跳过规则（选项也可放在数据集名称前）。

启用后，`random-ids` 每轮结束读取该轮 JSONL 中的 `mean_tpot_ms`（平均 TPOT）。当其严格大于 50 ms 时，保留该轮结果并结束当前输入剩余的请求数/并发配对，下一组输入重新从配对列表起点开始。等于 50 ms 时继续。该规则仅作用于 `random-ids`，不要求 `FAKE_PREFILL=1`；其他数据集不受影响。启用时结果缺失或 TPOT 无效会报错停止；压测失败始终报错停止。

## generated-shared-prefix

<table>
  <tr>
    <th colspan="2" align="center">Task generated-shared-prefix 全部专用配置</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>数据集 (DATASET_NAME)</td>
    <td>generated-shared-prefix</td>
  </tr>
  <tr>
    <td>共享前缀 token 数 (SYSTEM_PROMPT_TOKENS)</td>
    <td>79872</td>
  </tr>
  <tr>
    <td>问题 token 数 (QUESTION_TOKENS)</td>
    <td>7168</td>
  </tr>
  <tr>
    <td>生成 token 上限 (MAX_NEW_TOKENS)</td>
    <td>默认与 OUTPUT_LEN 相同</td>
  </tr>
  <tr>
    <td>采样温度 (TEMPERATURE)</td>
    <td>0</td>
  </tr>
  <tr>
    <td>忽略 EOS (IGNORE_EOS)</td>
    <td>true</td>
  </tr>
  <tr>
    <td>共享前缀组数 (--gsp-num-groups)</td>
    <td>1, 脚本固定配置</td>
  </tr>
  <tr>
    <td>每组请求数 (--gsp-prompts-per-group)</td>
    <td>当前 REQUEST_COUNTS 对应的总请求数</td>
  </tr>
</table>

此任务生成带共享前缀的测试请求, 默认输入长度为 `79872 + 7168 = 87040` token, 输出长度为 `1` token. `SYSTEM_PROMPT_TOKENS` 控制共享前缀长度, `QUESTION_TOKENS` 控制每个请求的问题长度. 该任务使用上方全部公共配置, 默认不启用 Fake Prefill.

<table>
  <tr>
    <th colspan="2" align="center">Task generated-shared-prefix 用户输入示例</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>数据集</td>
    <td>generated-shared-prefix</td>
  </tr>
  <tr>
    <td>服务地址 (BASE_URL)</td>
    <td>http://10.41.101.164:30033</td>
  </tr>
  <tr>
    <td>模型路径 (MODEL_PATH)</td>
    <td>/model/GLM-5.3-Channel-INT4-w4a16</td>
  </tr>
  <tr>
    <td>服务模型名称 (SERVED_MODEL_NAME)</td>
    <td>GLM-5.3-W4A16</td>
  </tr>
  <tr>
    <td>总请求数 (REQUEST_COUNTS)</td>
    <td>128</td>
  </tr>
  <tr>
    <td>全局并发 (CONCURRENCIES)</td>
    <td>32</td>
  </tr>
  <tr>
    <td>共享前缀 token 数 (SYSTEM_PROMPT_TOKENS)</td>
    <td>79872</td>
  </tr>
  <tr>
    <td>问题 token 数 (QUESTION_TOKENS)</td>
    <td>7168</td>
  </tr>
  <tr>
    <td>输出长度 (OUTPUT_LEN)</td>
    <td>1</td>
  </tr>
</table>

其余值使用默认配置. 确认服务已启动, 在压测容器中执行下面指令:

```bash
source /opt/dtk/env.sh
cd /home/song/sglang-scripts && \
BASE_URL="http://10.41.101.164:30033" \
MODEL_PATH="/model/GLM-5.3-Channel-INT4-w4a16" \
SERVED_MODEL_NAME="GLM-5.3-W4A16" \
REQUEST_COUNTS="128" \
CONCURRENCIES="32" \
SYSTEM_PROMPT_TOKENS="79872" \
QUESTION_TOKENS="7168" \
OUTPUT_LEN="1" \
bash perf/bench.sh generated-shared-prefix
```

结果文件名前缀为 `prefill_79872_7168_1_requests128_global32_`, 后面附加时间戳. 共享前缀可能命中缓存, 实际缓存命中情况需结合服务日志确认.

## random-ids

<table>
  <tr>
    <th colspan="2" align="center">Task random-ids 全部专用配置</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>数据集 (DATASET_NAME)</td>
    <td>random-ids</td>
  </tr>
  <tr>
    <td>输入 token 数 (INPUT_LEN)</td>
    <td>87040</td>
  </tr>
  <tr>
    <td>随机长度比例 (RANDOM_RANGE_RATIO)</td>
    <td>1.0</td>
  </tr>
  <tr>
    <td>生成 token 上限 (MAX_NEW_TOKENS)</td>
    <td>默认与 OUTPUT_LEN 相同</td>
  </tr>
  <tr>
    <td>采样温度 (TEMPERATURE)</td>
    <td>0</td>
  </tr>
  <tr>
    <td>忽略 EOS (IGNORE_EOS)</td>
    <td>true</td>
  </tr>
  <tr>
    <td>DP 数量标识 (DP_SIZE)</td>
    <td>16, 仅用于日志命名</td>
  </tr>
  <tr>
    <td>发送 token IDs (--tokenize-prompt)</td>
    <td>启用, 脚本固定配置</td>
  </tr>
</table>

此任务生成随机 token IDs, 通过输入和输出长度控制请求规模. `RANDOM_RANGE_RATIO=1.0` 时使用固定的输入和输出长度. `DP_SIZE` 只写入日志文件名, 不会将 `CONCURRENCIES` 乘以或除以 DP 数量.

`FAKE_PREFILL=1` 时由此分支添加 `--fake-prefill`, 压测客户端自动注入 Fake Bootstrap 字段. `BASE_URL` 仍填写支持 Fake 路由的 Router 地址. 正常端到端测试使用 `FAKE_PREFILL=0`.

下面以 Fake Prefill 的 Decode 压测为例, 输入长度为 `112640` token, 输出长度为 `1024` token, 总请求数为 `128`, 全局并发为 `64`.

<table>
  <tr>
    <th colspan="2" align="center">Task random-ids 用户输入示例</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>数据集</td>
    <td>random-ids</td>
  </tr>
  <tr>
    <td>服务地址 (BASE_URL)</td>
    <td>http://10.41.101.164:30033</td>
  </tr>
  <tr>
    <td>模型路径 (MODEL_PATH)</td>
    <td>/model/GLM-5.3-Channel-INT4-w4a16</td>
  </tr>
  <tr>
    <td>服务模型名称 (SERVED_MODEL_NAME)</td>
    <td>GLM-5.3-W4A16</td>
  </tr>
  <tr>
    <td>总请求数 (REQUEST_COUNTS)</td>
    <td>128</td>
  </tr>
  <tr>
    <td>全局并发 (CONCURRENCIES)</td>
    <td>64</td>
  </tr>
  <tr>
    <td>输入 token 数 (INPUT_LEN)</td>
    <td>112640</td>
  </tr>
  <tr>
    <td>输出长度 (OUTPUT_LEN)</td>
    <td>1024</td>
  </tr>
  <tr>
    <td>DP 数量标识 (DP_SIZE)</td>
    <td>16</td>
  </tr>
  <tr>
    <td>Fake Prefill (FAKE_PREFILL)</td>
    <td>1</td>
  </tr>
</table>

其余值使用默认配置. 确认 Decode 服务和 Router 已支持 Fake Prefill 路由, 在压测容器中执行下面指令:

```bash
source /opt/dtk/env.sh
cd /home/song/sglang-scripts && \
BASE_URL="http://10.41.101.164:30033" \
MODEL_PATH="/model/GLM-5.3-Channel-INT4-w4a16" \
SERVED_MODEL_NAME="GLM-5.3-W4A16" \
REQUEST_COUNTS="128" \
CONCURRENCIES="64" \
INPUT_LEN="112640" \
OUTPUT_LEN="1024" \
DP_SIZE="16" \
FAKE_PREFILL="1" \
bash perf/bench.sh random-ids
```

结果文件名前缀为 `decode_112640_1024_dp16_requests128_global64_`, 后面附加时间戳. 如需正常端到端测试, 将 `FAKE_PREFILL` 改为 `0`, Router 地址保持不变, 输出长度为 `1024` 时文件名前缀自动改为 `e2e`.

## random-ids-raw

<table>
  <tr>
    <th colspan="2" align="center">Task random-ids-raw 全部专用配置</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>数据集 (DATASET_NAME)</td>
    <td>random-ids-raw</td>
  </tr>
  <tr>
    <td>输入 token 数 (INPUT_LEN)</td>
    <td>17408</td>
  </tr>
  <tr>
    <td>随机长度比例 (RANDOM_RANGE_RATIO)</td>
    <td>1.0</td>
  </tr>
  <tr>
    <td>共享前缀 token 数 (SHARED_PREFIX_LEN)</td>
    <td>5222</td>
  </tr>
  <tr>
    <td>Tokenizer 路径 (TOKENIZER)</td>
    <td>默认与 MODEL_PATH 相同</td>
  </tr>
  <tr>
    <td>数据文件 (DATASET)</td>
    <td>sglang-script/perf/dataset/ShareGPT_V3_unfiltered_cleaned_split.json</td>
  </tr>
  <tr>
    <td>Bootstrap 地址 (BOOTSTRAP_HOST)</td>
    <td>仅 FAKE_PREFILL=1 时使用, 默认为 2.2.2.2</td>
  </tr>
  <tr>
    <td>Bootstrap room (BOOTSTRAP_ROOM)</td>
    <td>仅 FAKE_PREFILL=1 时使用, 默认为 0</td>
  </tr>
</table>

此任务按 `perf/bench.sh` 的 `random-ids-raw` 分支传入数据文件, 输入输出长度, 共享前缀长度和 Bootstrap 请求体. `TOKENIZER` 未指定时使用 `MODEL_PATH`. 仅 `FAKE_PREFILL=1` 时添加 Bootstrap 请求体, 默认使用 `2.2.2.2` 和 room `0`. 非 Fake 时不添加此请求体.

当前项目默认的 `code/sglang-das` 源码未提供 `random-ids-raw` 数据集选项和 `--random-ids-raw-shared-prefix-len` 参数. 运行此任务前, 需通过 `SGLANG_SOURCE` 指向支持这些参数的定制源码. 下方 `/home/song/sglang-das-custom` 仅为示例路径, 需替换为实际可用源码路径.

`DATASET` 需要用户准备可读取的数据文件, 当前脚本没有自动下载逻辑. 正常 PD 端到端测试将 `BASE_URL` 指向 Router, 客户端不传 Fake Bootstrap 字段, Router 会注入真实 Prefill 地址, 配置的 Bootstrap 端口 `8199` 和每个请求的 room, 无需手动填写. 此分支不传入 `TEMPERATURE`, `MAX_NEW_TOKENS` 或 `IGNORE_EOS`, 不要将另外两个任务的专用配置套用到此任务.

<table>
  <tr>
    <th colspan="2" align="center">Task random-ids-raw 用户输入示例</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>数据集</td>
    <td>random-ids-raw</td>
  </tr>
  <tr>
    <td>SGLang 定制源码路径 (SGLANG_SOURCE)</td>
    <td>/home/song/sglang-das-custom</td>
  </tr>
  <tr>
    <td>服务地址 (BASE_URL)</td>
    <td>http://10.41.101.164:30033</td>
  </tr>
  <tr>
    <td>模型路径 (MODEL_PATH)</td>
    <td>/model/GLM-5.3-Channel-INT4-w4a16</td>
  </tr>
  <tr>
    <td>服务模型名称 (SERVED_MODEL_NAME)</td>
    <td>GLM-5.3-W4A16</td>
  </tr>
  <tr>
    <td>总请求数 (REQUEST_COUNTS)</td>
    <td>128</td>
  </tr>
  <tr>
    <td>全局并发 (CONCURRENCIES)</td>
    <td>32</td>
  </tr>
  <tr>
    <td>输入 token 数 (INPUT_LEN)</td>
    <td>17408</td>
  </tr>
  <tr>
    <td>共享前缀 token 数 (SHARED_PREFIX_LEN)</td>
    <td>5222</td>
  </tr>
  <tr>
    <td>输出长度 (OUTPUT_LEN)</td>
    <td>1024</td>
  </tr>
  <tr>
    <td>数据文件 (DATASET)</td>
    <td>/home/song/sglang-scripts/perf/dataset/ShareGPT_V3_unfiltered_cleaned_split.json</td>
  </tr>
</table>

其余值使用默认配置. 确认定制源码, 数据文件和对应服务可用后, 在压测容器中执行下面指令:

```bash
source /opt/dtk/env.sh
cd /home/song/sglang-scripts && \
SGLANG_SOURCE="/home/song/sglang-das-custom" \
BASE_URL="http://10.41.101.164:30033" \
MODEL_PATH="/model/GLM-5.3-Channel-INT4-w4a16" \
SERVED_MODEL_NAME="GLM-5.3-W4A16" \
REQUEST_COUNTS="128" \
CONCURRENCIES="32" \
INPUT_LEN="17408" \
SHARED_PREFIX_LEN="5222" \
OUTPUT_LEN="1024" \
DATASET="/home/song/sglang-scripts/perf/dataset/ShareGPT_V3_unfiltered_cleaned_split.json" \
bash perf/bench.sh random-ids-raw
```
