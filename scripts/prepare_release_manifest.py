#!/usr/bin/env python3
"""根据 pubspec.yaml 与 build/releases/ 产物自动生成 GitHub 更新清单 latest.json。"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import re
import sys
from pathlib import Path

DEFAULT_REPO = "jypleo/future_music"


def read_pubspec_version(pubspec_path: Path) -> tuple[str, int]:
    text = pubspec_path.read_text(encoding="utf-8")
    match = re.search(r"^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)\s*$", text, re.M)
    if not match:
        raise SystemExit(f"无法从 {pubspec_path} 解析 version: x.y.z+build")
    return match.group(1), int(match.group(2))


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def find_asset(releases_dir: Path, patterns: list[str]) -> Path | None:
    for pattern in patterns:
        matches = sorted(releases_dir.glob(pattern))
        if matches:
            return matches[-1]
    return None


def main() -> int:
    parser = argparse.ArgumentParser(
        description="生成 FutureMusic 自动更新清单 latest.json"
    )
    parser.add_argument(
        "--repo",
        default=DEFAULT_REPO,
        help=f"GitHub 仓库（默认：{DEFAULT_REPO}）",
    )
    parser.add_argument(
        "--releases-dir",
        default="build/releases",
        help="发版产物目录（默认：build/releases）",
    )
    parser.add_argument(
        "--changelog",
        default="",
        help="更新日志文本（可使用 \\n 换行）",
    )
    parser.add_argument(
        "--changelog-file",
        default="",
        help="从指定文件读取更新日志文本",
    )
    parser.add_argument(
        "--force",
        action="store_true",
        help="标记为强制更新（禁止忽略弹窗）",
    )
    parser.add_argument(
        "--output",
        action="append",
        default=[],
        help="输出 latest.json 路径，可多次指定（默认：build/releases/latest.json）",
    )
    args = parser.parse_args()

    root = Path(__file__).resolve().parent.parent
    version, build_number = read_pubspec_version(root / "pubspec.yaml")
    releases_dir = (root / args.releases_dir).resolve()
    if not releases_dir.is_dir():
        raise SystemExit(f"产物目录不存在：{releases_dir}")

    tag = f"v{version}"
    base_download = f"https://github.com/{args.repo}/releases/download/{tag}"

    candidates: dict[str, list[str]] = {
        "android_arm64": [
            f"FutureMusic-{version}-{build_number}-arm64-v8a.apk",
            f"FutureMusic-{version}-*-arm64-v8a.apk",
        ],
        "android_tv_v7a": [
            f"FutureMusic-{version}-{build_number}-tv-armeabi-v7a.apk",
            f"FutureMusic-{version}-*-tv-armeabi-v7a.apk",
        ],
        "ios": [
            f"FutureMusic-{version}-{build_number}-unsigned.ipa",
            f"FutureMusic-{version}-*-unsigned.ipa",
        ],
        "macos": [
            f"FutureMusic-{version}-{build_number}-macos.zip",
            f"FutureMusic-{version}-*-macos.zip",
        ],
        "windows": [
            f"FutureMusic-{version}-{build_number}-windows-x64.zip",
            f"FutureMusic-{version}-*-windows-x64.zip",
        ],
    }

    platforms: dict[str, dict[str, object]] = {}
    for key, patterns in candidates.items():
        asset_path = find_asset(releases_dir, patterns)
        if asset_path is None:
            continue
        platforms[key] = {
            "url": f"{base_download}/{asset_path.name}",
            "sha256": sha256_file(asset_path),
            "size": asset_path.stat().st_size,
        }

    if not platforms:
        raise SystemExit(
            f"在 {releases_dir} 中未找到版本 {version} 的任何发版产物。"
        )

    changelog = args.changelog.replace("\\n", "\n").strip()
    if args.changelog_file:
        changelog = Path(args.changelog_file).read_text(encoding="utf-8").strip()
    if not changelog:
        changelog = f"FutureMusic {tag} 常规更新与体验优化。"

    manifest = {
        "version": version,
        "buildNumber": build_number,
        "publishedAt": dt.datetime.now(dt.timezone.utc)
        .replace(microsecond=0)
        .isoformat()
        .replace("+00:00", "Z"),
        "force": args.force,
        "changelog": changelog,
        "releaseUrl": f"https://github.com/{args.repo}/releases/tag/{tag}",
        "platforms": platforms,
    }

    outputs = [Path(p) for p in args.output] if args.output else [
        releases_dir / "latest.json"
    ]
    serialized = json.dumps(manifest, ensure_ascii=False, indent=2) + "\n"
    for target in outputs:
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(serialized, encoding="utf-8")
        print(f"已写入更新清单: {target}")

    print(f"版本: {version}+{build_number}，包含平台: {', '.join(platforms.keys())}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
