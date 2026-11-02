# 自动 Capture Prof

<table>
  <tr>
    <th colspan="2" align="center">Task 自动采集 Prof</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>采集模式 (--mode)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>采集对象 (--stage)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>服务 IP (--server-host)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>服务端口 (--server-port)</td>
    <td>30032</td>
  </tr>
  <tr>
    <td>起始 step (--start-step)</td>
    <td>step 模式待填写</td>
  </tr>
  <tr>
    <td>Decode 日志 (--decode-log)</td>
    <td>Decode 动态采集时待填写</td>
  </tr>
  <tr>
    <td>Prefill 日志 (--prefill-log)</td>
    <td>Prefill 动态采集时待填写</td>
  </tr>
  <tr>
    <td>Decode 每 rank BS (--bs-pre-rank / --bs-per-rank)</td>
    <td>Decode 动态采集时待填写</td>
  </tr>
  <tr>
    <td>Prefill batch 序列数 (--new-seq)</td>
    <td>Prefill 动态采集时待填写</td>
  </tr>
  <tr>
    <td>Prefill batch token 数 (--chunked-prefill-size)</td>
    <td>Prefill 动态采集时待填写</td>
  </tr>
  <tr>
    <td>连续稳定样本数 (--stable-samples)</td>
    <td>5</td>
  </tr>
  <tr>
    <td>吞吐波动阈值 (--throughput-tolerance)</td>
    <td>0.05</td>
  </tr>
  <tr>
    <td>样本最大间隔秒数 (--max-sample-gap)</td>
    <td>10</td>
  </tr>
  <tr>
    <td>日志轮询间隔秒数 (--poll-interval)</td>
    <td>0.2</td>
  </tr>
  <tr>
    <td>等待稳定超时秒数 (--wait-timeout)</td>
    <td>600, 设置为 0 则一直等待</td>
  </tr>
  <tr>
    <td>采集步数 (--num-steps)</td>
    <td>Prefill 为 5, Decode 为 10</td>
  </tr>
  <tr>
    <td>采集活动 (--activities)</td>
    <td>CPU GPU</td>
  </tr>
  <tr>
    <td>Prof 输出目录 (--output-dir)</td>
    <td>sglang-script/codex-output/MMDD/prof/</td>
  </tr>
  <tr>
    <td>采集名称 (--profile-id)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>API key (--api-key)</td>
    <td>服务启用认证时填写</td>
  </tr>
  <tr>
    <td>采集请求超时秒数 (--request-timeout)</td>
    <td>1800</td>
  </tr>
  <tr>
    <td>日志目录 (--log-dir)</td>
    <td>sglang-script/codex-output/MMDD/prof/</td>
  </tr>
</table>


## Decode 动态采集示例
<table>
  <tr>
    <th colspan="2" align="center">Task Decode 动态采集示例</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>采集模式 (--mode)</td>
    <td>stable</td>
  </tr>
  <tr>
    <td>采集对象 (--stage)</td>
    <td>decode</td>
  </tr>
  <tr>
    <td>服务 IP (--server-host)</td>
    <td>10.41.103.19</td>
  </tr>
  <tr>
    <td>Decode 日志 (--decode-log)</td>
    <td>/home/song/sglang-scripts/codex-output/1029/decode/decode.log</td>
  </tr>
  <tr>
    <td>每 rank BS (--bs-pre-rank)</td>
    <td>4</td>
  </tr>
  <tr>
    <td>采集名称 (--profile-id)</td>
    <td><code>decode_bs5_$(date +%Y%m%d_%H%M%S)}</code></td>
  </tr>
</table>


```bash
source /opt/dtk/env.sh
cd /home/song/sglang-scripts && \
python3 prof/auto_capture_prof.py \
  --mode stable \
  --stage decode \
  --server-host 10.41.103.19 \
  --decode-log /home/song/sglang-scripts/codex-output/1029/decode/decode.log \
  --bs-pre-rank 4 \
  --profile-id "decode_bs5_$(date +%Y%m%d_%H%M%S)}"
```

固定监测 rank 0 的新日志, 不读取已有历史内容. 连续 5 条目标日志的 `#running-req` 均为 `4`, 且 `gen throughput` 的 `(最大值 - 最小值) / 均值` 不超过 `5%` 时触发一次采集, Decode默认采集 10 个 forward step.

## Prefill 动态采集示例

