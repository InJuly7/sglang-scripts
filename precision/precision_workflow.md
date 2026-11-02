# 测试模型精度工作流

<table>
  <tr>
    <th colspan="2" align="center">Task 模型精度测试</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>服务模式 (--mode)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>Router IP (--router-host)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>Router 端口 (--router-port)</td>
    <td>30033</td>
  </tr>
  <tr>
    <td>IFB IP (--ifb-host)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>IFB 端口 (--ifb-port)</td>
    <td>30030</td>
  </tr>
  <tr>
    <td>模型名称 (--model)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>数据集 (--dataset)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>API key (--api-key)</td>
    <td>EMPTY</td>
  </tr>
  <tr>
    <td>数据集根目录 (--dataset-root)</td>
    <td>sglang-script/dataset/</td>
  </tr>
  <tr>
    <td>数据集目录 (--dataset-dir)</td>
    <td>自动选择对应的数据集子目录</td>
  </tr>
  <tr>
    <td>Thinking (--think)</td>
    <td>true</td>
  </tr>
  <tr>
    <td>思考内容过滤 (--filter-thinking)</td>
    <td>true</td>
  </tr>
  <tr>
    <td>思考预算 (--thinking-budget)</td>
    <td>8192</td>
  </tr>
  <tr>
    <td>总输出上限 (--max-tokens)</td>
    <td>16384</td>
  </tr>
  <tr>
    <td>Temperature (--temperature)</td>
    <td>1.0</td>
  </tr>
  <tr>
    <td>Top-p (--top-p)</td>
    <td>0.95</td>
  </tr>
  <tr>
    <td>Seed (--seed)</td>
    <td>42</td>
  </tr>
  <tr>
    <td>评测并发数 (--eval-batch-size)</td>
    <td>8</td>
  </tr>
  <tr>
    <td>请求超时秒数 (--timeout)</td>
    <td>1800</td>
  </tr>
  <tr>
    <td>结果缓存 (--use-cache)</td>
    <td>如需继续中断的测试, 填写该次测试的 EvalScope 输出目录</td>
  </tr>
  <tr>
    <td>评测输出目录 (--work-dir)</td>
    <td>sglang-script/codex-output/MMDD/precision/</td>
  </tr>
  <tr>
    <td>日志目录 (--log-dir)</td>
    <td>sglang-script/codex-output/MMDD/precision/</td>
  </tr>
</table>

服务模式填写 `pd` 或 `ifb`
数据集填写 `math500`, `gsm8k`, `humaneval` 或 `gpqa-diamond`. 
PD 模式填写 Router IP, IFB 模式填写 IFB IP. 
模型名称填写服务对外提供的名称, 其余配置使用表中默认值.

## PD 分离模式示例

<table>
  <tr>
    <th colspan="2" align="center">Task PD 分离模式精度测试示例</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>服务模式 (--mode)</td>
    <td>pd</td>
  </tr>
  <tr>
    <td>Router IP (--router-host)</td>
    <td>10.41.101.164</td>
  </tr>
  <tr>
    <td>模型名称 (--model)</td>
    <td>GLM-5.3-W4A8</td>
  </tr>
  <tr>
    <td>数据集 (--dataset)</td>
    <td>math500</td>
  </tr>
</table>

其余值使用默认配置.

确认 Prefill, Decode 和 Router 服务已启动, 在已安装 EvalScope 的测试环境中执行下面指令:

```bash
source /opt/dtk/env.sh
cd /home/song/sglang-scripts && \
python3 precision/precision_test.py \
  --mode pd \
  --router-host 10.41.101.164 \
  --router-port 30033 \
  --model GLM-5.3-W4A8 \
  --dataset math500 \
  --eval-batch-size 8
```

## IFB 模式示例

<table>
  <tr>
    <th colspan="2" align="center">Task IFB 模式精度测试示例</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>服务模式 (--mode)</td>
    <td>ifb</td>
  </tr>
  <tr>
    <td>IFB IP (--ifb-host)</td>
    <td>10.16.1.16</td>
  </tr>
  <tr>
    <td>模型名称 (--model)</td>
    <td>GLM-5.3-W4A8</td>
  </tr>
  <tr>
    <td>数据集 (--dataset)</td>
    <td>humaneval</td>
  </tr>
</table>

其余值使用默认配置.

确认 IFB 服务已启动, 在已安装 EvalScope 的测试环境中执行下面指令:

```bash
source /opt/dtk/env.sh
cd /home/song/sglang-scripts && \
python3 precision/precision_test.py \
  --mode ifb \
  --ifb-host 10.16.1.16 \
  --ifb-port 30030 \
  --model GLM-5.3-W4A8 \
  --dataset humaneval \
  --eval-batch-size 8
```

脚本先发送 3 个短问题供用户检查模型输出, 检查完成后输入 `yes` 开始数据集测试, 输入 `no` 跳过.

数据集支持 `math500`, `gsm8k`, `humaneval` 和 `gpqa-diamond`. 默认使用项目 `dataset/` 下对应的 `MATH-500/`, `gsm8k/`, `humaneval/` 和 `gpqa_diamond/` 子目录, 无需用户填写路径. 

有本地数据时直接加载, 有 EvalScope 缓存时复用缓存, 缺失时自动下载到对应目录后测试.

运行日志和 EvalScope 评测输出默认保存在项目 `codex-output/MMDD/precision/` 下. 日志文件名为 `precision_数据集_HHMMSS.log`, EvalScope 在输出根目录下自动创建时间戳子目录保存预测结果和评测报告. 

测试中断后, 在原命令中添加 `--use-cache` 并填写该次 EvalScope 运行的时间戳子目录, 可复用已有结果继续测试.
