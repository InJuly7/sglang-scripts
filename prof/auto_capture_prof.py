#!/usr/bin/env python3
"""固定 step 或 Prefill/Decode 吞吐稳定后, 调用对应服务 /start_profile.

固定 step:
  python3 prof/auto_capture_prof.py --start-step 1000
日志监测 (先启动本脚本, 再启动压测):
  python3 prof/auto_capture_prof.py --decode-log /path/to/decode.log --bs-pre-rank 4
Prefill 日志监测:
  python3 prof/auto_capture_prof.py --prefill-log /path/to/prefill.log --new-seq 7 --chunked-prefill-size 32768

只使用标准库. output-dir 为服务端路径. 成功提交不等于 trace 已保存.
"""

from __future__ import annotations

import argparse
from collections import deque
from dataclasses import dataclass
from datetime import datetime
import json
import logging
import math
import os
from pathlib import Path
import re
import statistics
import sys
import time
from typing import Iterator
import urllib.error
import urllib.request

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from log_paths import create_log_path, task_directory


LOGGER = logging.getLogger("auto_capture_prof")
ANSI_ESCAPE = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
RANK = re.compile(r"\b(?:ATTN_CP|MOE_DP|DP|TP|EP|PP)\d+\b")
RUNNING = re.compile(r"#running-req:\s*(\d+)")
THROUGHPUT = re.compile(r"gen throughput\s*\(token/s\):\s*([^,\s]+)")
DECODE_BATCH = re.compile(r"\bDecode batch(?:\s*\[\d+\])?,")
PREFILL_BATCH = re.compile(r"\bPrefill batch(?:\s*\[\d+\])?,")
NEW_SEQ = re.compile(r"#new-seq:\s*(\d+)")
NEW_TOKEN = re.compile(r"#new-token:\s*(\d+)")
INPUT_THROUGHPUT = re.compile(r"input throughput\s*\(token/s\):\s*([^,\s]+)")


@dataclass(frozen=True)
class DecodeSample:
    rank: str
    running: int | None
    throughput: float | None


@dataclass(frozen=True)
class PrefillSample:
    rank: str
    new_seq: int | None
    new_tokens: int | None
    throughput: float | None


def parse_decode_line(line: str) -> DecodeSample | None:
    line = ANSI_ESCAPE.sub("", line)
    batch = DECODE_BATCH.search(line)
    if batch is None:
        return None
    # rank 只从日志前缀读取, 避免匹配消息正文中的其他内容.
    prefix = line[:batch.start()]
    rank = " ".join(RANK.findall(prefix)) or "unranked"
    running = RUNNING.search(line)
    throughput = THROUGHPUT.search(line)
    try:
        value = float(throughput.group(1)) if throughput else None
    except ValueError:
        value = None
    if value is not None and (not math.isfinite(value) or value <= 0):
        value = None
    return DecodeSample(rank, int(running.group(1)) if running else None, value)


def parse_prefill_line(line: str) -> PrefillSample | None:
    line = ANSI_ESCAPE.sub("", line)
    batch = PREFILL_BATCH.search(line)
    if batch is None:
        return None
    rank = " ".join(RANK.findall(line[:batch.start()])) or "unranked"
    new_seq = NEW_SEQ.search(line)
    new_tokens = NEW_TOKEN.search(line)
    throughput = INPUT_THROUGHPUT.search(line)
    try:
        value = float(throughput.group(1)) if throughput else None
    except ValueError:
        value = None
    if value is not None and (not math.isfinite(value) or value <= 0):
        value = None
    return PrefillSample(rank, int(new_seq.group(1)) if new_seq else None, int(new_tokens.group(1)) if new_tokens else None, value)


