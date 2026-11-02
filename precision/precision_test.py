#!/usr/bin/env python3
"""通过 SGLang PD Router 或 IFB 服务运行 EvalScope 精度测试."""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from log_paths import create_log_path, task_directory


QUICK_QUESTIONS = (
    "9 + 7 等于多少？",
    "用一句话解释什么是二分查找.",
    "Python 中列表和元组的主要区别是什么？",
)
DATASETS = {
    "math500": {"evalscope_name": "math_500", "directory": "MATH-500"},
    "gsm8k": {"evalscope_name": "gsm8k", "directory": "gsm8k"},
    "humaneval": {"evalscope_name": "humaneval", "directory": "humaneval"},
    "gpqa-diamond": {"evalscope_name": "gpqa_diamond", "directory": "gpqa_diamond",},

}


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="通过 SGLang PD Router 或 IFB 服务运行 math500,gsm8k,humaneval 或 gpqa-diamond 精度测试.",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )
    parser.add_argument("--mode", choices=("pd", "ifb"), default="pd", help="服务模式, pd 为 PD 分离模式")
    parser.add_argument("--router-host", default="10.6.12.35", help="Router IP 或主机名")
    parser.add_argument("--router-port", type=int, default=30033, help="Router 服务端口")
    parser.add_argument("--ifb-host", help="IFB IP 或主机名, IFB 模式下必填")
    parser.add_argument("--ifb-port", "--ifb-router", dest="ifb_port", type=int, default=30030, help="IFB 服务端口")
    parser.add_argument("--api-key", default="EMPTY")
    parser.add_argument("--model", default="xxx", help="服务对外提供的模型名")
    parser.add_argument("--dataset", choices=DATASETS, default="math500")
    parser.add_argument("--dataset-root", type=Path, default=Path(__file__).resolve().parents[1] / "dataset", help="数据集根目录, 自动选择对应的数据集子目录")
    parser.add_argument("--dataset-dir", type=Path, help="覆盖所选数据集的本地/下载缓存目录, 默认使用项目 dataset/ 下的对应子目录")
    parser.add_argument("--filter-thinking", action=argparse.BooleanOptionalAction, default=True, help="thinking 模式下删除 </think> 及其之前的思考过程")
    parser.add_argument("--use-cache", help="测试中断时,复用指定的 EvalScope 缓存目录, 继续处理后续题目")
    parser.add_argument("--think", action=argparse.BooleanOptionalAction, default=True)
    parser.add_argument("--thinking-budget", type=int, default=8192)
    parser.add_argument("--temperature", type=float, default=1.0)
    parser.add_argument("--top-p", type=float, default=0.95)
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--max-tokens", type=int, default=16384)
    parser.add_argument(
        "--eval-batch-size", type=int, default=8,
        help="EvalScope API 推理并发数, 同时用于评审并发或指标计算批大小",
    )
    parser.add_argument("--timeout", type=int, default=1800, help="单个 API 请求的超时秒数")
    parser.add_argument("--work-dir", type=Path, default=task_directory("precision"), help="EvalScope 预测结果和评测报告的输出根目录, 默认 codex-output/MMDD/precision/")
    parser.add_argument("--log-dir", type=Path, help="覆盖日志目录；默认 codex-output/MMDD/precision/")
    return parser


def resolve_server(args: argparse.Namespace) -> tuple[str, int]:
    """根据服务模式选择统一的服务地址."""
    if args.mode == "ifb":
        if not args.ifb_host or not args.ifb_host.strip():
            raise ValueError("IFB 模式需要提供 --ifb-host")
        return args.ifb_host, args.ifb_port
    if not args.router_host or not args.router_host.strip():
        raise ValueError("PD 模式需要提供有效的 --router-host")
    return args.router_host, args.router_port


def resolve_dataset_dir(args: argparse.Namespace) -> Path:
    """使用相对脚本位置的固定目录, 不依赖执行命令时的工作目录."""
    return (args.dataset_dir or args.dataset_root / DATASETS[args.dataset]["directory"]).expanduser().resolve()


def has_local_dataset(dataset_dir: Path) -> bool:
    """识别本地原始数据, 不把 EvalScope 缓存或下载中的文件当作数据源."""
    if not dataset_dir.is_dir():
        return False
    # 数据仓库通常将原始文件放在根目录或 data/ 下. EvalScope 自己维护
    # datasets/ 中的缓存完整性, 不将其作为本地 dataset_id 传入.
    for directory in (dataset_dir, dataset_dir / "data"):
        if not directory.is_dir():
            continue
        for path in directory.iterdir():
            if path.is_file() and path.suffix.lower() in {".parquet", ".jsonl", ".csv", ".tsv"}:
                if path.stat().st_size > 0:
                    return True
    return False


def build_command(args: argparse.Namespace) -> list[str]:
    server_ip, server_port = resolve_server(args)
    dataset = DATASETS[args.dataset]
    dataset_config = {}
    dataset_dir = resolve_dataset_dir(args)
    if has_local_dataset(dataset_dir):
        dataset_config["dataset_id"] = str(dataset_dir)
    if args.think and args.filter_thinking:
        dataset_config["filters"] = {"remove_until": "</think>"}
    dataset_args = {dataset["evalscope_name"]: dataset_config}

    extra_body: dict[str, object] = {
        "chat_template_kwargs": {"enable_thinking": args.think}
    }
    if args.think:
        extra_body["chat_template_kwargs"] = {
            "enable_thinking": True,
            "reasoning_effort": "max",
        }
        extra_body["custom_params"] = {"thinking_budget": args.thinking_budget}

    generation_config = {
        "timeout": args.timeout,
        "do_sample": True,
        "temperature": args.temperature,
        "top_p": args.top_p,
        "seed": args.seed,
        "max_tokens": args.max_tokens,
        "stream": True,
        "extra_body": extra_body,
    }
    command = [
        "evalscope", "eval",
        "--model", args.model,
        "--api-url", f"http://{server_ip}:{server_port}/v1",
        "--api-key", args.api_key,
        "--eval-type", "openai_api",
        "--datasets", dataset["evalscope_name"],
        "--dataset-args", json.dumps(dataset_args),
        "--generation-config", json.dumps(generation_config),
        "--eval-batch-size", str(args.eval_batch_size),
        "--dataset-dir", str(dataset_dir),
        "--work-dir", str(args.work_dir.expanduser().resolve()),
    ]
    if args.use_cache:
        command.extend(["--use-cache", args.use_cache])
    return command


