#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

"${FLUTTER_BIN:-flutter}" --no-version-check build macos --release --target=lib/main.dart --build-number=10 "$@"
app_path="$PWD/build/macos/Build/Products/Release/FutureMusic.app"
plist="$app_path/Contents/Info.plist"
bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")
[[ "$bundle_id" == com.futuremusic ]] || { printf 'Unexpected bundle ID: %s\n' "$bundle_id" >&2; exit 1; }
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")
build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")
# Incremental Flutter asset assembly can change App.framework after Xcode's
# signature step. Seal all embedded frameworks, then the app, for local use.
# Developer ID signing and notarization remain a separate distribution step.
for framework in "$app_path/Contents/Frameworks/"*.framework; do
  /usr/bin/codesign --force --sign - --timestamp=none "$framework"
done
/usr/bin/codesign --force --sign - --timestamp=none \
  --entitlements "$PWD/macos/Runner/Release.entitlements" "$app_path"
/usr/bin/codesign --verify --deep --strict "$app_path"
output_dir="$PWD/build/releases"
mkdir -p "$output_dir"
archive="$output_dir/FutureMusic-$version-$build-macos.zip"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app_path" "$archive"
/usr/bin/unzip -tq "$archive"
/usr/bin/shasum -a 256 "$archive" > "$archive.sha256"
printf 'macOS app: %s\nZIP: %s\n' "$app_path" "$archive"
