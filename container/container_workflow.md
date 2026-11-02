# 容器创建/启动工作流

## 创建容器
<table>
  <tr>
    <th colspan="6" align="center">Task 创建并进入容器</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>HOST_USER</th>
    <th>HOST_CODE_DIR</th>
    <th>HOST_MODEL_DIR</th>
    <th>CONTAINER_IMAGE</th>
    <th>CONTAINER_NAME</th>
  </tr>
  <tr>
    <th>值</th>
    <td>song</td>
    <td>待填写</td>
    <td>待填写</td>
    <td>待填写</td>
    <td>待填写</td>
  </tr>
</table>


仅 `HOST_USER` 默认使用 `song`;`HOST_CODE_DIR`,`HOST_MODEL_DIR`,`CONTAINER_IMAGE` 和 `CONTAINER_NAME` 均需用户手动提供.

<table>
  <tr>
    <th colspan="2" align="center">Task 创建容器用户输入示例</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th>值</th>
  </tr>
  <tr>
    <td>代码目录 (HOST_CODE_DIR)</td>
    <td>/public/home/apply_test/song/sglang-scripts</td>
  </tr>
  <tr>
    <td>模型目录 (HOST_MODEL_DIR)</td>
    <td>/model</td>
  </tr>
  <tr>
    <td>镜像 (CONTAINER_IMAGE)</td>
    <td>42.228.13.241:5000/jenkins/model_test_env/sglang:0.5.18-ubuntu22.04-dtk26041-py3.10-20261022-1023</td>
  </tr>
  <tr>
    <td>容器名称 (CONTAINER_NAME)</td>
    <td>glm53_int4_song</td>
  </tr>
</table>

在宿主机执行下面指令:
```bash
export HOST_CODE_DIR="/public/home/apply_test/song/sglang-scripts" \
HOST_MODEL_DIR="/model" \
CONTAINER_IMAGE="42.228.13.241:5000/jenkins/model_test_env/sglang:0.5.18-ubuntu22.04-dtk26041-py3.10-20261022-1023" \
CONTAINER_NAME="glm53_int4_song"
cd "${HOST_CODE_DIR}/container/"
bash start_container.sh --create
```
进入容器后,默认以 **root** 执行一次用户初始化并切换:
```bash
bash /home/song/sglang-scripts/container/start_container.sh --change_host
```

## 启动已有容器
<table>
  <tr>
    <th colspan="6" align="center">Task 启动并进入容器</th>
  </tr>
  <tr>
    <th>配置项</th>
    <th colspan="5">CONTAINER_NAME</th>
  </tr>
  <tr>
    <th>值</th>
    <td colspan="5">待填写</td>
  </tr>
</table>


`CONTAINER_NAME` 需用户手动提供,填写要启动的已有容器名称.以用户提供 `glm53_int4_song` 为例.

在宿主机执行下面指令:

```bash
CONTAINER_NAME="glm53_int4_song"
docker start "${CONTAINER_NAME}"
docker exec -it "${CONTAINER_NAME}" bash
```

进入容器后,以 **root** 执行用户初始化并切换:
```bash
bash /home/song/sglang-scripts/container/start_container.sh --change_host
```
