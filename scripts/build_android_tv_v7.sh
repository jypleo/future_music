#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

# 仅打包 armeabi-v7a（32 位 ARM），兼容 Android 9（API 28）及低版本 Android TV，不打包 arm64-v8a。
FLUTTER="${FLUTTER_BIN:-flutter}"

if [[ -z "${JAVA_HOME:-}" && -d "/Applications/Android Studio.app/Contents/jbr/Contents/Home" ]]; then
  export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
fi
export PUB_HOSTED_URL="${PUB_HOSTED_URL:-https://pub.flutter-io.cn}"
export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://storage.flutter-io.cn}"

"$FLUTTER" --no-version-check build apk \
  --release \
  --target-platform android-arm \
  --split-per-abi \
  "$@"

apk_path="$PWD/build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk"
[[ -f "$apk_path" ]] || { printf '未找到产物: %s\n' "$apk_path" >&2; exit 1; }

# 校验动态媒体通知图标未被误删
python3 scripts/check_android_media_resources.py "$apk_path"

# 校验 APK 内仅包含 armeabi-v7a，不含 arm64-v8a
abi_list=$(unzip -l "$apk_path" | awk '/lib\/[^\/]+\// {split($4, a, "/"); print a[2]}' | sort -u)
printf 'APK 包含 ABI:\n%s\n' "$abi_list"
if printf '%s\n' "$abi_list" | grep -q 'arm64-v8a'; then
  printf 'ERROR: APK 不应包含 arm64-v8a\n' >&2
  exit 1
fi
if ! printf '%s\n' "$abi_list" | grep -q 'armeabi-v7a'; then
  printf 'ERROR: APK 缺少 armeabi-v7a\n' >&2
  exit 1
fi

version_line=$(grep -E '^version:' pubspec.yaml | awk '{print $2}')
version_name="${version_line%%+*}"
build_number="${version_line##*+}"
output_dir="$PWD/build/releases"
mkdir -p "$output_dir"
release_apk="$output_dir/FutureMusic-${version_name}-${build_number}-tv-armeabi-v7a.apk"
cp "$apk_path" "$release_apk"
/usr/bin/shasum -a 256 "$release_apk" > "$release_apk.sha256"
printf 'Android TV (armeabi-v7a) APK: %s\n' "$release_apk"