class StabilityMonitor:
    """固定 rank 0 的滑动窗口, batch 条件不匹配或采样间隔过大时重置."""

    def __init__(self, bs: int, samples: int, tolerance: float, max_gap: float, chunked_prefill_size: int | None = None):
        self.bs = bs
        self.chunked_prefill_size = chunked_prefill_size
        self.samples = samples
        self.tolerance = tolerance
        self.max_gap = max_gap
        self.values: deque[float] = deque(maxlen=samples)
        self.last_sample_time: float | None = None

    def reset(self) -> None:
        self.values.clear()
        self.last_sample_time = None

    def update(self, sample: DecodeSample | PrefillSample, now: float) -> bool:
        # 固定使用所有并行坐标均为 0 的日志. 单 rank 服务没有标签时也可处理.
        if any(int(rank) != 0 for rank in re.findall(r"\d+", sample.rank)):
            return False
        if self.last_sample_time is not None and now - self.last_sample_time > self.max_gap:
            LOGGER.info("采样间隔超过 %.1f 秒, 重置稳定窗口", self.max_gap)
            self.reset()
        self.last_sample_time = now
        if isinstance(sample, PrefillSample):
            matches = sample.new_seq == self.bs and sample.new_tokens == self.chunked_prefill_size
            batch_info = f"new-seq={sample.new_seq}, new-token={sample.new_tokens}"
        else:
            matches = sample.running == self.bs
            batch_info = f"running-req={sample.running}"
        if not matches or sample.throughput is None:
            if self.values:
                LOGGER.info("batch 条件不匹配或吞吐无效, 重置稳定窗口: %s, throughput=%s", batch_info, sample.throughput)
            self.values.clear()
            return False
        self.values.append(sample.throughput)
        mean = statistics.fmean(self.values)
        variation = (max(self.values) - min(self.values)) / mean
        LOGGER.info("rank=%s, %s, throughput=%.2f, 样本=%d/%d, 极差/均值=%.2f%%", sample.rank, batch_info, sample.throughput, len(self.values), self.samples, variation * 100)
        return len(self.values) == self.samples and variation <= self.tolerance


def follow_log(path: Path, poll_interval: float, wait_timeout: float) -> Iterator[str | None]:
    """只读取启动后的完整新行, 轮转或截断时发送 None 重置窗口."""
    deadline = time.monotonic() + wait_timeout if wait_timeout else None
    stream = path.open("rb")
    try:
        stream.seek(0, 2)
        end = stream.tell()
        discard_partial = False
        if end:
            stream.seek(end - 1)
            discard_partial = stream.read(1) != b"\n"
        pending = b""
        while True:
            if deadline is not None and time.monotonic() >= deadline:
                raise TimeoutError(f"等待吞吐稳定超时: {wait_timeout:g} 秒")
            try:
                stat = path.stat()
            except FileNotFoundError:
                time.sleep(poll_interval)
                continue
            current = os.fstat(stream.fileno())
            if (stat.st_dev, stat.st_ino) != (current.st_dev, current.st_ino):
                try:
                    replacement = path.open("rb")
                except FileNotFoundError:
                    time.sleep(poll_interval)
                    continue
                stream.close()
                stream = replacement
                pending = b""
                discard_partial = False
                LOGGER.info("日志发生轮转, 重置稳定窗口")
                yield None
            elif stat.st_size < stream.tell():
                stream.seek(0)
                pending = b""
                discard_partial = False
                LOGGER.info("日志被截断, 重置稳定窗口")
                yield None
            part = stream.readline()
            if not part:
                time.sleep(poll_interval)
                continue
            pending += part
            if len(pending) > 1024 * 1024:
                raise ValueError("日志单行超过 1 MiB, 请检查日志格式")
            if not pending.endswith(b"\n"):
                continue
            line = pending.decode("utf-8", errors="replace")
            pending = b""
            if discard_partial:
                discard_partial = False
                continue
            yield line
    finally:
        stream.close()


def wait_for_stability(args: argparse.Namespace) -> None:
    if args.stage == "prefill":
        log_path = args.prefill_log
        target_bs = args.new_seq
        parse_line = parse_prefill_line
        LOGGER.info("Prefill 目标: new-seq=%d, new-token=%d", target_bs, args.chunked_prefill_size)
    else:
        log_path = args.decode_log
        target_bs = args.bs_pre_rank
        parse_line = parse_decode_line
        LOGGER.info("Decode 目标 BS/rank=%d", target_bs)
    monitor = StabilityMonitor(target_bs, args.stable_samples, args.throughput_tolerance, args.max_sample_gap, args.chunked_prefill_size)
    LOGGER.info("从日志末尾监测 rank 0: %s", log_path)
    for line in follow_log(log_path, args.poll_interval, args.wait_timeout):
        if line is None:
            monitor.reset()
            continue
        sample = parse_line(line)
        if sample is not None and monitor.update(sample, time.monotonic()):
            LOGGER.info("吞吐满足稳定条件, 触发一次 prof 采集")
            return


