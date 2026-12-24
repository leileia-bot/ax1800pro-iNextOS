#!/usr/bin/env python3
"""在 iNextOS 中直接改写主/备 BOOTCONFIG，把启动槽切到 A(0) 或 B(1)。

用法（在 iNextOS 上执行，不会自动重启）：
    python3 switch-bootslot-inextos.py 1   # 切回槽 B（过渡固件）
    python3 switch-bootslot-inextos.py 0   # 切回槽 A（iNextOS）
"""
import os
import struct
import sys

MAIN_DEV = "/dev/mmcblk0p2"
BACKUP_DEV = "/dev/mmcblk0p3"
SIZE = 336
MAGIC_START = 0xA3A2A1A0
MAGIC_START_TRYMODE = 0xA3A2A1A1
MAGIC_END = 0xB3B2B1B0
ENTRIES_OFFSET = 12
ENTRY_SIZE = 20
ENTRY_MAX = 16
TARGETS = {"0:HLOS", "rootfs", "0:WIFIFW"}


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in ("0", "1"):
        raise SystemExit("usage: switch-bootslot-inextos.py <0|1>")
    slot = int(sys.argv[1])

    blob = None
    for dev in (MAIN_DEV, BACKUP_DEV):
        with open(dev, "rb") as f:
            data = bytearray(f.read(SIZE))
        magic = struct.unpack_from("<I", data, 0)[0]
        endmagic = struct.unpack_from("<I", data, SIZE - 4)[0]
        num = struct.unpack_from("<I", data, 8)[0]
        if (magic in (MAGIC_START, MAGIC_START_TRYMODE)
                and endmagic == MAGIC_END and num <= ENTRY_MAX):
            blob = data
            print("using", dev)
            break

    if blob is None:
        raise SystemExit("valid BOOTCONFIG not found")

    matched = 0
    for i in range(ENTRY_MAX):
        off = ENTRIES_OFFSET + i * ENTRY_SIZE
        name = bytes(blob[off:off + 16]).split(b"\0", 1)[0].decode("ascii", "ignore")
        if name in TARGETS:
            struct.pack_into("<I", blob, off + 16, slot)
            matched += 1
            print("set", name, "primaryboot=%d" % slot)

    if matched != 3:
        raise SystemExit("unexpected matched count: %d" % matched)

    for dev in (MAIN_DEV, BACKUP_DEV):
        with open(dev, "r+b") as f:
            f.seek(0)
            f.write(blob)
            f.flush()
            os.fsync(f.fileno())

    os.sync()
    print("bootslot=%d written, matched=%d, main=%s, backup=%s" % (
        slot, matched, MAIN_DEV, BACKUP_DEV))


if __name__ == "__main__":
    main()
