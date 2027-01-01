#!/usr/bin/env bash
# TEMPORARY experiment on this branch only; removed before the pull request.
set -uo pipefail
exec 3>&1 1>&2
cd "$(dirname "$0")/.."
scripts/package-release.sh 0.1.0-beta.1 "$RUNNER_TEMP/rel" > "$RUNNER_TEMP/pkg.log" 2>&1; echo "package status $?"; tail -12 "$RUNNER_TEMP/pkg.log"
mkdir "$RUNNER_TEMP/m"; hdiutil attach -quiet -readonly -nobrowse -mountpoint "$RUNNER_TEMP/m" "$RUNNER_TEMP/rel/Runstir-0.1.0-beta.1-macos-arm64.dmg"
cp -R "$RUNNER_TEMP/m/Runstir.app" /Applications/; codesign -dv /Applications/Runstir.app 2>&1 | grep -i 'signature\|sealed'; lipo -archs /Applications/Runstir.app/Contents/MacOS/Runstir
open /Applications/Runstir.app; sleep 6; osascript -e 'tell application "System Events" to get name of windows of process "Runstir"'; pkill -x Runstir
xattr -w com.apple.quarantine "0081;00000000;Safari;" /Applications/Runstir.app; spctl -a -vv /Applications/Runstir.app; ls -lh "$RUNNER_TEMP/rel"
echo /nonexistent >&3
exit 1
