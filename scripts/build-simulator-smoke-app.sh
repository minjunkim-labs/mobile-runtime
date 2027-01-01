#!/usr/bin/env bash
# TEMPORARY experiment on this branch only; removed before the pull request.
set -uo pipefail
exec 3>&1 1>&2
cd "$(dirname "$0")/.."
sha=$(git rev-parse HEAD)
project="$RUNNER_TEMP/project"; mkdir -p "$project/ios"; echo '{"dependencies":{"react-native":"0.85.3"}}' > "$project/package.json"
xcodebuild -version
echo "=== package"
sed 's/^trap .*EXIT$//; s/^set -euo pipefail$/set -xeuo pipefail/; s/^rm -rf "$scratch\/build"$/cp -R "$scratch" "$RUNNER_TEMP\/kept"; rm -rf "$scratch\/build"/' scripts/package-release.sh > scripts/pkg-debug.sh; chmod +x scripts/pkg-debug.sh
export TMPDIR="$RUNNER_TEMP/t/"; mkdir -p "$TMPDIR"
time scripts/pkg-debug.sh 0.1.0-beta.1 "$RUNNER_TEMP/rel" > "$RUNNER_TEMP/pkg.log" 2>&1; echo "package status $?"
tail -45 "$RUNNER_TEMP/pkg.log" | cut -c1-300
echo "=== layout"
b=$(find "$TMPDIR" -maxdepth 2 -name build -type d | head -1); k="$RUNNER_TEMP/kept/build"; [ -d "$k" ] && b=$k; echo "b=$b"
find "$b" -name mobile -type f -exec lipo -archs {} \; ; find "$b" -name '*.o' | grep -i 'core' | sed "s|$b||" | head -20
find "$b" -name '*.o' | sed "s|$b||" | xargs -n1 dirname | sort | uniq -c | head -40
python3 - "$RUNNER_TEMP/rel/CANDIDATE.json" <<'P'
import json,sys
d=json.load(open(sys.argv[1]));print(json.dumps(d,indent=1)[:1500])
P
unset TMPDIR
brew update >/dev/null 2>&1; brew --version
brew tap minjunkim-dev/runstir https://github.com/minjunkim-labs/mobile-runtime
brew trust minjunkim-dev/runstir 2>&1 | tail -1
tap="$(brew --repository)/Library/Taps/minjunkim-dev/homebrew-runstir"
echo "=== app formula"
python3 -I scripts/render-app-formula.py 0.1.0-beta.1 "$sha" > "$tap/Formula/runstir-app.rb"
export HOMEBREW_NO_AUTO_UPDATE=1
time brew install minjunkim-dev/runstir/runstir-app > "$RUNNER_TEMP/brew.log" 2>&1; echo "app status $?"; tail -25 "$RUNNER_TEMP/brew.log" | cut -c1-300
grep -h -m5 'error:' "$RUNNER_TEMP/brew.log" | cut -c1-300
brew test minjunkim-dev/runstir/runstir-app; echo "test $?"; brew style minjunkim-dev/runstir/runstir-app
app="$(brew --prefix)/opt/runstir-app/Runstir.app"; find "$app/" -type f; lipo -archs "$app/Contents/MacOS/Runstir"
ln -s "$app" /Applications/Runstir.app; open /Applications/Runstir.app; sleep 6; pgrep -fl Runstir.app; osascript -e 'tell application "System Events" to get name of windows of process "Runstir"'; pkill -x Runstir
echo "=== app probe (formula build)"
tar -xzf "$RUNNER_TEMP/rel/runstir-0.1.0-beta.1-macos-arm64.tar.gz" -C "$RUNNER_TEMP"
cp -RL "$app" "$RUNNER_TEMP/p.app"; cp "$RUNNER_TEMP/runstir-0.1.0-beta.1-macos-arm64/mobile" "$RUNNER_TEMP/p.app/Contents/MacOS/"
"$RUNNER_TEMP/p.app/Contents/MacOS/mobile" doctor --project "$project" --platform ios --json > "$RUNNER_TEMP/probe.json"; echo "probe exit $?"; grep -n 'matrix' "$RUNNER_TEMP/probe.json"
echo "=== public alpha.4 through the Homebrew symlink"
brew install minjunkim-dev/runstir/runstir 2>&1 | tail -2
cd "$project"; mobile doctor --platform ios --json | grep -c 'compatibility matrix (react'; echo "alpha.4 symlink exit ${PIPESTATUS[0]}"
"$(brew --prefix)/opt/runstir/libexec/mobile" doctor --platform ios --json | grep -c 'compatibility matrix (react'; echo "alpha.4 direct exit ${PIPESTATUS[0]}"
echo /nonexistent >&3
exit 1
