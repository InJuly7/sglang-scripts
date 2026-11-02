#!/usr/bin/env python3
"""检测 Linux 默认网卡、IPv4 地址和活动 IB/RoCE 设备，输出配置或携带配置执行命令。"""

import argparse
import fcntl
import json
import os
from pathlib import Path
import re
import shlex
import socket
import struct
import subprocess
import sys


def default_interface():
    interfaces = set()
    for line in Path("/proc/net/route").read_text().splitlines()[1:]:
        fields = line.split()
        if len(fields) >= 8 and fields[1] == fields[7] == "00000000":
            if int(fields[3], 16) & 1:  # 只使用已启用的路由。
                interfaces.add(fields[0])
    if len(interfaces) != 1:
        raise ValueError("未找到唯一的 IPv4 默认路由网卡，请用 --socket-ifname 指定")
    return interfaces.pop()


def interface_ip(interface):
    name = interface.encode()
    if not name or len(name) >= 16:
        raise ValueError("网卡名称长度必须在 1..15 字节范围内")
    # Linux SIOCGIFADDR：直接读取网卡 IPv4 地址，无需 ifconfig。
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        address = fcntl.ioctl(sock.fileno(), 0x8915, struct.pack("256s", name))
    return socket.inet_ntoa(address[20:24])


def active_ib_devices(output):
    """返回至少有一个 Active/LinkUp 端口的 CA，兼容 IB 和 RoCE。"""
    devices = []
    device = None
    state = physical_state = None

    def collect_port():
        if device and state == "Active" and physical_state == "LinkUp":
            if device not in devices:
                devices.append(device)

    for line in output.splitlines():
        line = line.strip()
        match = re.fullmatch(r"CA '([^']+)'", line)
        if match:
            collect_port()
            device = match.group(1)
            state = physical_state = None
        elif re.fullmatch(r"Port \d+:", line):
            collect_port()
            state = physical_state = None
        elif line.startswith("State:"):
            state = line.partition(":")[2].strip()
        elif line.startswith("Physical state:"):
            physical_state = line.partition(":")[2].strip()
    collect_port()
    return ",".join(devices)


def detect_ib_devices():
    try:
        result = subprocess.run(
            ["ibstat"], capture_output=True, text=True, check=True, timeout=10,
            env=dict(os.environ, LC_ALL="C"),
        )
    except FileNotFoundError:
        raise ValueError("未找到 ibstat，请安装该命令后重试") from None
    except subprocess.CalledProcessError as error:
        raise ValueError(f"ibstat 执行失败：{error.stderr.strip()}") from None
    except subprocess.TimeoutExpired:
        raise ValueError("ibstat 执行超时（10 秒）") from None
    devices = active_ib_devices(result.stdout)
    if not devices:
        raise ValueError("ibstat 未检测到 Active 且 LinkUp 的设备端口")
    return devices


def configure_network(args):
    interface = args.interface or default_interface()
    local_ip = args.local_ip or interface_ip(interface)
    return {
        "LOCAL_IP": local_ip,
        "SOCKET_IFNAME": interface,
        "IB_DEVICES": args.ib_devices or detect_ib_devices(),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--socket-ifname", dest="interface",
                        help="指定 socket 网卡，省略时自动检测 IPv4 默认路由网卡")
    parser.add_argument("--local-ip", help="指定本机 IP，省略时读取所选网卡的 IPv4 地址")
    parser.add_argument("--ib-devices", help="指定逗号分隔的 IB 设备，省略时通过 ibstat 检测")
    parser.add_argument("--format", choices=("shell", "json"), help="只输出配置，默认 shell")
    parser.add_argument("command", nargs=argparse.REMAINDER, help="-- 后填写要执行的命令")
    args = parser.parse_args()
    command = args.command
    if command[:1] == ["--"]:
        command = command[1:]
    if args.format and command:
        parser.error("--format 不能同时指定命令")
    try:
        environment = configure_network(args)
        if command:
            os.execvpe(command[0], command, dict(os.environ, **environment))
        elif args.format == "json":
            print(json.dumps(environment, ensure_ascii=False, indent=2))
        else:
            for name, value in environment.items():
                print(f"export {name}={shlex.quote(value)}")
        return 0
    except (OSError, ValueError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
