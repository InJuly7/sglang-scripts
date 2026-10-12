#!/usr/bin/env python3
"""检测 Linux IPv4 通信网络，输出配置或携带配置执行任意命令。"""

import argparse
import fcntl
import ipaddress
import json
import os
from pathlib import Path
import re
import shlex
import socket
import struct
import sys


def nonnegative_rank(value):
    if not re.fullmatch(r"0|[1-9][0-9]*", value):
        raise argparse.ArgumentTypeError("rank 必须是非负整数")
    return value


def port_number(value):
    try:
        port = int(value)
    except ValueError:
        raise argparse.ArgumentTypeError("端口必须是整数") from None
    if not 1 <= port <= 65535:
        raise argparse.ArgumentTypeError("端口必须在 1..65535 范围内")
    return str(port)


def default_interface():
    interfaces = set()
    for line in Path("/proc/net/route").read_text().splitlines()[1:]:
        fields = line.split()
        if len(fields) >= 8 and fields[1] == fields[7] == "00000000":
            if int(fields[3], 16) & 1:  # 只使用已启用的路由。
                interfaces.add(fields[0])
    if len(interfaces) != 1:
        raise ValueError("未找到唯一的 IPv4 默认路由网卡，请用 --interface 指定")
    return interfaces.pop()


def interface_ip(interface):
    name = interface.encode()
    if not name or len(name) >= 16:
        raise ValueError("网卡名称长度必须在 1..15 字节范围内")
    # Linux SIOCGIFADDR：直接读取网卡 IPv4 地址，无需 ifconfig。
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        address = fcntl.ioctl(sock.fileno(), 0x8915, struct.pack("256s", name))
    return socket.inet_ntoa(address[20:24])


def configure_network(args):
    if args.rank != "0" and not args.master:
        raise ValueError("非零 rank 必须提供 --master 主节点 IP")
    master = str(ipaddress.IPv4Address(args.master)) if args.master else None
    interface = args.interface or default_interface()
    local_ip = interface_ip(interface)
    if args.rank == "0":
        if master and master != local_ip:
            raise ValueError(f"rank 0 的主节点 IP 必须是本机 IP：{local_ip}")
        master = local_ip
    return {
        "LOCAL_IP": local_ip,
        "NODE_RANK": args.rank,
        "MASTER_IP": master,
        "PORT": args.port,
        "DIST_PORT": args.dist_port,
        "SOCKET_IFNAME": interface,
        "NCCL_SOCKET_IFNAME": interface,
        "GLOO_SOCKET_IFNAME": interface,
        "IB_DEVICES": args.ib_devices,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-r", "--rank", required=True, type=nonnegative_rank)
    parser.add_argument("--master")
    parser.add_argument("--interface", help="默认自动检测 IPv4 默认路由网卡")
    parser.add_argument("--port", default="30032", type=port_number)
    parser.add_argument("--dist-port", default="5000", type=port_number)
    parser.add_argument("--ib-devices", default=",".join(f"mlx5_{i}" for i in range(8)))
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
