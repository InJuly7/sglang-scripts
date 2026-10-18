# GLM-5.3-Flash FP8 启动入口

`launch_p.sh` 对应原文 Prefill TP8/CP8/EP8；`launch_d.sh` 对应原文 Decode TP8/DP8/EP8。原始资料保存在 [original_scripts.md](original_scripts.md)，环境变量与配置项清单见 [config_inventory.md](config_inventory.md)。功能分类依据项目的 [env.md](../../docs/env.md) 和 [config.md](../../docs/config.md)。

两个入口独立列出公共环境，日志工具可直接读取各入口的完整排版。网络与日志实现复用 `tools/network.py`、`tools/log_run.py`。

## 默认启动与日志

在项目根目录执行：

```bash
bash nmz/glm53_flash_fp8/launch_p.sh
bash nmz/glm53_flash_fp8/launch_d.sh

# 只生成环境、配置和启动命令日志，不加载模型。
bash nmz/glm53_flash_fp8/launch_p.sh --dry-run
bash nmz/glm53_flash_fp8/launch_d.sh --dry-run

# 记录源码版本，或指定日志位置。
bash nmz/glm53_flash_fp8/launch_p.sh --source --dry-run
bash nmz/glm53_flash_fp8/launch_d.sh --log-file /tmp/glm53_flash_fp8_decode.log --dry-run
```

默认源码模式，使用项目 `code/sglang-das/python` 并记录 Git；`--images` 清除 `PYTHONPATH`，改用已安装的 SGLang 包。日志默认写入当前模型目录的 `logs/`。`--container`、`--image-config`、`--images`、`--source`、`--log-dir`、`--temp`、`--log-file`、`--dry-run` 沿用现有入口。使用 `--container` 时，容器名需已配置在镜像配置文件中；原文镜像信息保存在原始资料中，不为它虚构容器名。

## 可选网络检测

不传网络参数时，保留原文网络环境与默认值。`--network` 或任意网络参数会调用 `network.py`；入口显式传入原文 HTTP 端口 8080、分布式端口 2000 和 Mooncake HCA 默认列表，避免使用工具自身的不同默认值。

```bash
bash nmz/glm53_flash_fp8/launch_p.sh --network --interface enp113s0f0np0 --dry-run
bash nmz/glm53_flash_fp8/launch_d.sh --network --interface enp113s0f0np0 \
  --port 8080 --dist-port 2000 \
  --ib-devices mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7,mlx5_8,mlx5_9 --dry-run
```

| 检测结果 | 入口映射 |
| --- | --- |
| `LOCAL_IP` | 当前角色的 `PREFILL_HOST` 或 `DECODE_HOST`；HTTP 绑定仍为 `0.0.0.0` |
| `PORT` | 当前角色的 `PREFILL_PORT` 或 `DECODE_PORT` |
| `MASTER_IP`、`DIST_PORT` | Decode 的 `--dist-init-addr`；Prefill 没有此配置项 |
| socket 网卡 | `NCCL_SOCKET_IFNAME`、`GLOO_SOCKET_IFNAME` |
| `IB_DEVICES` | `MC_ALLOWED_IBV_DEVICES` |

检测不改写 `NCCL_IB_HCA`、`ROCSHMEM_TOPO_FILE_FORCE`，也不启用原文注释掉的 `ROCSHMEM_ALLOWED_IBV_DEVICES`。这些变量保留原文的继承规则，需调整时按原文在父 Shell 设置。两个入口均为单节点 EP8，只接受网络检测 rank 0；EP16 原文保留在 Markdown 中。

## 原文保留与修复

环境变量和服务配置按功能类别重排，参数名称和值来自原文。保留 `unset NCCL_TOPO_FILE RCCL_TOPO_FILE`、长上下文变量的两次声明、注释中的可选 ROCSHMEM HCA、原始 NSA CLI、NUMA 顺序、Graph 配置和 `ulimit -s 67108864`。

公共环境中粘在一起的 `MC_ALLOWED_IBV_DEVICES` 和 `export ROCSHMEM_IB_GID_INDEX` 拆成两条 `export`，保留各自值。原文仍完整保留在 Markdown 中。

`ep_config.json`、`topo.config` 与原文一致。DeepEP 配置继续使用入口旁的 `ep_config.json`；拓扑默认路径继续为 `/home/work/deepseekv4/topo.config`，部署时应确保该位置的文件与原文拓扑一致。

默认 Prefill 并发 16、静态显存比例 0.8、HiCache 64；默认 Decode 并发 64、静态显存比例 0.85、Graph batch sizes `1 2 4 6 8 10 12`。两端端口 8080，Decode 初始化地址 `10.16.1.26:2000`。不增加原文未设置的量化 CLI、draft 路径或新版本参数。
