#!/bin/bash
# Assemble Runstir.app from built products. The DMG and the Homebrew source formula share this layout.
set -euo pipefail
if [[ $# -lt 3 ]]; then
  echo 'Usage: scripts/assemble-app.sh <built-products> <version> <new Runstir.app> [extra-resource ...]' >&2
  exit 64
fi
root=$(cd "$(dirname "$0")/.." && pwd)
products=$1 version=$2 app=$3
shift 3
test ! -e "$app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cp "$products/Runstir" "$contents/MacOS/Runstir"
cp "$root/packaging/Runstir-Info.plist" "$contents/Info.plist"
cp "$root/packaging/Runstir.icns" "$root/LICENSE" "$contents/Resources/"
cp -R "$products/mobile_Core.bundle" "$products/mobile_AndroidKit.bundle" "$contents/Resources/"
for resource in "$@"; do
  cp "$resource" "$contents/Resources/"
done
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${version%%-*}" "$contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${version##*.}" "$contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :RunstirProductVersion string $version" "$contents/Info.plist"
# Last, because it seals every file above. The linker signs only the executable, and macOS calls a downloaded
# app without this seal damaged and offers no way to open it. This is not a Developer ID signature.
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
