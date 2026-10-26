# 精度测试：HumanEval

前提：[IFB TP8 服务](../nmz/glm53_int4/glm53_int4_workflow.md)已就绪，地址为 `http://10.16.1.16:30030`。

在 **nmz16 的 `glm53_int4_song` 容器内另开终端**执行，不要关闭服务终端。

## 1. 准备环境

```bash
source /opt/dtk/env.sh
export PATH="$HOME/.local/bin:$PATH"
export NO_PROXY="${NO_PROXY:+${NO_PROXY},}10.16.1.16"
export no_proxy="${no_proxy:+${no_proxy},}10.16.1.16"
cd /home/song/sglang-scripts/precision
```

EvalScope 已安装在 `$HOME/.local/bin`；找不到命令时，重新执行上面的 `export PATH`。

## 2. 运行 HumanEval

```bash
evalscope eval \
  --model GLM-5.3-W4A8 \
  --api-url http://10.16.1.16:30030/v1 \
  --api-key EMPTY \
  --eval-type openai_api \
  --datasets humaneval \
  --generation-config '{"max_tokens":16384,"temperature":1.0,"top_p":0.95}' \
  --work-dir ./outputs/humaneval_16k_t1_p095
```

## 3. 查看结果

结果保存在 `/home/song/sglang-scripts/precision/outputs/humaneval_16k_t1_p095/`。
