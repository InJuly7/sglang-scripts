# GLM-5.3 INT4 启动工作流

## 公共启动工具配置

<table>
  <tr>
    <th colspan="2" align="center">Task 启动工具默认配置</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>默认值</th>
  </tr>
  <tr>
    <td>运行方式 (--source / --images)</td>
    <td>source</td>
  </tr>
  <tr>
    <td>节点编号 (--rank / -r)</td>
    <td>待填写, 单节点使用 0</td>
  </tr>
  <tr>
    <td>节点数量 (--nodes / -n)</td>
    <td>待填写, 单节点使用 1</td>
  </tr>
  <tr>
    <td>网络自动检测 (--network)</td>
    <td>默认开启</td>
  </tr>
  <tr>
    <td>网络检测网卡 (--socket-ifname)</td>
    <td>启用网络检测时自动检测</td>
  </tr>
  <tr>
    <td>日志目录 (--log-dir / --temp)</td>
    <td>Prefill/Decode 为 sglang-script/codex-output/MMDD/glm53_int4_pd/, IFB 为 sglang-script/codex-output/MMDD/glm53_int4_ifb/</td>
  </tr>
  <tr>
    <td>指定日志文件 (--log-file)</td>
    <td>默认不指定, 自动生成脚本名_HHMMSS.log</td>
  </tr>
  <tr>
    <td>只记录启动配置 (--dry-run)</td>
    <td>false</td>
  </tr>
  <tr>
    <td>Decode Fake Prefill (--fake-prefill)</td>
    <td>关闭, 仅 launch_d.sh 支持</td>
  </tr>
  <tr>
    <td>容器镜像 (CONTAINER_IMAGE)</td>
    <td>继承容器环境, 未传入时日志显示未提供</td>
  </tr>
  <tr>
    <td>容器名称 (CONTAINER_NAME)</td>
    <td>继承容器环境, 未传入时日志显示未提供</td>
  </tr>
</table>

网络配置支持 `--local-ip`, `--socket-ifname`, `--ib-devices` 或对应环境变量. 默认启用网络工具, 网络工具保留已指定的值, 仅自动检测空项. IB 设备根据 ibstat 的 Active/LinkUp 端口检测.

`NODE_RANK` 和 `NNODES` 默认均为空, 需通过环境变量或 `--rank`, `--nodes` 指定. rank 0 的 `MASTER_IP` 默认跟随最终的 `LOCAL_IP`, 其他节点需设置 rank 0 的 IP。Decode 入口支持 `--master-ip IP` 设置 `MASTER_IP`，命令行优先于同名环境变量。

`--source` 使用项目的 `code/sglang-das/python`, `--images` 清除 `PYTHONPATH` 后使用当前环境中已安装的包. `--dry-run` 只记录配置和启动命令, 不启动 SGLang. `--log-file` 追加写入指定文件.

容器的 `CONTAINER_IMAGE` 和 `CONTAINER_NAME` 由容器环境传入时自动记录, 启动脚本未设置默认值, 未传入时日志显示未提供.

## PD 分离模式 Prefill 服务

<table>
  <tr>
    <th colspan="2" align="center">Task PD 分离模式 Prefill 服务启动</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>默认值</th>
  </tr>
  <tr>
    <td>本机服务 IP (LOCAL_IP)</td>
    <td>启用网络工具时自动检测</td>
  </tr>
  <tr>
    <td>服务端口 (PORT)</td>
    <td>30032</td>
  </tr>
  <tr>
    <td>分布式主节点 IP (MASTER_IP)</td>
    <td>rank 0 默认跟随 LOCAL_IP, 其他节点需指定</td>
  </tr>
  <tr>
    <td>分布式通信端口 (DIST_PORT)</td>
    <td>5000</td>
  </tr>
  <tr>
    <td>Bootstrap 端口 (BOOTSTRAP_PORT)</td>
    <td>8199</td>
  </tr>
  <tr>
    <td>节点数量 (NNODES)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>当前节点 rank (NODE_RANK)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>模型路径 (MODEL_PATH)</td>
    <td>/model/GLM-5.3-Channel-INT4-w4a8</td>
  </tr>
  <tr>
    <td>通信网卡 (SOCKET_IFNAME)</td>
    <td>启用网络工具时自动检测</td>
  </tr>
  <tr>
    <td>IB 设备列表 (IB_DEVICES)</td>
    <td>启用网络工具时自动检测</td>
  </tr>
  <tr>
    <td>DeepEP 配置文件 (DEEPEP_CONFIG)</td>
    <td>sglang-script/nmz/glm53_int4/ep_config.json, 仅文件存在时添加 --deepep-config</td>
  </tr>
  <tr>
    <td>CP 数量 (CP_SIZE / --cp)</td>
    <td>8</td>
  </tr>
  <tr>
    <td>TP 数量 (TP_SIZE / --tp)</td>
    <td>8</td>
  </tr>
  <tr>
    <td>PP 数量 (PP_SIZE / --pp)</td>
    <td>1</td>
  </tr>
  <tr>
    <td>EP 数量 (EP_SIZE / --ep)</td>
    <td>8</td>
  </tr>
</table>

Prefill 默认使用 Attention CP8,TP8,EP8,PP1,可分别通过 `--cp`, `--tp`, `--ep`, `--pp` 参数设置.服务端口为 30032,Bootstrap 端口为 8199.
以下为单节点启动示例, IP, 网卡和 IB 设备自动检测, 其余配置使用上表默认值:

```bash
source /opt/dtk/env.sh
cd /home/song/sglang-scripts && \
bash nmz/glm53_int4/launch_p.sh \
  --source \
  --nodes 1 \
  --rank 0
```

