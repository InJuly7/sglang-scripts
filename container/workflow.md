# 容器创建与进入

## 首次创建容器

创建时可通过 `CONTAINER_NAME`、`HOST_USER`、`CONTAINER_IMAGE`、`HOST_CODE_DIR`、`HOST_MODEL_DIR` 覆盖默认配置。
```bash
export HOST_USER="song" \
HOST_CODE_DIR="/public/home/apply_test/song/sglang-scripts" \
HOST_MODEL_DIR="/model" \
CONTAINER_IMAGE="42.228.13.241:5000/jenkins/model_test_env/sglang:0.5.18-ubuntu22.04-dtk26041-py3.10-20261022-1023" \
CONTAINER_NAME="glm53_int4_song"
cd "${HOST_CODE_DIR}/container/"
bash start_container.sh --create
```
进入容器后，以 **root** 执行一次用户初始化并切换：
```bash
# 容器执行
bash /home/song/sglang-scripts/container/start_container.sh --change_host
```

创建脚本将实际使用的镜像名保存为容器环境变量 `CONTAINER_IMAGE`。以后通过 `docker exec` 进入的 shell，以及上述切换用户后的 shell，均可通过 `echo "$CONTAINER_IMAGE"` 读取；容器重启后仍保留。该设置在新建容器时生效，已有容器需重新创建才能保存此环境变量。

## 已有容器：启动并进入
```bash
# 宿主机执行
CONTAINER_NAME="glm53_int4_song"
docker start ${CONTAINER_NAME}
docker exec -it ${CONTAINER_NAME} bash

# 容器执行
bash /home/song/sglang-scripts/container/start_container.sh --change_host
```
