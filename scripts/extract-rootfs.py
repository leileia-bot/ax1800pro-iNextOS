#!/usr/bin/env python3
"""从 iNextOS ARM64 raw 镜像里按 GPT 名称提取 rootfs 分区。"""
import struct
import sys

src, dst, partname = sys.argv[1], sys.argv[2], (sys.argv[3] if len(sys.argv) > 3 else "rootfs")
CHUNK = 4 * 1024 * 1024

with open(src, "rb") as f:
    f.seek(512)
    hdr = f.read(92)
    if hdr[:8] != b"EFI PART":
        raise SystemExit("不是 GPT 镜像")
    ent_lba = struct.unpack("<Q", hdr[72:80])[0]
    num, entsz = struct.unpack("<II", hdr[80:88])
    f.seek(ent_lba * 512)
    for _ in range(num):
        e = f.read(entsz)
        if len(e) < 128 or e[:16] == b"\0" * 16:
            continue
        first, last = struct.unpack("<QQ", e[32:48])
        name = e[56:128].decode("utf-16le").rstrip("\0")
        if name != partname:
            continue
        start, length = first * 512, (last - first + 1) * 512
        print(f"partition {name}: start={start} size={length} ({length/1048576:.1f} MiB)")
        f.seek(start)
        left = length
        with open(dst, "wb") as out:
            while left:
                buf = f.read(min(CHUNK, left))
                if not buf:
                    raise SystemExit("读取 rootfs 分区时提前结束")
                out.write(buf)
                left -= len(buf)
        break
    else:
        raise SystemExit(f"找不到分区 {partname}")