<table>
  <tr>
    <th colspan="2" align="center">Task Prefill 动态采集示例</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>采集模式 (--mode)</td>
    <td>stable</td>
  </tr>
  <tr>
    <td>采集对象 (--stage)</td>
    <td>prefill</td>
  </tr>
  <tr>
    <td>服务 IP (--server-host)</td>
    <td>10.41.101.164</td>
  </tr>
  <tr>
    <td>Prefill 日志 (--prefill-log)</td>
    <td>/home/song/sglang-scripts/codex-output/1029/prefill/prefill.log</td>
  </tr>
  <tr>
    <td>Prefill batch 序列数 (--new-seq)</td>
    <td>7</td>
  </tr>
  <tr>
    <td>Chunked prefill size (--chunked-prefill-size)</td>
    <td>32768</td>
  </tr>
  <tr>
    <td>采集名称 (--profile-id)</td>
    <td><code>prefill_bs7_$(date +%Y%m%d_%H%M%S)}</code></td>
  </tr>
</table>


```bash
source /opt/dtk/env.sh
cd /home/song/sglang-scripts && \
python3 prof/auto_capture_prof.py \
  --mode stable \
  --stage prefill \
  --server-host 10.41.101.164 \
  --prefill-log /home/song/sglang-scripts/codex-output/1029/prefill/prefill.log \
  --new-seq 7 \
  --chunked-prefill-size 32768 \
  --profile-id "prefill_bs7_$(date +%Y%m%d_%H%M%S)}""
```

固定监测 rank 0 的新日志. 连续 5 条目标日志的 `#new-seq` 均为 `7`, `#new-token` 均为 `32768`, 且 `input throughput` 的波动不超过 `5%` 时触发一次采集, 默认采集 5 个 forward step.

`--new-seq` 匹配日志中的 `#new-seq`, . `--chunked-prefill-size` 匹配日志中的 `#new-token`.

## 固定 step 采集示例

<table>
  <tr>
    <th colspan="2" align="center">Task 固定 step 采集示例</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>采集模式 (--mode)</td>
    <td>step</td>
  </tr>
  <tr>
    <td>采集对象 (--stage)</td>
    <td>prefill/decode</td>
  </tr>
  <tr>
    <td>服务 IP (--server-host)</td>
    <td>10.41.101.164</td>
  </tr>
  <tr>
    <td>起始 step (--start-step)</td>
    <td>1000</td>
  </tr>
  <tr>
    <td>采集名称 (--profile-id)</td>
    <td>prefill_step1000/decode_step1000</td>
  </tr>
</table>

在服务到达目标 step 前执行下面指令:

```bash
source /opt/dtk/env.sh
cd /home/song/sglang-scripts && \
python3 prof/auto_capture_prof.py \
  --mode step \
  --stage prefill \
  --server-host 10.41.101.164 \
  --start-step 1000 \
  --profile-id prefill_step1000
```

`start-step` 是服务端 forward 步数, 不是请求数或等待步数. 如果目标 step 已经过, 服务端从下一步开始采集. 

`--stage decode` 并填写 Decode IP, 即可按固定 step 采集 Decode.

# Merge Prof

<table>
  <tr>
    <th colspan="2" align="center">Task 合并 Prof</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>Prof 输入目录 (directory)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>合并输出文件 (-o / --output)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>按首个 GPU kernel 对齐 (--align-first-kernel)</td>
    <td>true</td>
  </tr>
  <tr>
    <td>轨道排序 (--sort-tracks)</td>
    <td>type</td>
  </tr>
</table>

在Prof采集结束, 需要 Merge prof 时执行下面指令:
<table>
  <tr>
    <th colspan="2" align="center">Task 合并 Prof 示例</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>Prof 输入目录 (directory)</td>
    <td>/home/song/sglang-scripts/codex-output/1029/prof/decode_bs4</td>
  </tr>
  <tr>
    <td>合并输出文件 (--output)</td>
    <td>decode_bs4_merge_0-15.trace.json.gz</td>
  </tr>
</table>


在原始 Prof 文件所在机器上执行下面指令:

```bash
cd /home/song/sglang-scripts && \
python3 prof/merge_prof.py \
  codex-output/1029/prof/decode_bs4 \
  --output codex-output/1029/prof/decode_bs4_merge_0-15.trace.json.gz
```

脚本递归读取输入目录中的 `.json`, `.json.gz`, `.jsonl` 和 `.jsonl.gz` 文件, 输出合并后的 Chrome/Perfetto trace. 相同 rank 重复时需将不同采集的文件分到各自目录, 输出文件已存在时需更换输出文件名.

默认将各 rank 的首个 GPU kernel 起点对齐. 以最小 rank 的首个 GPU kernel 起点为基准, 对其他 rank 的全部事件分别进行整体平移. 如需关闭对齐, 添加 `--no-align-first-kernel`.

# Compare Prof