def build_payload(args: argparse.Namespace) -> dict:
    return {
        "output_dir": str(args.output_dir.expanduser()),
        "profile_id": args.profile_id or f"{args.stage}_{args.mode}_bs{(args.new_seq if args.stage == 'prefill' else args.bs_pre_rank) or 'na'}_{datetime.now():%Y%m%d_%H%M%S_%f}",
        # 1 在当前服务已运行时表示从下一次 forward 开始.
        "start_step": args.start_step if args.mode == "step" else 1,
        "num_steps": args.num_steps,
        "activities": args.activities,
    }


def start_profile(args: argparse.Namespace) -> None:
    url = f"http://{args.server_host}:{args.server_port}/start_profile"
    payload = build_payload(args)
    LOGGER.info("POST %s, 配置: %s", url, json.dumps(payload, ensure_ascii=False))
    headers = {"Content-Type": "application/json"}
    if args.api_key:
        headers["Authorization"] = f"Bearer {args.api_key}"
    request = urllib.request.Request(url, data=json.dumps(payload).encode(), headers=headers, method="POST")
    # 对应 curl --noproxy '*', 不走环境中的 HTTP 代理. 不自动重试, 避免重复触发.
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    try:
        with opener.open(request, timeout=args.request_timeout) as response:
            body = response.read().decode("utf-8", errors="replace")
    except urllib.error.HTTPError as error:
        body = error.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"采集请求失败, HTTP {error.code}: {body}") from error
    try:
        result = json.loads(body)
    except ValueError:
        result = None
    if isinstance(result, dict) and result.get("success") is False:
        raise RuntimeError(f"服务端拒绝采集: {body}")
    LOGGER.info("服务端响应: %s", body.strip())
    LOGGER.info("采集请求已成功提交, trace 是否生成请检查服务端日志及输出目录: %s", payload["output_dir"])


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.ArgumentDefaultsHelpFormatter, allow_abbrev=False)
    parser.add_argument("--mode", choices=("stable", "step"), help="省略时, 提供 start-step 则使用 step, 否则使用 stable")
    parser.add_argument("--stage", choices=("decode", "prefill"), help="采集对象, 提供 prefill-log 时默认 prefill, 否则默认 decode")
    parser.add_argument("--server-host", default="10.41.103.19", help="待采集的 Prefill 或 Decode 服务 IP, 不填 Router 地址")
    parser.add_argument("--server-port", type=int, default=30032)
    parser.add_argument("--start-step", type=int, help="step 模式的服务端绝对 forward 步数, 已经过该步时从下一步开始")
    logs = parser.add_mutually_exclusive_group()
    logs.add_argument("--decode-log", type=Path, help="Decode stable 模式必填, 本机可读取的 Decode 日志文件")
    logs.add_argument("--prefill-log", type=Path, help="Prefill stable 模式必填, 本机可读取的 Prefill 日志文件")
    parser.add_argument("--bs-pre-rank", "--bs-per-rank", dest="bs_pre_rank", type=int, help="Decode stable 模式必填, 每个 rank 的目标 running-req")
    parser.add_argument("--new-seq", type=int, help="Prefill stable 模式必填, 匹配日志 #new-seq 的当前 batch 序列数")
    parser.add_argument("--chunked-prefill-size", type=int, help="Prefill stable 模式必填, 匹配当前 batch 的 new-token; 不修改服务端配置")
    parser.add_argument("--stable-samples", type=int, default=5, help="rank 0 连续满足目标 batch 条件的吞吐样本数")
    parser.add_argument("--throughput-tolerance", type=float, default=0.05, help="稳定窗口的 (最大吞吐-最小吞吐)/平均吞吐 上限, 0.05 为 5%%")
    parser.add_argument("--max-sample-gap", type=float, default=10, help="同一 rank 两条样本的最大间隔秒数, 超过则重置窗口")
    parser.add_argument("--poll-interval", type=float, default=0.2)
    parser.add_argument("--wait-timeout", type=float, default=600, help="等待稳定的超时秒数, 0 为一直等待")
    parser.add_argument("--num-steps", type=int, help="采集 forward 步数, Prefill 默认 5, Decode 默认 10, 服务端到达目标后自动停止")
    parser.add_argument("--activities", nargs="+", choices=("CPU", "GPU"), default=["CPU", "GPU"])
    parser.add_argument("--output-dir", type=Path, default=task_directory("prof"), help="trace 保存目录, 为服务端路径; 远程服务需填写服务端实际路径")
    parser.add_argument("--profile-id", help="本次采集名称, 默认自动生成")
    parser.add_argument("--api-key", help="服务端配置了 API 认证时填写")
    parser.add_argument("--request-timeout", type=float, default=1800, help="采集 HTTP 请求超时秒数")
    parser.add_argument("--log-dir", type=Path, help="脚本日志目录, 默认 codex-output/MMDD/prof/")
    return parser


