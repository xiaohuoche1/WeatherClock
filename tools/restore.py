#!/usr/bin/env python3
"""还原 WeatherClock 2.4.0 的源码改动。

本仓库里的源码分三批存放（xz + base64，每批按 5000 字符切块）：

    delta/   -> Tweak.m、WeatherClockPrefListController.m、Resources/Root.plist
    delta2/  -> WeatherManager.m、WCWeatherKitClient.m、control
    delta3/  -> WeatherClockView.m（已含 2.4.0 的 4 处改动，无需再打补丁）

用法（在仓库根目录执行）：
    python3 tools/restore.py
"""

import base64
import io
import lzma
import os
import shutil
import sys
import tarfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TWEAK = os.path.join(ROOT, "WeatherClockTweak")

# 每批要覆盖到的目标位置： (源相对路径, 目标相对 WeatherClockTweak 的路径)
COPY_MAP = {
    "delta": [
        ("WeatherClock/Tweak.m", "WeatherClock/Tweak.m"),
        ("WeatherClock/WeatherClockPrefListController.m", "WeatherClock/WeatherClockPrefListController.m"),
        ("Resources/Root.plist", "Resources/Root.plist"),
        ("README.md", "README.md"),
    ],
    "delta2": [
        ("WeatherClock/WeatherManager.m", "WeatherClock/WeatherManager.m"),
        ("WeatherClock/WCWeatherKitClient.m", "WeatherClock/WCWeatherKitClient.m"),
        ("control", "control"),
    ],
    "delta3": [
        ("WeatherClock/WeatherClockView.m", "WeatherClock/WeatherClockView.m"),
    ],
}


def die(msg):
    print("ERROR: " + msg)
    sys.exit(1)


def load_batch(name):
    """拼接 name/*.b64 → base64 解码 → xz 解压 → 返回 tar 成员 {(path, bytes)}"""
    src = os.path.join(ROOT, name)
    if not os.path.isdir(src):
        die(f"找不到目录 {name}")

    chunks = sorted(f for f in os.listdir(src) if f.endswith(".b64"))
    if not chunks:
        die(f"{name} 里没有 .b64 分块")

    joined = "".join(
        open(os.path.join(src, c), "r", encoding="utf-8").read().strip()
        for c in chunks
    )
    print(f"{name}: {len(chunks)} 块, base64 共 {len(joined)} 字符")

    try:
        raw = base64.b64decode(joined)
    except Exception as e:
        die(f"{name} base64 解码失败: {e}")

    try:
        tar_bytes = lzma.decompress(raw)
    except Exception as e:
        die(f"{name} xz 解压失败: {e}")

    print(f"{name}: xz {len(raw)} 字节 → tar {len(tar_bytes)} 字节")

    out = {}
    with tarfile.open(fileobj=io.BytesIO(tar_bytes)) as tf:
        for m in tf.getmembers():
            if not m.isfile():
                continue
            norm = m.name.lstrip("./")
            out[norm] = tf.extractfile(m).read()
    print(f"{name}: 解出 {len(out)} 个文件 -> {sorted(out)}")
    return out


def main():
    if not os.path.isdir(TWEAK):
        die(f"找不到 {TWEAK}（基线源码目录）")

    # 1) 逐批解包并覆盖
    for batch, pairs in COPY_MAP.items():
        files = load_batch(batch)
        for src_rel, dst_rel in pairs:
            if src_rel not in files:
                die(f"{batch} 里缺少 {src_rel}")
            dst = os.path.join(TWEAK, dst_rel)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            with open(dst, "wb") as fh:
                fh.write(files[src_rel])
            print(f"  覆盖 {dst_rel}  ({len(files[src_rel])} 字节)")

    # 2) 自检：关键改动必须存在
    def read(rel):
        return open(os.path.join(TWEAK, rel), encoding="utf-8", errors="replace").read()

    view = read("WeatherClock/WeatherClockView.m")
    mgr = read("WeatherClock/WeatherManager.m")
    wk = read("WeatherClock/WCWeatherKitClient.m")

    checks = [
        ("View 里有 cachedConditionForCity", "cachedConditionForCity" in view),
        ("View 里有 wantDays（预报天数）", "wantDays" in view),
        ("View 里有 precipProb（降水概率）", "precipProb" in view),
        ("View 里没有 WCSunCache 实引用", view.count("WCSunCache") <= 1),  # 只允许注释里出现
        ("Manager 引用 WCWeatherKitClient", "WCWeatherKitClient" in mgr),
        ("Manager 有 per-city 队列", "pendingByCity" in mgr),
        ("Manager 有请求代次", "generationByCity" in mgr),
        ("Manager 有 d1 数据源", "d1.weather.com.cn" in mgr),
        ("WeatherKit 端点正确", "weatherkit.apple.com" in wk),
    ]
    failed = [n for n, ok in checks if not ok]
    for n, ok in checks:
        print(("  ✓ " if ok else "  ✗ ") + n)
    if failed:
        die("自检未通过: " + ", ".join(failed))

    print("\n还原完成，自检全部通过。")


if __name__ == "__main__":
    main()