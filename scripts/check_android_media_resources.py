#!/usr/bin/env python3
"""Check the real APK for media icons looked up by name by audio_service."""

import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

REQUIRED_RESOURCES = (
    "drawable/audio_service_skip_previous",
    "drawable/audio_service_play_arrow",
    "drawable/audio_service_pause",
    "drawable/audio_service_skip_next",
    "drawable/audio_service_stop",
    "mipmap/ic_launcher",
)


def find_aapt2():
    executable = shutil.which("aapt2")
    if executable:
        return executable
    sdk = os.environ.get("ANDROID_SDK_ROOT") or os.environ.get("ANDROID_HOME")
    if not sdk:
        properties = Path(__file__).resolve().parent.parent / "android/local.properties"
        if properties.exists():
            for line in properties.read_text().splitlines():
                if line.startswith("sdk.dir="):
                    sdk = line.partition("=")[2].replace("\\\\", "\\").replace("\\:", ":")
                    break
    if sdk:
        name = "aapt2.exe" if os.name == "nt" else "aapt2"
        candidates = list((Path(sdk) / "build-tools").glob(f"*/{name}"))
        if candidates:
            return str(max(candidates, key=lambda p: tuple(int(n) for n in re.findall(r"\d+", p.parent.name))))
    raise FileNotFoundError("Set ANDROID_SDK_ROOT or pass --aapt2 /path/to/aapt2")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    parser.add_argument("--aapt2")
    args = parser.parse_args()
    if not args.apk.is_file():
        parser.error("APK does not exist")
    try:
        aapt2 = args.aapt2 or find_aapt2()
        result = subprocess.run(
            [aapt2, "dump", "resources", str(args.apk)],
            capture_output=True, text=True, check=True,
        )
    except (OSError, subprocess.CalledProcessError) as error:
        print(f"Cannot inspect APK resources: {error}", file=sys.stderr)
        return 2
    missing = [r for r in REQUIRED_RESOURCES if not re.search(r"\b" + re.escape(r) + r"\b", result.stdout)]
    if missing:
        print("FAIL: Android media service resources were removed:")
        for resource in missing:
            print(f"  {resource}")
        print("audio_service resolves these names at runtime; keep them during resource shrinking.")
        return 1
    print("PASS: all media notification/control resources are present in the APK.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