<table>
  <tr>
    <th colspan="2" align="center">Task 比对 Prof 并导出 Excel</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>左侧 Prof 文件 (left)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>右侧 Prof 文件 (right)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>Excel 输出文件 (-o / --output)</td>
    <td>sglang-script/codex-output/prof-comparison.xlsx</td>
  </tr>
  <tr>
    <td>比对模式 (--mode)</td>
    <td>auto</td>
  </tr>
  <tr>
    <td>目标 batch size (--bs)</td>
    <td>5</td>
  </tr>
  <tr>
    <td>Prefill 目标 token 数 (--tokens)</td>
    <td>32768</td>
  </tr>
  <tr>
    <td>Prefill token 数容差 (--token-tolerance)</td>
    <td>0.03</td>
  </tr>
  <tr>
    <td>Kernel 耗时覆盖比例 (--coverage)</td>
    <td>0.9</td>
  </tr>
  <tr>
    <td>匹配 step 序号 (--step-index)</td>
    <td>1</td>
  </tr>
  <tr>
    <td>左侧 GPU pid (--left-device)</td>
    <td>自动选择匹配项</td>
  </tr>
  <tr>
    <td>右侧 GPU pid (--right-device)</td>
    <td>自动选择匹配项</td>
  </tr>
  <tr>
    <td>左侧显示名称 (--left-name)</td>
    <td>使用输入文件名</td>
  </tr>
  <tr>
    <td>右侧显示名称 (--right-name)</td>
    <td>使用输入文件名</td>
  </tr>
  <tr>
    <td>标红依据 (--highlight)</td>
    <td>avg</td>
  </tr>
</table>

左侧和右侧 Prof 文件需用户提供, 支持 `.json` 和 `.json.gz`. 比对脚本为 `prof/compare_prof_to_excel.py`, 运行环境需已安装 `openpyxl`.

比对模式可填写 `auto`, `decode` 或 `prefill`. 默认 `auto` 导出能匹配到的同类型 step, Decode 只与 Decode 比对, Prefill 只与 Prefill 比对. `--bs` 匹配 trace 的 GPU step 标注, Prefill 还会匹配 `--tokens` 和对应容差. `--step-index` 从 `1` 开始.

<table>
  <tr>
    <th colspan="2" align="center">Task 比对 Decode Prof 示例</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>左侧 Prof 文件 (left)</td>
    <td>left_decode_trace.json.gz</td>
  </tr>
  <tr>
    <td>右侧 Prof 文件 (right)</td>
    <td>right_decode_trace.json.gz</td>
  </tr>
  <tr>
    <td>比对模式 (--mode)</td>
    <td>decode</td>
  </tr>
  <tr>
    <td>目标 batch size (--bs)</td>
    <td>4</td>
  </tr>
  <tr>
    <td>Excel 输出文件 (--output)</td>
    <td>decode_bs4_comparison.xlsx</td>
  </tr>
</table>

其余值使用默认配置.

在两份 Prof 文件所在机器上执行下面指令:

```bash
cd /home/song/sglang-scripts && \
python3 prof/compare_prof_to_excel.py \
  codex-output/1029/prof/left_decode_trace.json.gz \
  codex-output/1029/prof/right_decode_trace.json.gz \
  --mode decode \
  --bs 4 \
  --output codex-output/1029/prof/decode_bs4_comparison.xlsx
```

<table>
  <tr>
    <th colspan="2" align="center">Task 比对 Prefill Prof 示例</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>左侧 Prof 文件 (left)</td>
    <td>left_prefill_trace.json.gz</td>
  </tr>
  <tr>
    <td>右侧 Prof 文件 (right)</td>
    <td>right_prefill_trace.json.gz</td>
  </tr>
  <tr>
    <td>比对模式 (--mode)</td>
    <td>prefill</td>
  </tr>
  <tr>
    <td>目标 batch size (--bs)</td>
    <td>7</td>
  </tr>
  <tr>
    <td>目标 token 数 (--tokens)</td>
    <td>32768</td>
  </tr>
  <tr>
    <td>Excel 输出文件 (--output)</td>
    <td>prefill_bs7_comparison.xlsx</td>
  </tr>
</table>

其余值使用默认配置.

在两份 Prof 文件所在机器上执行下面指令:

```bash
cd /home/song/sglang-scripts && \
python3 prof/compare_prof_to_excel.py \
  codex-output/1029/prof/left_prefill_trace.json.gz \
  codex-output/1029/prof/right_prefill_trace.json.gz \
  --mode prefill \
  --bs 7 \
  --tokens 32768 \
  --output codex-output/1029/prof/prefill_bs7_comparison.xlsx
```
