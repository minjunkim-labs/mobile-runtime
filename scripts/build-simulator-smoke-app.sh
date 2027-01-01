#!/usr/bin/env bash
# TEMPORARY experiment on this branch only; removed before the pull request.
set -uo pipefail
exec 3>&1 1>&2
cd "$(dirname "$0")/.."
sha=$(git rev-parse HEAD)
project="$RUNNER_TEMP/project"; mkdir -p "$project/ios"; echo '{"dependencies":{"react-native":"0.85.3"}}' > "$project/package.json"
brew update >/dev/null 2>&1; brew --version; xcodebuild -version
brew tap minjunkim-dev/runstir https://github.com/minjunkim-labs/mobile-runtime
echo "=== public alpha.4 through the Homebrew symlink"
brew install minjunkim-dev/runstir/runstir 2>&1 | tail -2
mobile doctor --project "$project" --platform ios --json > /dev/null; echo "alpha.4 symlink exit $?"
"$(brew --prefix)/opt/runstir/libexec/mobile" doctor --project "$project" --platform ios --json > /dev/null; echo "alpha.4 direct exit $?"
echo "=== app formula"
tap="$(brew --repository)/Library/Taps/minjunkim-dev/homebrew-runstir"
python3 -I scripts/render-app-formula.py 0.1.0-beta.1 "$sha" > "$tap/Formula/runstir-app.rb"
export HOMEBREW_NO_AUTO_UPDATE=1
time brew install minjunkim-dev/runstir/runstir-app 2>&1 | tail -15; echo "app status ${PIPESTATUS[0]}"
brew test minjunkim-dev/runstir/runstir-app; echo "test $?"; brew style minjunkim-dev/runstir/runstir-app
app="$(brew --prefix)/opt/runstir-app/Runstir.app"; find "$app" -type f
ln -s "$app" /Applications/Runstir.app; open /Applications/Runstir.app; sleep 6; pgrep -fl Runstir.app; osascript -e 'tell application "System Events" to get name of windows of process "Runstir"'; pkill -x Runstir
echo "=== package"
time scripts/package-release.sh 0.1.0-beta.1 "$RUNNER_TEMP/rel" 2>&1 | tail -12; echo "package status ${PIPESTATUS[0]}"
cat "$RUNNER_TEMP/rel/CANDIDATE.json"
echo "=== app probe (formula build)"
tar -xzf "$RUNNER_TEMP/rel/runstir-0.1.0-beta.1-macos-arm64.tar.gz" -C "$RUNNER_TEMP"
cp -R "$app" "$RUNNER_TEMP/p.app"; cp "$RUNNER_TEMP/runstir-0.1.0-beta.1-macos-arm64/mobile" "$RUNNER_TEMP/p.app/Contents/MacOS/"
"$RUNNER_TEMP/p.app/Contents/MacOS/mobile" doctor --project "$project" --platform ios --json >/dev/null; echo "probe exit $?"
echo /nonexistent >&3
exit 1
