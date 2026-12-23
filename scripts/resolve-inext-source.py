#!/usr/bin/env python3
"""解析 iNextOS 官网下载页，找到最新的 K50S ARM64 最小固件直链。

官网 /api/content/downloads 中的链接可能是：
  1. 直接文件链接（/api/v1/s/<code>/download/<file>）
  2. 带分享码的文件夹链接（/s/<code>，分享码写在 description/changelog）
文件夹链接需要先调用 /api/v1/s/<code>/list?pwd=<密码> 找 K50S 镜像。

解析结果写入 $GITHUB_ENV 和 $GITHUB_OUTPUT，便于 Actions 后续步骤使用。
不会把带密码的完整下载 URL 打印到日志。
"""
from __future__ import annotations

import datetime as dt
import json
import os
import re
import sys
import urllib.parse
import urllib.request
from typing import Any

API_PAGE = "https://www.inextos.com/api/content/downloads"
USER_AGENT = "ax1800pro-iNextOS-edge-ci/1.0"


def fetch_json(url: str) -> Any:
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.load(resp)


def parse_time(value: str) -> float:
    if not value:
        return 0.0
    try:
        return dt.datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
    except ValueError:
        return 0.0


def parse_password(entry: dict[str, Any]) -> str | None:
    text = "\n".join(
        str(entry.get(k, "")) for k in ("description", "changelog", "name")
    )
    patterns = [
        r"(?:分享码|提取码|密码|password|pwd)\s*[:：=]\s*([A-Za-z0-9_-]+)",
    ]
    for pat in patterns:
        m = re.search(pat, text, flags=re.I)
        if m:
            return m.group(1)
    return None


def resolve_share(entry: dict[str, Any]) -> dict[str, Any] | None:
    url = str(entry.get("fileUrl", "")).strip()
    if not url:
        return None
    if url.lower().split("?")[0].endswith(".img.xz"):
        filename = urllib.parse.unquote(url.split("?")[0].rsplit("/", 1)[-1])
        return {
            "url": url,
            "filename": filename,
            "size": int(entry.get("fileSizeBytes") or 0),
            "modified": str(entry.get("createdAt", "")),
            "entry": entry,
        }

    m = re.search(r"/s/([0-9A-Za-z_-]+)", url)
    if not m:
        return None
    code = m.group(1)
    parsed = urllib.parse.urlsplit(url)
    base = f"{parsed.scheme}://{parsed.netloc}"
    pwd = parse_password(entry)

    query = {}
    if pwd:
        query["pwd"] = pwd
    list_url = f"{base}/api/v1/s/{code}/list"
    if query:
        list_url += "?" + urllib.parse.urlencode(query)
    try:
        payload = fetch_json(list_url)
    except Exception as exc:  # noqa: BLE001
        print(f"[warn] {entry.get('name')}: 读取分享目录失败: {exc}", file=sys.stderr)
        return None
    if payload.get("code") != 200:
        print(
            f"[warn] {entry.get('name')}: 分享目录返回 {payload.get('code')} "
            f"{payload.get('message', '')}（密码: {'有' if pwd else '无'}）",
            file=sys.stderr,
        )
        return None

    data = payload.get("data") or {}
    files = [
        f
        for f in data.get("entries") or []
        if f.get("type") == "file"
        and "k50s" in str(f.get("name", "")).lower()
        and str(f.get("name", "")).lower().endswith(".img.xz")
    ]
    if not files:
        print(f"[warn] {entry.get('name')}: 分享目录中没有 K50S .img.xz", file=sys.stderr)
        return None
    files.sort(
        key=lambda f: (
            parse_time(str(f.get("modifiedAt", ""))),
            int(f.get("size") or 0),
        ),
        reverse=True,
    )
    chosen = files[0]
    filename = str(chosen["name"])
    download_url = (
        f"{base}/api/v1/s/{code}/download/{urllib.parse.quote(filename)}"
        f"?{urllib.parse.urlencode({'pwd': pwd, **({'path': filename} if pwd else {})})}"
        if pwd
        else f"{base}/api/v1/s/{code}/download/{urllib.parse.quote(filename)}"
        f"?{urllib.parse.urlencode({'path': filename})}"
    )
    return {
        "url": download_url,
        "filename": filename,
        "size": int(chosen.get("size") or 0),
        "modified": str(chosen.get("modifiedAt", "")),
        "entry": entry,
    }


def main() -> int:
    payload = fetch_json(API_PAGE)
    entries = payload.get("value") if isinstance(payload, dict) else payload
    if not isinstance(entries, list):
        print("ERROR: 官网下载接口返回格式异常", file=sys.stderr)
        return 1

    candidates = []
    for e in entries:
        if not e.get("published", True):
            continue
        blob = " ".join(
            str(e.get(k, "")) for k in ("name", "description", "changelog")
        ).lower()
        if "k50s" not in blob:
            continue
        # 只接受固件分类（官网当前为 categoryId=5），避免误选客户端 APK
        if e.get("categoryId") not in (None, 5):
            continue
        candidates.append(e)

    candidates.sort(
        key=lambda e: (parse_time(str(e.get("createdAt", ""))), int(e.get("id") or 0)),
        reverse=True,
    )
    if not candidates:
        print("ERROR: 官网下载接口中没有找到 K50S 固件", file=sys.stderr)
        return 1

    resolved = None
    for entry in candidates:
        print(f"尝试资源: {entry.get('name')} ({entry.get('version')})")
        resolved = resolve_share(entry)
        if resolved:
            break
    if not resolved:
        print("ERROR: 找到 K50S 资源但无法解析出下载直链", file=sys.stderr)
        return 1

    entry = resolved["entry"]
    version = str(entry.get("version") or "unknown")
    filename = resolved["filename"]
    modified = resolved["modified"]
    size = resolved["size"]
    cache_key = re.sub(
        r"[^0-9A-Za-z._-]+",
        "-",
        f"inext-k50s-{version}-{size}-{parse_time(modified):.0f}",
    )[:120]

    env_path = os.environ.get("GITHUB_ENV")
    out_path = os.environ.get("GITHUB_OUTPUT")
    lines = {
        "INEXT_SRC_URL": resolved["url"],
        "INEXT_VERSION": version,
        "INEXT_FILENAME": filename,
        "INEXT_FILE_SIZE": str(size),
        "INEXT_FILE_MTIME": modified,
        "INEXT_CACHE_KEY": cache_key,
    }
    if env_path:
        with open(env_path, "a", encoding="utf-8") as f:
            for k, v in lines.items():
                f.write(f"{k}={v}\n")
    if out_path:
        with open(out_path, "a", encoding="utf-8") as f:
            for k, v in lines.items():
                f.write(f"{k}={v}\n")

    print(f"最新 iNextOS K50S 源: {entry.get('name')}")
    print(f"版本: {version}")
    print(f"文件: {filename}")
    print(f"大小: {size} bytes")
    print(f"修改时间: {modified}")
    print(f"缓存键: {cache_key}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())