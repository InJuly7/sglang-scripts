# 服务入口与独立 Python 工具

按功能查找配置或重排其他脚本时，使用 [env.md](/home/song/program/sglang-scripts/docs/env.md) 和 [config.md](/home/song/program/sglang-scripts/docs/config.md)。两份文档分别记录环境变量和配置项，提供 sglang-das 源码提示与引用位置。

`launch_p.sh`（原 `p0.sh`）是总入口，保留按功能分组的服务配置和启动参数。脚本先按需调用 `network.py`，再设置服务环境，最后调用 `log_run.py` 记录最终环境和启动命令并启动服务。

## 一条命令运行

```bash
# 使用脚本中的默认网络配置，日志默认写到脚本旁的 logs/。
bash nmz/glm5.3_flash_int8/pd/launch_p.sh --container glm53_flash_zsg

# 只记录启动前日志，不启动 SGLang。
bash nmz/glm5.3_flash_int8/pd/launch_p.sh --container glm53_flash_zsg --source --dry-run

# 调用 Python 检测网卡/IP，覆盖默认网络配置。
bash nmz/glm5.3_flash_int8/pd/launch_p.sh --network -r 0 --container glm53_flash_zsg --source --dry-run

# 非零 rank 提供主节点 IP；NNODES 通过环境传入。
NNODES=2 bash nmz/glm5.3_flash_int8/pd/launch_p.sh -r 1 --master 10.41.103.19 --container glm53_flash_zsg

# 指定日志目录或精确文件路径。
bash nmz/glm5.3_flash_int8/pd/launch_p.sh --container glm53_flash_zsg --log-dir /path/to/logs --dry-run
bash nmz/glm5.3_flash_int8/pd/launch_p.sh --container glm53_flash_zsg --log-file /path/to/prefill.log --dry-run
```

`--network` 或任何网络参数（rank、master、interface、port、dist-port、ib-devices）会启用网络检测。不传这些参数时，沿用脚本中的默认值或从父进程继承的值。`network.py` 检测完成后输出经过引用的 export 语句，由入口加载到当前 Shell。

日志始终在配置完成后采集，只记录一次服务启动命令。默认每次创建唯一文件；`--log-dir` 改变目录，`--log-file` 指定文件并追加写入，两者互斥。`--temp` 是 `--log-dir` 的别名。`--images` 是默认模式，记录安装环境；`--source [DIR]` 额外记录源码 Git 版本，省略目录时定位当前 Python 使用的源码。

环境变量及启动参数按 `launch_p.sh` 中的声明顺序展示，附近的注释、空行直接保留，不识别标题层级、不生成分组。没有注释的脚本也按声明顺序逐项记录。被 unset 的变量记录其当前状态。使用入口时只记录脚本声明的配置，不按前缀追加其他环境变量。实际执行的参数值与顺序保持不变。

## 镜像与容器名配置

`container/container_images.json` 以镜像引用为键、容器名列表为值。一个镜像可以对应多个容器，一个容器名只能配置一次。当前两个容器分别对应各自的镜像。

```json
{
  "registry/sglang:tag": ["container_a", "container_b"]
}
```

通过 `--container NAME` 或 `CONTAINER_NAME` 环境变量指定容器名，用 `--image-config FILE` 指定其他配置文件。hostname 本身与配置中的容器名匹配时可自动查找；例如 `HOSTNAME=S5` 时应显式提供容器名。日志分别记录 HOSTNAME、CONTAINER_NAME 和配置中的 IMAGE_REF，不调用 Docker 查询。指定容器未配置或配置重复时会报错。

## Python 工具可独立使用

`network.py` 与 `log_run.py` 不依赖服务入口，使用标准库，无需安装额外依赖。

```bash
# 输出网络配置，或者携带网络环境执行任意命令。
python3 network.py -r 0 --format json
python3 network.py -r 0 -- python3 my_service.py

# 包装任意命令，同时输出到终端与日志，保留退出码并转发中断信号。
python3 log_run.py --images -- python3 my_service.py
python3 log_run.py --log-file /path/to/service.log -- python3 my_service.py

# 只输出当前环境，或只生成日志、不执行命令。
python3 log_run.py --container glm53_flash_zsg --source --collect-env
python3 log_run.py --container glm53_flash_zsg --dry-run -- python3 my_service.py
```

总入口自动通过 `LOG_LAUNCH_SCRIPT` 传递自身路径，日志默认沿用入口脚本的排布，无需展示参数。日志工具只读取该脚本的原始注释、变量声明及 SERVER_ARGS，不执行或求值该文件，不要求注释采用特定格式。独立使用且没有入口上下文时，输出全部环境变量，保留实际环境和命令的顺序，不筛选前缀。独立包装另一个 Shell 脚本时，环境报告采集的是包装器当时的环境，子脚本后续设置的变量不会反向传回；因此服务入口在完成配置后才调用日志工具。

网络检测仅支持 Linux，读取 `/proc/net/route` 与网卡 IPv4 地址，无需 ifconfig。多默认路由时需用 `--interface` 指定网卡；非零 rank 必须提供 `--master`。