def ask_quick_questions(args: argparse.Namespace) -> None:
    """先用 curl 请求几个短问题，方便人工快速检查模型输出."""
    server_ip, server_port = resolve_server(args)
    url = f"http://{server_ip}:{server_port}/v1/chat/completions"
    print(f"\n先通过 curl 检查模型输出({url})：")
    for index, question in enumerate(QUICK_QUESTIONS, start=1):
        payload = {
            "model": args.model,
            "messages": [{"role": "user", "content": question}],
            "temperature": args.temperature,
            "top_p": args.top_p,
            "max_tokens": min(args.max_tokens, 512),
            "stream": False,
            "chat_template_kwargs": {"enable_thinking": args.think},
        }
        if args.think:
            payload["custom_params"] = {"thinking_budget": args.thinking_budget}
        print(f"\n[{index}] 问：{question}", flush=True)
        result = subprocess.run(
            [
                "curl", "--fail-with-body", "--silent", "--show-error",
                "--max-time", str(args.timeout),
                "-H", "Content-Type: application/json",
                "-H", f"Authorization: Bearer {args.api_key}",
                "-d", json.dumps(payload, ensure_ascii=False),
                url,
            ],
            check=True, capture_output=True, text=True,
        )
        try:
            response = json.loads(result.stdout)
            message = response["choices"][0]["message"]
            answer = message.get("content") or message.get("reasoning_content") or "<空输出>"
        except (json.JSONDecodeError, KeyError, IndexError, TypeError, AttributeError):
            answer = result.stdout.strip() or "<空响应>"
        print(f"答：{answer}")


def confirm_dataset_run() -> bool:
    """只接受 yes/no；非交互输入结束时默认不运行数据集."""
    while True:
        try:
            answer = input("\n短问题检查完成，是否继续运行 EvalScope 数据集？[yes/no]: ")
        except EOFError:
            print("\n未收到确认，跳过数据集测试.")
            return False
        answer = answer.strip().lower()
        if answer in {"yes", "y"}:
            return True
        if answer in {"no", "n"}:
            return False
        print("请输入 yes 或 no.")


def validate_args(args: argparse.Namespace) -> None:
    dataset_dir = resolve_dataset_dir(args)
    if dataset_dir.exists() and not dataset_dir.is_dir():
        raise ValueError(f"数据集路径必须是目录: {dataset_dir}")
    _, server_port = resolve_server(args)
    if not 1 <= server_port <= 65535:
        raise ValueError("服务端口必须在 1 到 65535 之间")
    if args.thinking_budget <= 0:
        raise ValueError("thinking-budget 必须是正整数")
    if args.timeout <= 0 or args.max_tokens <= 0:
        raise ValueError("timeout 和 max-tokens 必须是正整数")
    if args.eval_batch_size <= 0:
        raise ValueError("eval-batch-size 必须是正整数")


def run_dataset(args: argparse.Namespace) -> None:
    dataset_dir = resolve_dataset_dir(args)
    dataset_dir.mkdir(parents=True, exist_ok=True)
    command = build_command(args)
    log_file = create_log_path("precision", f"precision_{args.dataset}", args.log_dir)
    server_ip, server_port = resolve_server(args)
    print(f"服务模式: {args.mode}, 服务地址: http://{server_ip}:{server_port}/v1")
    print(f"数据集目录: {dataset_dir}")
    if has_local_dataset(dataset_dir):
        print("使用本地数据集.")
    else:
        print("由 EvalScope 复用目录中的数据集缓存, 缺失时自动下载.")
    print(f"日志文件: {log_file}")
    print(f"评测输出根目录: {args.work_dir.expanduser().resolve()}")
    print("启动命令:", " ".join(command), flush=True)
    with log_file.open("w", encoding="utf-8") as destination:
        destination.write("# 配置\n")
        destination.write(json.dumps(vars(args), default=str, ensure_ascii=False, indent=2, sort_keys=True))
        destination.write("\n\n# command\n" + " ".join(command) + "\n\n")
        process = subprocess.Popen(
            command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, bufsize=1,
        )
        assert process.stdout is not None
        try:
            for line in process.stdout:
                print(line, end="")
                destination.write(line)
                destination.flush()
        except KeyboardInterrupt:
            process.terminate()
            process.wait()
            raise SystemExit(130) from None
    if process.wait() != 0:
        raise subprocess.CalledProcessError(process.returncode, command)


def main() -> None:
    args = build_parser().parse_args()
    try:
        validate_args(args)
        ask_quick_questions(args)
        if confirm_dataset_run():
            run_dataset(args)
        else:
            print("已跳过 EvalScope 数据集测试.")
    except ValueError as error:
        print(f"配置错误: {error}", file=sys.stderr)
        raise SystemExit(2) from error
    except subprocess.CalledProcessError as error:
        print(f"命令执行失败(退出码 {error.returncode})", file=sys.stderr)
        raise SystemExit(error.returncode) from error


if __name__ == "__main__":
    main()
