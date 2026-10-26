# 容器创建与进入

目标：**S1、S2 / `glm53_int4_song`**。

- 镜像：`42.228.13.241:5000/jenkins/model_test_env/sglang:0.5.18-ubuntu22.04-dtk26041-py3.10-20261022-1023`
- 宿主机代码：`/public/home/apply_test/song/sglang-scripts`
- 容器工作目录：`/home/song/sglang-scripts/`
- 模型：`/model/GLM-5.3-Channel-INT4-w4a16`，宿主机 `/model` 只读挂载。
- 容器用户：`song`，UID/GID 为创建时宿主机用户的 UID/GID（当前 1009:1009）。

## 已有容器：启动并进入

在 **S1 或 S2 宿主机**执行：

```bash
docker start glm53_int4_song
docker exec -it --user 0:0 glm53_int4_song \
  bash /home/song/sglang-scripts/container/start_container.sh --change_host
```

进入后是 `song` 用户，与宿主机代码目录属主使用相同 UID/GID。

## 首次创建：只做一次

先确认 [start_container.sh](start_container.sh) 中的宿主机挂载路径、模型目录和镜像适用于当前机器。

在 **S1 或 S2 宿主机的项目根目录**执行：

```bash
bash container/start_container.sh --create
```

进入容器后，以 **root** 执行一次用户初始化并切换：

```bash
bash /home/song/sglang-scripts/container/start_container.sh --change_host
```

创建时可通过环境变量覆盖默认配置：

```bash
HOST_USER="song" \
HOST_CODE_DIR="/public/home/apply_test/song/sglang-scripts" \
HOST_MODEL_DIR="/model" \
CONTAINER_IMAGE="42.228.13.241:5000/jenkins/model_test_env/sglang:0.5.18-ubuntu22.04-dtk26041-py3.10-20261022-1023" \
bash container/start_container.sh --create
```

脚本保存 `HOST_USER=song` 和宿主机的 `HOST_UID`、`HOST_GID`，供用户初始化和切换使用。
可通过 `CONTAINER_NAME`、`HOST_USER`、`CONTAINER_IMAGE`、`HOST_CODE_DIR`、`HOST_MODEL_DIR` 覆盖默认配置。
