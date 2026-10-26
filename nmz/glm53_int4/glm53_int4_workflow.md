# GLM-5.3 INT4：IFB TP8 启动

在 **nmz16 的 `glm53_int4_song` 容器内**执行。单节点、8 卡、源码模式。

[容器创建 / 进入](../../container/workflow.md) · [精度测试](../../precision/workflow.md)

## 1. 启动服务

```bash
source /opt/dtk/env.sh
cd /home/song/sglang-scripts

# 临时镜像记录，避免容器现有 JSON 的尾逗号影响启动。
printf '%s\n' \
  '{"42.228.13.241:5000/jenkins/model_test_env/sglang:0.5.18-ubuntu22.04-dtk26041-py3.10-20261016-0200": ["glm53_int4_song"]}' \
  > /tmp/glm53-ifb-container-images.json

NNODES=1 NODE_RANK=0 \
MODEL_PATH=/model/GLM-5.3-CHANNEL-INT4-w4a8-MTP-int4/GLM-5.3-CHANNEL-INT4-w4a8-MTP-int4 \
bash nmz/glm53_int4/launch_ifb_tp8.sh \
  --source --network --rank 0 \
  --master 10.16.1.16 --interface ens14f0 \
  --container glm53_int4_song \
  --image-config /tmp/glm53-ifb-container-images.json \
  --log-file nmz/glm53_int4/logs/ifb_tp8_nmz16.log
```

模型路径重复一层是实际目录结构：权重在内层。此命令前台运行，保留终端。

## 2. 确认就绪

日志出现 `The server is fired up and ready to roll!` 后，在另一个容器终端执行：

```bash
curl --noproxy '*' -f http://10.16.1.16:30030/health
```

返回 HTTP 200 即可开始[精度测试](../../precision/workflow.md)。

<details>
<summary>首次准备源码（已拉取则跳过）</summary>

```bash
cd /home/song/sglang-scripts/code
git clone --single-branch --branch glm5.3-w4a8 \
  https://github.com/maxiaobetter/sglang-das.git sglang-das
git -C sglang-das log -1 --format='%H'
```

本次跑通版本：`89174ef0f355651a1fcf26479ff29252cfb10c48`，分支 `glm5.3-w4a8`。

</details>
