#!/usr/bin/env python3
"""独立命令日志包装器，包含软件环境和源码版本采集。"""

import argparse
import contextlib
from datetime import datetime
import importlib.metadata
import importlib.util
import os
from pathlib import Path
import re
import socket
import shlex
import signal
import subprocess
import sys

from log_paths import create_log_path


def git_value(directory, *arguments):
    # 参数列表不经过 Shell 展开，源码路径包含空格时也能正确处理。
    try:
        result = subprocess.run(
            ["git", "-C", str(directory), *arguments],
            capture_output=True, text=True, timeout=10, check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    return result.stdout.strip() if result.returncode == 0 else None


def print_source(explicit_path, module_path):
    if explicit_path:
        directory = Path(explicit_path).resolve()
        candidates = [
            directory / "python/sglang/__init__.py",
            directory / "sglang/__init__.py",
            directory / "__init__.py",
        ]
        module_file = next((p for p in candidates if p.is_file() and p.parent.name == "sglang"), None)
    else:
        module_file = Path(module_path).resolve() if module_path else None

    if module_file is None:
        print("WARNING: 未找到 SGLang 源码，请检查项目的 code/sglang-das")
        return
    directory = module_file.parent
    root = git_value(directory, "rev-parse", "--show-toplevel")
    if not root:
        print(f"WARNING: {directory} 没有可用的 Git 仓库")
        return
    # 确认模块文件由仓库跟踪，避免误报安装目录外层其他项目的 commit。
    relative_file = module_file.relative_to(root)
    if git_value(root, "ls-files", "--error-unmatch", str(relative_file)) is None:
        print(f"WARNING: {module_file} 不属于该 Git 仓库跟踪的源码")
        return
    print(f"SOURCE_ROOT={root}")
    print(f"SOURCE_COMMIT={git_value(root, 'rev-parse', 'HEAD')}")
    branch = git_value(root, "branch", "--show-current")
    print(f"SOURCE_BRANCH={branch if branch else '<detached HEAD>'}")
    changes = git_value(root, "status", "--porcelain")
    print(f"SOURCE_DIRTY={'unknown' if changes is None else bool(changes)}")


def print_dtk_versions(environment):
    print("===== DTK / 驱动 / HIP 版本 =====")
    script = """printf '%s\\n' 'COMMAND: source /opt/dtk/env.sh'
source /opt/dtk/env.sh || exit $?
for command in 'hy-smi --showdriverversion' 'hipcc --version'; do
    printf '%s\\n' "COMMAND: $command"
    $command
    status=$?
    if (( status != 0 )); then
        printf 'WARNING: %s 执行失败（退出码 %s）\\n' "$command" "$status"
    fi
done
"""
    try:
        result = subprocess.run(
            ["bash", "-c", script], env=environment,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, timeout=30, check=False,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        print(f"WARNING: DTK 版本采集失败：{error}")
        return
    print(result.stdout, end="" if result.stdout.endswith("\n") else "\n")
    if result.returncode != 0:
        print(f"WARNING: DTK 环境加载失败（退出码 {result.returncode}）")


def collect_environment(mode="source", source_dir="", environment=None, layout=None):
    environment = os.environ if environment is None else environment
    print("===== 软件环境 =====")
    print(f"MODE={mode}")
    # 镜像由容器创建脚本通过 CONTAINER_IMAGE 环境变量传入。
    print(f"HOSTNAME={socket.gethostname()}")
    print(f"CONTAINER_NAME={environment.get('CONTAINER_NAME', '<未提供>')}")
    print(f"CONTAINER_IMAGE={environment.get('CONTAINER_IMAGE', '<未提供>')}")
    print(f"PYTHON={sys.executable} {sys.version.split()[0]}")
    print_dtk_versions(environment)
    # 查询顶层包位置，不导入 SGLang，不触发 GPU 初始化。
    spec = importlib.util.find_spec("sglang")
    module_path = spec.origin if spec else None
    print(f"SGLANG_MODULE_PATH={module_path or '<未找到>'}")

    print("===== 依赖版本（lightop|deep|sglang|flash|triton） =====")
    packages = {}
    # 使用当前 python3 的安装元数据，避免 pip3 指向另一套解释器。
    # 与 pip list 一样按规范化包名去重，保留搜索顺序中的首条元数据。
    # 多个安装目录或残留的 dist-info/egg-info 可能让同一包被枚举多次；
    # 不能按版本号选最大值，否则会误报被前面搜索路径遮蔽的版本。
    for distribution in importlib.metadata.distributions():
        name = distribution.metadata.get("Name", "")
        if re.search(r"lightop|deep|sglang|flash|triton", name, re.IGNORECASE):
            canonical_name = re.sub(r"[-_.]+", "-", name).lower()
            if canonical_name not in packages:
                packages[canonical_name] = (name, distribution.version)
    for name, version in sorted(packages.values()):
        print(f"{name}=={version}")

    # images 分支完全不执行源码定位或 Git 命令。
    if mode == "source":
        print("===== 源码版本 =====")
        print_source(source_dir, module_path)

    print_environment(environment, layout)


def read_layout(path):
    """读取声明顺序及其前面的原始注释、空行，不识别分组标题。"""
    if path is None:
        return None
    variables, arguments = [], []
    pending = []
    in_arguments = False
    for raw in Path(path).read_text().splitlines():
        line = raw.strip()
        if line.startswith("#!"):
            continue
        if not line or line.startswith("#"):
            pending.append(raw)
            continue
        if line == "SERVER_ARGS=(":
            in_arguments = True
            continue
        if in_arguments:
            if line == ")":
                in_arguments = False
                pending = []
            else:
                option = re.match(r"(--[\w-]+)", line)
                if option:
                    indent = raw[:len(raw) - len(raw.lstrip())]
                    arguments.append((pending, option.group(1), indent))
                    pending = []
            continue
        assignment = re.match(r"(?:export\s+)?([A-Za-z_][A-Za-z_0-9]*)=", line)
        if assignment:
            variables.append((pending, assignment.group(1), False))
            pending = []
        elif line.startswith(("unset ", "export ")):
            for name in shlex.split(line)[1:]:
                if re.fullmatch(r"[A-Za-z_][A-Za-z_0-9]*", name):
                    variables.append((pending, name, line.startswith("unset ")))
                    pending = []
        else:
            # Shell 控制逻辑和调用代码不是配置展示内容。
            pending = []
    return variables, arguments


def print_environment(environment, layout=None):
    print("===== 当前环境变量和配置（已 export） =====")
    emitted = set()

    def emit(name):
        value = environment.get(name, "<unset>")
        if re.search(r"PASSWORD|SECRET|API_KEY|ACCESS_TOKEN|AUTH_TOKEN", name, re.IGNORECASE):
            value = "<redacted>" if name in environment else "<unset>"
        print(f"{name}={value}")
        emitted.add(name)

    if layout is None:
        # 独立调用没有脚本上下文时，输出所有环境，不按前缀筛选。
        for name in environment:
            emit(name)
        return
    for comments, name, is_unset in layout[0]:
        if name in emitted or (name not in environment and not is_unset):
            continue
        for line in comments:
            print(line)
        emit(name)


def print_command(command, layout=None):
    """按实际 argv 输出一次，沿用源码注释及空行，不生成分组标题。"""
    print("\n===== 启动命令与配置项 =====")
    annotations = {option: (comments, indent) for comments, option, indent in (layout or ([], []))[1]}
    if not any(arg.startswith("--") for arg in command):
        print(f"COMMAND: {shlex.join(command)}")
        return
    first = next(i for i, arg in enumerate(command) if arg.startswith("--"))
    print(f"COMMAND: {shlex.join(command[:first])}")
    index = first
    while index < len(command):
        end = index + 1
        while end < len(command) and not command[end].startswith("--"):
            end += 1
        comments, indent = annotations.get(command[index].split("=", 1)[0], ([], "  "))
        for line in comments:
            print(line)
        print(indent + shlex.join(command[index:end]))
        index = end


class TeeText:
    """环境报告同步写到终端与日志。"""

    def __init__(self, log):
        self.log = log
        self.stdout = sys.stdout

    def write(self, text):
        data = text.encode("utf-8", errors="replace")
        self.log.write(data)
        self.stdout.write(text)
        return len(text)

    def flush(self):
        self.log.flush()
        self.stdout.flush()


def run_logged(command, log_dir, mode, source_dir, environment=None, layout=None, dry_run=False, log_file=None,
               task="tools", log_name="run"):
    explicit_file = Path(log_file).expanduser().resolve() if log_file else None
    path = explicit_file or create_log_path(task, log_name, log_dir)
    log_dir = path.parent
    log_dir.mkdir(parents=True, exist_ok=True)
    log_context = path.open("ab", buffering=0)
    with log_context as log:
        env = dict(os.environ if environment is None else environment,
                   LOG_DIR=str(log_dir), LOG_FILE=log.name, LOG_MODE=mode)
        print(f"LOG_MODE={mode} LOG_FILE={log.name}", flush=True)
        report = TeeText(log)
        with contextlib.redirect_stdout(report):
            print(f"===== {datetime.now().astimezone().isoformat()} =====")
            try:
                collect_environment(mode, source_dir, env, layout)
            except Exception as error:
                print(f"WARNING: 环境采集失败：{error}")
            print_command(command, layout)
            if dry_run:
                print("\nDRY_RUN: 未启动服务")
                print(f"EXIT_CODE=0 FINISHED_AT={datetime.now().astimezone().isoformat()}")
            report.flush()
        if dry_run:
            return 0

        try:
            process = subprocess.Popen(
                command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                env=env, start_new_session=True,
            )
        except OSError as error:
            code = 127 if isinstance(error, FileNotFoundError) else 126
            with contextlib.redirect_stdout(report):
                print(f"ERROR: 无法启动命令：{error}")
                print(f"EXIT_CODE={code} FINISHED_AT={datetime.now().astimezone().isoformat()}")
                report.flush()
            return code
        previous_handlers = {}

        def forward_signal(signum, frame):
            try:
                os.killpg(process.pid, signum)
            except ProcessLookupError:
                pass

        try:
            for signum in (signal.SIGINT, signal.SIGTERM):
                previous_handlers[signum] = signal.signal(signum, forward_signal)
            with process.stdout:
                while True:
                    data = os.read(process.stdout.fileno(), 65536)
                    if not data:
                        break
                    log.write(data)
                    sys.stdout.buffer.write(data)
                    sys.stdout.buffer.flush()
            code = process.wait()
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGTERM)
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, signal.SIGKILL)
                    process.wait()
            for signum, handler in previous_handlers.items():
                signal.signal(signum, handler)
        code = code if code >= 0 else 128 - code
        with contextlib.redirect_stdout(report):
            print(f"\nEXIT_CODE={code} FINISHED_AT={datetime.now().astimezone().isoformat()}")
            report.flush()
        return code


