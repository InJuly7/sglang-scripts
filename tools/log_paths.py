#!/usr/bin/env python3
"""统一任务日志路径：codex-output/MMDD/task/name_HHMMSS.log。"""

import argparse
from datetime import datetime
from pathlib import Path
import re


PROJECT_DIR = Path(__file__).resolve().parent.parent


def task_directory(task, now=None):
    if not re.fullmatch(r"[A-Za-z0-9_.-]+", task) or task in {".", ".."}:
        raise ValueError(f"无效任务名：{task}")
    return PROJECT_DIR / "codex-output" / (now or datetime.now()).strftime("%m%d") / task


def create_log_path(task, name, directory=None, now=None):
    """原子预留文件；同秒重名时在日志名后加序号，保留时间后缀。"""
    now = now or datetime.now()
    directory = Path(directory).expanduser().resolve() if directory is not None else task_directory(task, now)
    directory.mkdir(parents=True, exist_ok=True)
    name = re.sub(r"[^A-Za-z0-9_.-]+", "_", name)
    if not name or name in {".", ".."}:
        raise ValueError("日志名不能为空")
    index = 1
    while True:
        suffix = "" if index == 1 else f"_{index}"
        path = directory / f"{name}{suffix}_{now:%H%M%S}.log"
        try:
            with path.open("xb"):
                pass
            return path
        except FileExistsError:
            index += 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--task", required=True)
    parser.add_argument("--name", help="指定日志名并预留文件；省略则仅输出任务目录")
    parser.add_argument("--directory", help="覆盖日志目录")
    args = parser.parse_args()
    if args.name:
        print(create_log_path(args.task, args.name, args.directory))
    else:
        print(Path(args.directory).expanduser().resolve() if args.directory else task_directory(args.task))


if __name__ == "__main__":
    main()
