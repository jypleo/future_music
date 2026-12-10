#!/usr/bin/env bash
set -euo pipefail

# 正式公开发版打包脚本：
# 1. 自动隔离 assets/music_sources/*.js（仅开发测试才打包第三方源，公开发版绝不打包）；
# 2. 依次构建 Android arm64、Android TV armeabi-v7a、iOS unsigned IPA、macOS ZIP；
# 3. 校验产物中不包含任何第三方 .js 音源脚本；
# 4. 自动生成 build/releases/latest.json 更新清单（可通过 --sync-manifest 同步写入公开仓库）。

cd "$(dirname "$0")/.."

FLUTTER="${FLUTTER_BIN:-flutter}"
SYNC_MANIFEST=""
CHANGELOG=""
CHANGELOG_FILE=""
FORCE_FLAG=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --sync-manifest)
      SYNC_MANIFEST="$2"
      shift 2
      ;;
    --changelog)
      CHANGELOG="$2"
      shift 2
      ;;
    --changelog-file)
      CHANGELOG_FILE="$2"
      shift 2
      ;;
    --force)
      FORCE_FLAG="--force"
      shift
      ;;
    *)
      printf '未知参数: %s\n' "$1" >&2
      exit 1
      ;;
  esac
done

if [[ -z "${JAVA_HOME:-}" && -d "/Applications/Android Studio.app/Contents/jbr/Contents/Home" ]]; then
  export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
fi
export PUB_HOSTED_URL="${PUB_HOSTED_URL:-https://pub.flutter-io.cn}"
export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://storage.flutter-io.cn}"

version_line=$(grep -E '^version:' pubspec.yaml | awk '{print $2}')
version_name="${version_line%%+*}"
build_number="${version_line##*+}"
output_dir="$PWD/build/releases"
mkdir -p "$output_dir"

# 临时隔离本地开发用的第三方音源脚本，退出时自动还原。
sources_dir="$PWD/assets/music_sources"
stash_dir=$(mktemp -d)
stashed_count=0

restore_sources() {
  if [[ "$stashed_count" -gt 0 ]]; then
    shopt -s nullglob
    for file in "$stash_dir"/*.js; do
      mv "$file" "$sources_dir/"
    done
    shopt -u nullglob
    printf '已还原 %d 个本地第三方音源脚本到 assets/music_sources/\n' "$stashed_count"
  fi
  rm -rf "$stash_dir"
}
trap restore_sources EXIT

if [[ -d "$sources_dir" ]]; then
  shopt -s nullglob
  for file in "$sources_dir"/*.js; do
    mv "$file" "$stash_dir/"
    stashed_count=$((stashed_count + 1))
  done
  shopt -u nullglob
  if [[ "$stashed_count" -gt 0 ]]; then
    printf '已临时隔离 %d 个第三方音源脚本，确保公开发版不包含私有音源。\n' "$stashed_count"
  fi
fi

verify_no_bundled_js() {
  local archive="$1"
  if unzip -l "$archive" | grep -q 'assets/music_sources/.*\.js$'; then
    printf 'ERROR: 产物中意外包含第三方音源脚本: %s\n' "$archive" >&2
    exit 1
  fi
}

# 1. Android 手机 arm64-v8a
printf '\n=== [1/4] 构建 Android arm64-v8a APK ===\n'
"$FLUTTER" --no-version-check build apk \
  --release \
  --target-platform android-arm64 \
  --split-per-abi
arm64_src="$PWD/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk"
python3 scripts/check_android_media_resources.py "$arm64_src"
verify_no_bundled_js "$arm64_src"
arm64_dst="$output_dir/FutureMusic-${version_name}-${build_number}-arm64-v8a.apk"
cp "$arm64_src" "$arm64_dst"
/usr/bin/shasum -a 256 "$arm64_dst" > "$arm64_dst.sha256"

# 2. Android TV armeabi-v7a
printf '\n=== [2/4] 构建 Android TV armeabi-v7a APK ===\n'
bash scripts/build_android_tv_v7.sh
tv_dst="$output_dir/FutureMusic-${version_name}-${build_number}-tv-armeabi-v7a.apk"
verify_no_bundled_js "$tv_dst"

# 3. iOS unsigned IPA
printf '\n=== [3/4] 构建 iOS unsigned IPA ===\n'
bash scripts/build_unsigned_ipa.sh
ipa_src="$PWD/build/ios/ipa/FutureMusic-${version_name}-${build_number}-unsigned.ipa"
verify_no_bundled_js "$ipa_src"
ipa_dst="$output_dir/FutureMusic-${version_name}-${build_number}-unsigned.ipa"
cp "$ipa_src" "$ipa_dst"
/usr/bin/shasum -a 256 "$ipa_dst" > "$ipa_dst.sha256"

# 4. macOS ZIP（显式对齐 pubspec.yaml 的 buildNumber）
printf '\n=== [4/4] 构建 macOS ZIP ===\n'
bash scripts/build_macos.sh --build-number="$build_number"
macos_dst="$output_dir/FutureMusic-${version_name}-${build_number}-macos.zip"
verify_no_bundled_js "$macos_dst"

# 5. 生成 latest.json 更新清单
printf '\n=== 生成 latest.json 更新清单 ===\n'
manifest_args=(
  python3 scripts/prepare_release_manifest.py
  --output "$output_dir/latest.json"
)
if [[ -n "$SYNC_MANIFEST" ]]; then
  manifest_args+=(--output "$SYNC_MANIFEST")
fi
if [[ -n "$CHANGELOG" ]]; then
  manifest_args+=(--changelog "$CHANGELOG")
fi
if [[ -n "$CHANGELOG_FILE" ]]; then
  manifest_args+=(--changelog-file "$CHANGELOG_FILE")
fi
if [[ -n "$FORCE_FLAG" ]]; then
  manifest_args+=("$FORCE_FLAG")
fi
"${manifest_args[@]}"

printf '\n全部公开发版产物构建完成（版本号 %s+%s）：\n' "$version_name" "$build_number"
ls -lh "$output_dir"/FutureMusic-"${version_name}-${build_number}"-* "$output_dir/latest.json"
