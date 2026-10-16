docker run -it \
  --name glm53_int4_song \
  --network host \
  --privileged \
  --device /dev/kfd \
  --device /dev/dri \
  --ipc host \
  --shm-size 64G \
  --group-add video \
  --group-add render \
  --cap-add SYS_PTRACE \
  --security-opt seccomp=unconfined \
  --user "$(id -u):$(id -g)" \
  --ulimit stack=-1:-1 \
  --ulimit memlock=-1:-1 \
  --ulimit nofile=1048576:1048576 \
  -w /home/song/sglang-scripts \
  -v /public/home/public_user/zhangsongge/sglang-scripts:/home/song/sglang-scripts \
  -v /public/home/public_user/zhangsongge/code:/home/song/sglang-scripts/code \
  -v /opt/hyhal:/opt/hyhal:ro \
  -v /model/:/model:ro \
  42.228.13.241:5000/jenkins/model_test_env/sglang:0.5.18-ubuntu22.04-dtk2604-py3.10-20260923-0157 \
  bash
