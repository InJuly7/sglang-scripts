# GLM-5.3-Flash INT8 启动工作流

### 集群 IP

```yaml
S5: 10.41.103.19
S6: 10.41.103.11
S7: 10.41.103.8
S9: 10.41.103.6
```

各节点使用容器 `glm53_flash_zsg`。在宿主机进入容器；未运行时先启动容器。

```shell
docker start glm53_flash_zsg
docker exec -it glm53_flash_zsg bash
```

以下命令在对应节点的容器内执行。每个终端先初始化环境：

```shell
source /opt/dtk/env.sh
cd /home/song/glm53_flash/sglang-scripts
export TOPO_FILE=/home/song/glm53_flash/topo.config
```

### Task：PD 分离，单测 prefill 性能

S5 启动 prefill EP8：

```shell
NNODES=1 bash nmz/glm5.3_flash_int8/pd/launch_p.sh \
  --network --rank 0 --interface enp10s0f4u1 \
  --container glm53_flash_zsg --source /home/song/glm53_flash/sglang-das
```

S7 启动 decode EP8：

```shell
NNODES=1 bash nmz/glm5.3_flash_int8/pd/launch_d_ep8.sh \
  --network --rank 0 --interface enp10s0f4u1 \
  --container glm53_flash_zsg --source /home/song/glm53_flash/sglang-das
```

两端日志出现服务就绪后，在 S5 的新终端启动 router：

```shell
PREFILL_IP=10.41.103.19 DECODE_IP=10.41.103.8 \
  bash nmz/glm5.3_flash_int8/pd/router.sh
```

在 S5 的新终端启动 e2e 压测。默认并发 32、128 个请求；输入 87040 token（共享前缀 79872、新增 7168），输出 1 token。

```shell
BASE_URL=http://10.41.103.19:30033 bash perf_test/bench_e2e.sh
```

### Task：fake prefill，单测 decode 性能

先停止上述 PD 服务与 router，释放 GPU 和端口。本任务使用 EP16 双节点、fake 传输，不启动 prefill 或 router；脚本启用了 MTP 模拟接受长度 4。

S5 启动 decode rank 0：

```shell
NNODES=2 bash nmz/glm5.3_flash_int8/pd/launch_d_ep16.sh \
  --network --rank 0 --master 10.41.103.19 --interface enp10s0f4u1 \
  --container glm53_flash_zsg --source /home/song/glm53_flash/sglang-das
```

S7 启动 decode rank 1：

```shell
NNODES=2 bash nmz/glm5.3_flash_int8/pd/launch_d_ep16.sh \
  --network --rank 1 --master 10.41.103.19 --interface enp10s0f4u1 \
  --container glm53_flash_zsg --source /home/song/glm53_flash/sglang-das
```

服务就绪后，在 S5 的新终端启动 decode 压测。默认输入 87040 token、输出 900 token，DP16，每个 DP 并发从 1 到 8。

```shell
DP_SIZE=16 BASE_URL=http://10.41.103.19:30032 bash perf_test/bench_decode.sh
```

服务日志位于项目根目录 `logs/`；router 日志位于 `nmz/glm5.3_flash_int8/pd/logs/`；压测结果位于 `perf_test/bench_*`。服务启动命令追加 `--dry-run` 可只检查网络、配置和日志，不加载模型。
