#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
"${FLUTTER_BIN:-flutter}" --no-version-check build ios --release --no-codesign "$@"

app_path="$PWD/build/ios/iphoneos/Runner.app"
plist="$app_path/Info.plist"
bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")
if [[ "$bundle_id" != "com.futuremusic" ]]; then
  printf 'Unexpected release bundle ID: %s\n' "$bundle_id" >&2
  exit 1
fi
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")
build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")
output_dir="$PWD/build/ios/ipa"
mkdir -p "$output_dir"
stage_dir=$(mktemp -d "$output_dir/.unsigned-ipa.XXXXXX")
trap 'rm -rf "$stage_dir"' EXIT
mkdir "$stage_dir/Payload"
/usr/bin/ditto "$app_path" "$stage_dir/Payload/Runner.app"
# Signing will be performed by the recipient; discard any stale build metadata.
find "$stage_dir/Payload" -type d -name _CodeSignature -prune -exec rm -rf {} +
find "$stage_dir/Payload" -name embedded.mobileprovision -delete
ipa="$output_dir/FutureMusic-$version-$build-unsigned.ipa"
/usr/bin/ditto -c -k --norsrc --keepParent "$stage_dir/Payload" "$ipa"
/usr/bin/unzip -tq "$ipa"
/usr/bin/shasum -a 256 "$ipa" > "$ipa.sha256"
printf 'Unsigned IPA: %s\nBundle ID: %s\n' "$ipa" "$bundle_id"