def main():
    launch_script = os.environ.get("LOG_LAUNCH_SCRIPT")
    launcher = Path(launch_script).resolve() if launch_script else None
    task = launcher.parent.name if launcher else "tools"
    if task == "glm53_int4":
        task = "glm53_int4_ifb" if launcher.stem.startswith("launch_ifb") else "glm53_int4_pd"
    elif task == "glm53_flash_fp8":
        task = "glm53_flash_fp8_pd"
    elif task == "router":
        task = "route"
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--images", action="store_true", help="记录镜像环境，不查询 Git；运行环境由调用方设置")
    modes.add_argument("--source", action="store_true", help="记录当前导入的 SGLang 源码 Git 信息（默认）；运行环境由调用方设置")
    destination = parser.add_mutually_exclusive_group()
    destination.add_argument("--log-dir", "--temp",
                             help="覆盖日志目录；默认 codex-output/MMDD/任务名/")
    destination.add_argument("--log-file", help="指定日志文件，追加写入")
    parser.add_argument("--task", default=task, help="任务名，默认由启动脚本所在目录推导")
    parser.add_argument("--log-name", default=launcher.stem if launcher else "run", help="日志名，默认启动脚本名")
    parser.add_argument("--collect-env", action="store_true", help="仅输出当前环境，不启动命令或创建日志")
    parser.add_argument("--dry-run", action="store_true", help="只记录环境和命令，不执行服务")
    parser.add_argument("command", nargs=argparse.REMAINDER, help="-- 后填写要执行的命令")
    args = parser.parse_args()
    command = args.command
    if command[:1] == ["--"]:
        command = command[1:]
    mode = "images" if args.images else "source"
    try:
        environment = dict(os.environ)
        # 入口自动传递自身路径，用户无需指定展示参数。
        layout = read_layout(environment.get("LOG_LAUNCH_SCRIPT"))
    except (OSError, ValueError) as error:
        parser.error(f"配置错误：{error}")
    if args.collect_env:
        if command or args.dry_run:
            parser.error("--collect-env 不能同时指定命令或 --dry-run")
        collect_environment(mode, "", environment, layout)
        return 0
    if not command:
        parser.error("请在 -- 后指定要执行的命令")
    try:
        return run_logged(command, args.log_dir, mode, "", environment, layout, args.dry_run, args.log_file,
                          args.task, args.log_name)
    except OSError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
