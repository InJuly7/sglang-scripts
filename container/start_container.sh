#!/usr/bin/env bash
# 宿主机启动示例：手动修改以下变量可覆盖默认值。
# HOST_USER="song" \
# HOST_CODE_DIR="/public/home/apply_test/song/sglang-scripts" \
# HOST_MODEL_DIR="/model" \
# CONTAINER_IMAGE="42.228.13.241:5000/jenkins/model_test_env/sglang:0.5.18-ubuntu22.04-dtk2604-py3.10-20260923-0157" \
# bash start_container.sh --create
set -e

case "${1:-}" in
  --create)
    CONTAINER_IMAGE="${CONTAINER_IMAGE:-42.228.13.241:5000/jenkins/model_test_env/sglang:0.5.18-ubuntu22.04-dtk26041-py3.10-20261022-1023}"
    # 宿主机执行：root 启动，保存宿主机身份。
    docker run -it \
      --name "${CONTAINER_NAME:-glm53_int4_song}" \
      --user 0:0 \
      -e CONTAINER_IMAGE="$CONTAINER_IMAGE" \
      -e HOST_USER="${HOST_USER:-song}" \
      -e HOST_UID="$(id -u)" \
      -e HOST_GID="$(id -g)" \
      --network host \
      --privileged \
      --device /dev/kfd \
      --device /dev/dri \
      --group-add video \
      --group-add render \
      --ipc host \
      --shm-size 64G \
      --cap-add SYS_PTRACE \
      --security-opt seccomp=unconfined \
      --ulimit stack=-1:-1 \
      --ulimit memlock=-1:-1 \
      --ulimit nofile=1048576:1048576 \
      -w /home/song/sglang-scripts/ \
      -v "${HOST_CODE_DIR:-/public/home/apply_test/song/sglang-scripts}:/home/song/sglang-scripts" \
      -v /opt/hyhal:/opt/hyhal:ro \
      -v "${HOST_MODEL_DIR:-/model}:/model:ro" \
      "$CONTAINER_IMAGE" \
      bash
    ;;
  --change_host)
    if [[ ! -f /.dockerenv || $(id -u) -ne 0 ]]; then
      echo "请在容器内以 root 执行 --change_host"
      exit 1
    fi

    : "${HOST_USER:?缺少宿主机用户名}"
    : "${HOST_UID:?缺少宿主机 UID}"
    : "${HOST_GID:?缺少宿主机 GID}"

    # 1. 创建用户组：组名与宿主机用户名相同，GID 与宿主机相同。
    if ! getent group "$HOST_GID" >/dev/null; then
      groupadd \
        --gid "$HOST_GID" \
        "$HOST_USER"
    fi

    # 2. 创建用户：useradd 才是实际创建用户的命令。
    # --uid / --gid：使用宿主机的 UID / GID，保证文件归属一致。
    # --groups：加入 video、render 组，用于访问 GPU。
    # --home-dir / --shell：设置用户的 HOME 路径和默认终端。
    # --no-create-home：此处只登记用户，下一步单独准备 HOME 目录。
    if ! id "$HOST_USER" >/dev/null 2>&1; then
      useradd \
        --uid "$HOST_UID" \
        --gid "$HOST_GID" \
        --groups video,render \
        --home-dir /home/song \
        --shell /bin/bash \
        --no-create-home \
        "$HOST_USER"
    fi

    # 3. 准备 HOME 目录，并把该目录的所有者设置为新用户。
    mkdir -p /home/song
    chown "$HOST_UID:$HOST_GID" /home/song

    # 4. 切换为新用户，加载其用户组，并进入 Bash。
    # env 同时更新 HOME、USER、LOGNAME，让终端环境与新身份一致。
    exec setpriv \
      --reuid="$HOST_UID" \
      --regid="$HOST_GID" \
      --init-groups \
      env \
        HOME=/home/song \
        USER="$HOST_USER" \
        LOGNAME="$HOST_USER" \
        bash
    ;;
  *)
    echo "宿主机创建：bash start_container.sh --create"
    echo "容器内切换：bash start_container.sh --change_host"
    exit 1
    ;;
esac
