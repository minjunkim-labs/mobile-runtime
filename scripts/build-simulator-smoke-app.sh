#!/usr/bin/env bash
# TEMPORARY experiment on this branch only; removed before the pull request.
set -uo pipefail
exec 3>&1 1>&2
cd "$(dirname "$0")/.."
xcodebuild -version
project="$RUNNER_TEMP/project"; mkdir -p "$project/ios" "$project/android" "$project/.git"
echo '{"dependencies":{"react-native":"0.85.3"}}' > "$project/package.json"
try() { # <label> <scratch> <extra swift build args...>
  local label=$1 scratch=$2; shift 2
  echo "=== $label"
  time swift build -c release --product mobile --force-resolved-versions --scratch-path "$scratch" "$@" 2>&1 | tail -4
  local products; products=$(swift build -c release --product mobile --show-bin-path --scratch-path "$scratch" "$@")
  echo "products $products"; ls "$products" | head -40; find "$products" -name '*.bundle' -maxdepth 1 -exec find {} \;
  find "$scratch" -name 'resource_bundle_accessor.swift' | head -3; cat "$(find "$scratch" -name 'resource_bundle_accessor.swift' | head -1)"
  local app="$RUNNER_TEMP/$label.app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  cp "$products/mobile" "$app/Contents/MacOS/Runstir"; cp packaging/Runstir-Info.plist "$app/Contents/Info.plist"
  cp -R "$products"/mobile_*.bundle "$app/Contents/Resources/"
  mv "$scratch" "$scratch.gone"
  "$app/Contents/MacOS/Runstir" doctor --project "$project" --platform ios --json > "$RUNNER_TEMP/$label.json" 2> "$RUNNER_TEMP/$label.err"; echo "$label doctor exit $?"
  head -c 300 "$RUNNER_TEMP/$label.err"; grep -i 'matrix' "$RUNNER_TEMP/$label.json" | head -3
}
try native "$RUNNER_TEMP/b1"
try swiftbuild "$RUNNER_TEMP/b2" --build-system swiftbuild
echo /nonexistent >&3
exit 1
