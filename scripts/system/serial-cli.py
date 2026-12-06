#!/usr/bin/env python3
"""极简串口 CLI（不依赖 pyserial，用 termios 直接操作）。

用法:
  serial-cli.py read [idle_ms] [max_ms]      # 只读，直到空闲
  serial-cli.py cmd "命令" [idle_ms] [max_ms]  # 发命令再读
"""
import os
import select
import sys
import termios
import time

DEV = os.environ.get("SERIAL_DEV", "/dev/ttyACM0")
BAUD = int(os.environ.get("SERIAL_BAUD", "115200"))


def open_port():
    fd = os.open(DEV, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    attrs = termios.tcgetattr(fd)
    iflag, oflag, cflag, lflag, ispeed, ospeed, cc = attrs
    iflag = 0
    oflag = 0
    lflag = 0
    cflag = termios.CS8 | termios.CREAD | termios.CLOCAL
    speed = getattr(termios, f"B{BAUD}")
    cc = list(cc)
    cc[termios.VMIN] = 0
    cc[termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW,
                      [iflag, oflag, cflag, lflag, speed, speed, cc])
    termios.tcflush(fd, termios.TCIOFLUSH)
    return fd


def drain(fd, idle_ms=1200, max_ms=15000):
    buf = b""
    t0 = time.time()
    last = time.time()
    while True:
        if (time.time() - t0) * 1000 > max_ms:
            break
        r, _, _ = select.select([fd], [], [], 0.1)
        if r:
            try:
                chunk = os.read(fd, 65536)
            except BlockingIOError:
                chunk = b""
            if chunk:
                buf += chunk
                last = time.time()
                continue
        if (time.time() - last) * 1000 > idle_ms:
            break
    return buf


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "read"
    fd = open_port()
    try:
        if mode == "cmd":
            cmd = sys.argv[2]
            idle = int(sys.argv[3]) if len(sys.argv) > 3 else 1200
            mx = int(sys.argv[4]) if len(sys.argv) > 4 else 15000
            drain(fd, 300, 500)  # 清掉残留
            os.write(fd, (cmd + "\n").encode())
            out = drain(fd, idle, mx)
        else:
            idle = int(sys.argv[2]) if len(sys.argv) > 2 else 1200
            mx = int(sys.argv[3]) if len(sys.argv) > 3 else 8000
            out = drain(fd, idle, mx)
        sys.stdout.buffer.write(out)
        sys.stdout.flush()
    finally:
        os.close(fd)


if __name__ == "__main__":
    main()
