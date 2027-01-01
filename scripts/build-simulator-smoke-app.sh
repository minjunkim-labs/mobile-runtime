#!/usr/bin/env bash
# TEMPORARY experiment on this branch only; removed before the pull request.
set -uo pipefail
exec 3>&1 1>&2
cd "$(dirname "$0")/.."
sha=$(git rev-parse HEAD)
ls /Applications | grep -i xcode; sw_vers; brew --version; xcodebuild -version; spctl --status
git branch -a | head
brew update >/dev/null; brew --version
echo "=== tap"
brew tap-new --no-git test/runstir
python3 -I scripts/render-app-formula.py 0.1.0-beta.1 "$sha" > "$(brew --repository)/Library/Taps/test/homebrew-runstir/Formula/runstir-app.rb"
echo "=== install"
time brew install --verbose test/runstir/runstir-app 2>&1 | tail -120
echo "install status: ${PIPESTATUS[0]}"
app="$(brew --prefix)/opt/runstir-app/Runstir.app"
brew test --verbose test/runstir/runstir-app; echo "test status: $?"
brew audit --formula test/runstir/runstir-app; brew style test/runstir/runstir-app
find "$app" | head -40
codesign -dvv "$app"; xattr -lr "$app" | head
echo "=== launch"
open "$app"; sleep 8; pgrep -fl Runstir; osascript -e 'tell application "System Events" to get name of windows of process "Runstir"'
screencapture -x "$RUNNER_TEMP/s.png" && ls -l "$RUNNER_TEMP/s.png"
pkill -x Runstir; sleep 1
echo "=== package"
time scripts/package-release.sh 0.1.0-beta.1 "$RUNNER_TEMP/rel"; echo "package status $?"
ls -l "$RUNNER_TEMP/rel"
echo "=== gatekeeper: sealed app from DMG, quarantined"
mkdir -p "$RUNNER_TEMP/m"; hdiutil attach -quiet -readonly -nobrowse -mountpoint "$RUNNER_TEMP/m" "$RUNNER_TEMP/rel/Runstir-0.1.0-beta.1-macos-arm64.dmg"
cp -R "$RUNNER_TEMP/m/Runstir.app" "$RUNNER_TEMP/sealed.app"; hdiutil detach -quiet "$RUNNER_TEMP/m"
xattr -w -r com.apple.quarantine "0083;00000000;Safari;" "$RUNNER_TEMP/sealed.app"
spctl -a -t exec -vvv "$RUNNER_TEMP/sealed.app"; syspolicy_check distribution "$RUNNER_TEMP/sealed.app"
echo "=== gatekeeper: previous layout without the seal"
cp -R "$RUNNER_TEMP/sealed.app" "$RUNNER_TEMP/unsealed.app"; rm -rf "$RUNNER_TEMP/unsealed.app/Contents/_CodeSignature"
# restore a linker-style signature on the executable only
codesign --remove-signature "$RUNNER_TEMP/unsealed.app/Contents/MacOS/Runstir"
cp "$RUNNER_TEMP/unsealed.app/Contents/MacOS/Runstir" "$RUNNER_TEMP/bin"; codesign -s - -o linker-signed "$RUNNER_TEMP/bin"; cp "$RUNNER_TEMP/bin" "$RUNNER_TEMP/unsealed.app/Contents/MacOS/Runstir"
codesign -dvv "$RUNNER_TEMP/unsealed.app"; codesign --verify --deep --strict "$RUNNER_TEMP/unsealed.app"
spctl -a -t exec -vvv "$RUNNER_TEMP/unsealed.app"; syspolicy_check distribution "$RUNNER_TEMP/unsealed.app"
echo "=== uninstall"
brew uninstall test/runstir/runstir-app; brew untap test/runstir; ls "$(brew --prefix)/opt/runstir-app" 
echo /nonexistent >&3
exit 1
