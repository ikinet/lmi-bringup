#!/usr/bin/env python3
"""把 MBKP 容器内核重新封装成 lmi 可刷的 boot.img。

用法:
    repack-mbkp-boot.py <容器内核文件> <输出 boot.img> [--template 参考boot.img] [--total 128M]

- 从 template 里沿用 ramdisk / dtb / cmdline / header 其它字段（默认用 2026-11-13 的
  linux-default-root 镜像，其 ramdisk 与 dtb 与原厂 crDroid 完全一致）
- kernel 段 = gzip(容器内核)
- 输出补齐到 --total 字节（全零），目的是覆盖分区末尾的 AVB footer
  （原厂 footer 在 0x7FFFFC0，指向 0x263E000 的 vbmeta；不抹掉会被 ABL 判成坏镜像）
"""
import argparse
import gzip
import os
import struct
import sys

DEFAULT_TEMPLATE = "/home/jin/lmi/images/dualboot/boot-lmi-linux-default-root-20261113.img"
PAGE = 4096


def align(n, p=PAGE):
    return (n + p - 1) // p * p


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("kernel")
    ap.add_argument("output")
    ap.add_argument("--template", default=DEFAULT_TEMPLATE)
    ap.add_argument("--total", default="128M")
    ap.add_argument("--gz", default=None, help="已 gzip 好的内核，跳过压缩")
    ap.add_argument("--append", default=None,
                    help="追加到 template cmdline 末尾（测试用，如 mhi.fw_load_skip=1）")
    a = ap.parse_args()

    total = a.total
    if total.endswith("M"):
        total = int(total[:-1]) * 1024 * 1024
    elif total.endswith("K"):
        total = int(total[:-1]) * 1024
    else:
        total = int(total)

    tpl = open(a.template, "rb").read(4096)
    assert tpl[:8] == b"ANDROID!", "template 不是 ANDROID! boot image"
    ks, ka, rs, ra, ss, sa, ta, ps = struct.unpack_from("<8I", tpl, 8)
    hv = struct.unpack_from("<I", tpl, 40)[0]
    assert ps == PAGE and hv == 2, f"只支持 page=4096 header v2 (got page={ps} hv={hv})"
    rds, rdt, hs, ds, da = struct.unpack_from("<IQIIQ", tpl, 1632)

    t = open(a.template, "rb").read()
    off = PAGE
    rd = t[off + align(ks): off + align(ks) + rs]
    off_dtb = PAGE + align(ks) + align(rs) + align(ss)
    dtb = t[off_dtb: off_dtb + ds]
    assert len(rd) == rs and len(dtb) == ds, "template 截取失败"

    if a.gz:
        kgz = open(a.gz, "rb").read()
    else:
        raw = open(a.kernel, "rb").read()
        kgz = gzip.compress(raw, 9, mtime=0)
    print(f"kernel: {len(kgz)} B (gzip), ramdisk: {rs}, dtb: {ds}")

    hdr = bytearray(PAGE)
    hdr[:1660] = tpl[:1660]

    if a.append:
        cl = hdr[64:576].split(b"\x00", 1)[0]
        new = cl + b" " + a.append.encode()
        if len(new) > 511:
            sys.exit(f"cmdline 超过 511 字节: {len(new)}")
        hdr[64:576] = new.ljust(512, b"\x00")
        print(f"cmdline: {new.decode()}")
    struct.pack_into("<I", hdr, 8, len(kgz))       # kernel_size
    struct.pack_into("<I", hdr, 16, rs)            # ramdisk_size
    struct.pack_into("<I", hdr, 1648, ds)          # dtb_size

    out = bytearray()
    out += hdr
    out += kgz
    out += b"\0" * (align(len(kgz)) - len(kgz))
    out += rd
    out += b"\0" * (align(rs) - rs)
    out += b"\0" * align(ss)
    out += dtb
    out += b"\0" * (align(ds) - ds)

    if len(out) > total:
        sys.exit(f"错误: 组装后 {len(out)} 超过分区 {total}")
    out += b"\0" * (total - len(out))

    with open(a.output, "wb") as f:
        f.write(out)
    print(f"写入 {a.output}: {len(out)} B ({len(out)/1048576:.1f} MiB)")
    print(f"  kernel_size={len(kgz)}  ramdisk={rs}  dtb={ds}")
    print(f"  尾部全零 {total - (PAGE + align(len(kgz)) + align(rs) + align(ds))} B (抹掉 AVB footer)")


if __name__ == "__main__":
    main()
