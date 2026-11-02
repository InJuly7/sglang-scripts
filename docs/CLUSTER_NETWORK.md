# 集群网络清单

## 深圳集群

| hostname | IP | 默认网卡（socket） |
| --- | --- | --- |
| S1 | 10.41.103.12 | enp10s0f4u2c2 |
| S2 | 10.41.103.10 | enp10s0f4u2 |
| S3 | 10.41.101.164 | eth0 |
| S4 | 10.41.103.4 | enp10s0f4u2 |
| S5 | 10.41.103.19 | enp10s0f4u1 |
| S6 | 10.41.103.11 | enp10s0f4u2 |
| S7 | 10.41.103.8 | enp10s0f4u1 |
| S9 | 10.41.103.6 | enp10s0f4u2 |

## 郑州集群

| hostname | IP | 默认网卡（socket） |
| --- | --- | --- |
| nmz7 | 10.16.1.7 | ens19f0 |
| nmz16 | 10.16.1.16 | ens14f0 |
| nmz18 | 10.16.1.18 | ens14f0 |
| nmz20 | 10.16.1.20 | ens14f0 |
| nmz21 | 10.16.1.21 | ens14f0 |
| nmz26 | 10.16.1.26 | ens14f0 |
| nmz28 | 10.16.1.28 | ens14f0 |

## 检测方式

在仓库根目录执行，将 `S3` 换成目标节点。

```bash
# 检测默认网卡、IP 和活动 IB/RoCE 设备（目标节点需安装 ibstat）
ssh S3 'python3 - --format json' < tools/network.py

# 查看到另一节点实际走的网卡
ssh S3 'ip route get 10.41.103.19'
```

结果中：`LOCAL_IP` 是 IP，`SOCKET_IFNAME` 是默认网卡，`IB_DEVICES` 是 `ibstat` 中至少一个端口同时满足 `State: Active` 和 `Physical state: LinkUp` 的设备名，以逗号分隔（包含 Ethernet/RoCE）。`dev` 是到目标节点实际走的网卡。

工具只输出这三个变量；端口、节点编号、主节点 IP、NCCL/Gloo 网卡由外部 Shell 配置。可通过 `--ib-devices`、`--socket-ifname`、`--local-ip` 直接指定对应值，跳过该项检测。需要自动检测 IB 设备时，没有活动设备或 `ibstat` 不可用会导致检测失败。