def validate_args(args: argparse.Namespace) -> None:
    args.mode = args.mode or ("step" if args.start_step is not None else "stable")
    args.stage = args.stage or ("prefill" if args.prefill_log is not None else "decode")
    if args.num_steps is None:
        args.num_steps = 5 if args.stage == "prefill" else 10
    if args.stage == "prefill" and args.decode_log is not None:
        raise ValueError("Prefill 采集不能使用 decode-log, 请提供 prefill-log")
    if args.stage == "decode" and args.prefill_log is not None:
        raise ValueError("Decode 采集不能使用 prefill-log, 请提供 decode-log")
    if not args.server_host.strip() or not 1 <= args.server_port <= 65535:
        raise ValueError("需要有效的 server-host 和 server-port")
    for name in ("poll_interval", "max_sample_gap", "request_timeout"):
        value = getattr(args, name)
        if not math.isfinite(value) or value <= 0:
            raise ValueError(f"{name.replace('_', '-')} 必须为有限正数")
    if not math.isfinite(args.wait_timeout) or args.wait_timeout < 0:
        raise ValueError("wait-timeout 必须为有限非负数")
    if args.num_steps <= 0 or args.stable_samples < 2:
        raise ValueError("num-steps 必须为正整数, stable-samples 至少为 2")
    if not math.isfinite(args.throughput_tolerance) or not 0 <= args.throughput_tolerance < 1:
        raise ValueError("throughput-tolerance 必须在 [0, 1) 范围内")
    if args.mode == "step":
        if args.start_step is None or args.start_step < 1:
            raise ValueError("step 模式需要提供正整数 --start-step")
    else:
        if args.start_step is not None:
            raise ValueError("stable 模式不设置 start-step, 稳定后从下一步采集")
        if args.stage == "prefill":
            if args.new_seq is None or args.new_seq <= 0:
                raise ValueError("Prefill stable 模式需要提供正整数 --new-seq")
            if args.chunked_prefill_size is None or args.chunked_prefill_size <= 0:
                raise ValueError("Prefill stable 模式需要提供正整数 --chunked-prefill-size")
            log_argument = "prefill_log"
        else:
            if args.bs_pre_rank is None or args.bs_pre_rank <= 0:
                raise ValueError("Decode stable 模式需要提供正整数 --bs-pre-rank")
            log_argument = "decode_log"
        log_path = getattr(args, log_argument)
        if log_path is None:
            raise ValueError(f"stable 模式需要提供 --{log_argument.replace('_', '-')}")
        log_path = log_path.expanduser().resolve()
        if not log_path.is_file():
            raise ValueError(f"日志文件不存在: {log_path}")
        setattr(args, log_argument, log_path)


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()
    try:
        validate_args(args)
    except ValueError as error:
        parser.error(str(error))
    log_file = create_log_path("prof", "auto_capture_prof", args.log_dir)
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s", handlers=[logging.StreamHandler(sys.stdout), logging.FileHandler(log_file, encoding="utf-8")])
    LOGGER.info("采集对象: %s, 模式: %s, 脚本日志: %s", args.stage, args.mode, log_file)
    try:
        if args.mode == "stable":
            wait_for_stability(args)
        start_profile(args)
    except KeyboardInterrupt:
        LOGGER.info("用户终止监测或等待; 如采集请求已发出, 服务端可能仍会继续采集")
        return 130
    except (OSError, ValueError, RuntimeError, urllib.error.URLError) as error:
        LOGGER.error("%s", error)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
