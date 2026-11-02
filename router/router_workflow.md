# PD Router 启动工作流
<table>
  <tr>
    <th colspan="8" align="center">Task Router</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>Router IP</th>
    <th>Prefill IP</th>
    <th>Decode IP</th>
    <th>Router 端口</th>
    <th>Prefill 端口</th>
    <th>Decode 端口</th>
    <th>Bootstrap 端口</th>
  </tr>
  <tr>
    <th>值</th>
    <td>待填写</td>
    <td>待填写</td>
    <td>待填写</td>
    <td>30033</td>
    <td>30032</td>
    <td>30032</td>
    <td>8199</td>
  </tr>
</table>


<table>
  <tr>
    <th colspan="2" align="center">Task Router 用户输入示例</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>Router IP</td>
    <td>10.41.101.164</td>
  </tr>
  <tr>
    <td>Prefill IP</td>
    <td>10.41.101.164</td>
  </tr>
  <tr>
    <td>Decode IP</td>
    <td>10.41.101.164</td>
  </tr>
  <tr>
    <td>Router 端口</td>
    <td>30033</td>
  </tr>
  <tr>
    <td>Prefill 端口</td>
    <td>30032</td>
  </tr>
  <tr>
    <td>Decode 端口</td>
    <td>30032</td>
  </tr>
  <tr>
    <td>Bootstrap 端口</td>
    <td>8199</td>
  </tr>
</table>

执行下面指令
```bash
source /opt/dtk/env.sh
cd /home/song/sglang-scripts && \
ROUTER_IP=10.41.101.164 \
PREFILL_IP=10.41.101.164 \
DECODE_IP=10.41.101.164 \
ROUTER_PORT=30033 \
PREFILL_PORT=30032 \
DECODE_PORT=30032 \
BOOTSTRAP_PORT=8199 \
bash router/router.sh
```
