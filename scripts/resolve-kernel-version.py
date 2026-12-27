#!/usr/bin/env python3
"""解析 kernel.org 最新 longterm 6.18.x 内核版本、下载地址与 sha256。"""
import json
import os
import re
import sys
import time
import urllib.request

SERIES = os.environ.get("KERNEL_SERIES", "6.18").strip()
MAJOR = SERIES.split(".", 1)[0]
RELEASES_URL = "https://www.kernel.org/releases.json"
SUMS_URL = f"https://cdn.kernel.org/pub/linux/kernel/v{MAJOR}.x/sha256sums.asc"
UA = {"User-Agent": "ax1800pro-kernel-resolver/1.0"}


def fetch(url: str) -> str:
    last = None
    for attempt in range(1, 6):
        try:
            req = urllib.request.Request(url, headers=UA)
            with urllib.request.urlopen(req, timeout=45) as resp:
                return resp.read().decode("utf-8", errors="replace")
        except Exception as exc:  # noqa: BLE001
            last = exc
            print(f"retry {attempt}/5 {url}: {exc}", file=sys.stderr)
            time.sleep(5)
    raise SystemExit(f"ERROR: 下载失败 {url}: {last}")


def ver_key(version: str):
    return tuple(int(x) for x in version.split("."))


releases = json.loads(fetch(RELEASES_URL)).get("releases", [])
candidates = []
for rel in releases:
    v = str(rel.get("version", "")).strip()
    if v.startswith(SERIES + ".") and not rel.get("iseol", False):
        try:
            ver_key(v)
        except ValueError:
            continue
        candidates.append(rel)
if not candidates:
    raise SystemExit(f"ERROR: kernel.org releases.json 中没有可用的 {SERIES}.x 版本")
latest = max(candidates, key=lambda r: ver_key(str(r["version"])))
version = str(latest["version"]).strip()
url = str(latest.get("source") or f"https://cdn.kernel.org/pub/linux/kernel/v{MAJOR}.x/linux-{version}.tar.xz")

sums = fetch(SUMS_URL)
m = re.search(rf"^([0-9a-fA-F]{{64}})\s+linux-{re.escape(version)}\.tar\.xz\s*$", sums, re.M)
if not m:
    raise SystemExit(f"ERROR: kernel.org sha256sums.asc 中未找到 linux-{version}.tar.xz")
sha256 = m.group(1).lower()

print(f"KERNEL_VERSION={version}")
print(f"KERNEL_URL={url}")
print(f"KERNEL_SHA256={sha256}")
