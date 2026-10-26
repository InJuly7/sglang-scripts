# 模型传输

## 1. 快传：nmz16 → 811

先登录并进入 tmux：

```bash
ssh nmz16
tmux new -A -s glm53-811
```

再粘贴下面命令：

```bash
~/rayfile-c -a zzefile.scnet.cn -P 65012 \
  -u jsyadmin -w 'b1ed11352f319f9f99-a2ac-4b30-865e-a0c166808430' \
  -tm -no-meta -symbolic-links follow \
  -retry 10 -retrytimeout 30 \
  -o upload \
  -d '/L4/zhengzhou/wangzh/test/pd/glm5.3' \
  -s '/public4/opendas/DL_DATA/llm-models-qua/GLM-5.3-CHANNEL-INT4-w4a8-MTP-int4'
```

811 上的目标位置：`/jsyadmin/L4/zhengzhou/wangzh/test/pd/glm5.3`。服务端 `-d` 不加 `/jsyadmin`，已核对。

## 2. rsync：nmz16 → S3（可断点续传）

先登录并进入 tmux：

```bash
ssh S3
tmux new -A -s glm53-transfer
```

再粘贴传输命令，按提示输入跳板机和 nmz16 的密码：

```bash
rsync -rt \
  --partial --partial-dir=.rsync-partial \
  --info=progress2 --human-readable --timeout=300 \
  --log-file="$HOME/glm53-transfer.log" \
  -e 'ssh -o ConnectTimeout=20 -o ServerAliveInterval=30 -o ServerAliveCountMax=6 -J zhangsongge@42.228.13.241:65024' \
  zhangsongge@10.16.1.16:/public4/opendas/DL_DATA/llm-models-qua/GLM-5.3-CHANNEL-INT4-w4a8-MTP-int4 \
  /public/opendas/DL_DATA/llm-models/
```

中断后重跑同一条 rsync 命令即可续传。

## 离开 / 回来看进度

**离开：按 `Ctrl+b`，松开，再按 `d`。** 此后电脑关机不影响远端任务。

回来看进度：先 SSH 登录对应服务器，再运行对应的 `tmux new -A -s ...` 命令。