默认日志位置为 `sglang-script/codex-output/MMDD/glm53_int4_pd/launch_p_HHMMSS.log`.

## PD 分离模式 Decode 服务

<table>
  <tr>
    <th colspan="2" align="center">Task PD 分离模式 Decode 服务启动</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>默认值</th>
  </tr>
  <tr>
    <td>本机服务 IP (LOCAL_IP)</td>
    <td>启用网络工具时自动检测</td>
  </tr>
  <tr>
    <td>服务端口 (PORT)</td>
    <td>30032</td>
  </tr>
  <tr>
    <td>分布式主节点 IP (MASTER_IP)</td>
    <td>rank 0 默认跟随 LOCAL_IP, 其他节点需指定</td>
  </tr>
  <tr>
    <td>分布式通信端口 (DIST_PORT)</td>
    <td>5000</td>
  </tr>
  <tr>
    <td>Bootstrap 端口 (BOOTSTRAP_PORT)</td>
    <td>8199</td>
  </tr>
  <tr>
    <td>节点数量 (NNODES)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>当前节点 rank (NODE_RANK)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>TP 数量 (TP_SIZE / --tp)</td>
    <td>8</td>
  </tr>
  <tr>
    <td>DP 数量 (DP_SIZE / --dp)</td>
    <td>8</td>
  </tr>
  <tr>
    <td>EP 数量 (EP_SIZE / --ep)</td>
    <td>8</td>
  </tr>
  <tr>
    <td>静态显存比例 (MEM_FRACTION_STATIC)</td>
    <td>0.85, EP_SIZE=16 时为 0.90</td>
  </tr>
  <tr>
    <td>模型路径 (MODEL_PATH)</td>
    <td>/model/GLM-5.3-Channel-INT4-w4a8</td>
  </tr>
  <tr>
    <td>通信网卡 (SOCKET_IFNAME)</td>
    <td>启用网络工具时自动检测</td>
  </tr>
  <tr>
    <td>IB 设备列表 (IB_DEVICES)</td>
    <td>启用网络工具时自动检测</td>
  </tr>
  <tr>
    <td>模拟接受长度 (SGLANG_SIMULATE_ACC_LEN)</td>
    <td>默认未设置, 使用 --fake-prefill 时为 4</td>
  </tr>
</table>

Decode 默认使用 TP8, DP8, EP8 和 Mooncake 传输. `--tp`, `--dp`, `--ep` 和 `--nodes` 分别独立设置.

以下为单节点启动示例, IP, 网卡和 IB 设备自动检测, 其余配置使用上表默认值:

```bash
source /opt/dtk/env.sh
cd /home/song/sglang-scripts && \
bash nmz/glm53_int4/launch_d.sh \
  --source \
  --nodes 1 \
  --rank 0 \
  --tp 8 \
  --dp 8 \
  --ep 8 \
  --network
```

如需启动 Fake Prefill 的 Decode 服务, 在上方命令末尾添加 `--fake-prefill`. 此时传输后端从 mooncake 改为 fake. 正常模式会清除这两个模拟变量, 即使外部传入也不会保留.

默认日志位置为 `sglang-script/codex-output/MMDD/glm53_int4_pd/launch_d_HHMMSS.log`.

## IFB 服务

<table>
  <tr>
    <th colspan="2" align="center">Task IFB 服务可覆盖环境变量</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>默认值</th>
  </tr>
  <tr>
    <td>本机服务 IP (LOCAL_IP)</td>
    <td>启用网络工具时自动检测</td>
  </tr>
  <tr>
    <td>服务端口 (PORT)</td>
    <td>30030</td>
  </tr>
  <tr>
    <td>分布式主节点 IP (MASTER_IP)</td>
    <td>rank 0 默认跟随 LOCAL_IP, 其他节点需指定</td>
  </tr>
  <tr>
    <td>分布式通信端口 (DIST_PORT)</td>
    <td>5000</td>
  </tr>
  <tr>
    <td>节点数量 (NNODES)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>当前节点 rank (NODE_RANK)</td>
    <td>待填写</td>
  </tr>
  <tr>
    <td>模型路径 (MODEL_PATH)</td>
    <td>/model/GLM-5.3-Channel-INT4-w4a8</td>
  </tr>
  <tr>
    <td>通信网卡 (SOCKET_IFNAME)</td>
    <td>启用网络工具时自动检测</td>
  </tr>
  <tr>
    <td>IB 设备列表 (IB_DEVICES)</td>
    <td>启用网络工具时自动检测</td>
  </tr>
  <tr>
    <td>TP 数量 (TP_SIZE / --tp)</td>
    <td>8</td>
  </tr>
  <tr>
    <td>DP 数量 (DP_SIZE / --dp)</td>
    <td>1</td>
  </tr>
  <tr>
    <td>EP 数量 (EP_SIZE / --ep)</td>
    <td>1</td>
  </tr>
</table>

IFB 默认使用 TP8, DP1 和 EP1, 不开启 PD 分离, 服务端口为 30030.

以下为单节点启动示例, IP, 网卡和 IB 设备自动检测, 其余配置使用上表默认值:

```bash
source /opt/dtk/env.sh
cd /home/song/sglang-scripts && \
bash nmz/glm53_int4/launch_ifb.sh \
  --source \
  --nodes "1" \
  --rank "0"
```

默认日志位置为 `sglang-script/codex-output/MMDD/glm53_int4_ifb/launch_ifb_HHMMSS.log`.

三个脚本的模型路径默认均为 `/model/GLM-5.3-Channel-INT4-w4a8`.

PD 分离模式分别在对应节点启动 Prefill 和 Decode, 然后按 Router 工作流启动 Router. IFB 使用独立启动脚本.
