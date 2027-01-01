#!/usr/bin/env bash
# TEMPORARY experiment on this branch only; removed before the pull request.
set -uo pipefail
exec 3>&1 1>&2
cd "$(dirname "$0")/.."
sha=$(git rev-parse HEAD)
echo "=== real tap"
brew update >/dev/null 2>&1; brew --version
brew tap minjunkim-dev/runstir https://github.com/minjunkim-labs/mobile-runtime; echo "tap status $?"
brew install minjunkim-dev/runstir/runstir 2>&1 | tail -25; echo "cli status ${PIPESTATUS[0]}"
mobile --version; xattr "$(brew --prefix)/opt/runstir/libexec/mobile"; brew trust
brew uninstall minjunkim-dev/runstir/runstir
echo "=== oldest Xcode"
sudo xcode-select -s /Applications/Xcode_26.0.1.app; xcodebuild -version; swift --version
tap="$(brew --repository)/Library/Taps/minjunkim-dev/homebrew-runstir"
python3 -I scripts/render-app-formula.py 0.1.0-beta.1 "$sha" > "$tap/Formula/runstir-app.rb"
export HOMEBREW_NO_AUTO_UPDATE=1
time brew install minjunkim-dev/runstir/runstir-app 2>&1 | tail -40; echo "app status ${PIPESTATUS[0]}"
ln -s "$(brew --prefix)/opt/runstir-app/Runstir.app" /Applications/Runstir.app && open /Applications/Runstir.app; sleep 6; pgrep -fl Runstir.app; pkill -x Runstir
echo "=== upgrade"
python3 -I scripts/render-app-formula.py 0.1.0-beta.2 "$sha" > "$tap/Formula/runstir-app.rb"
brew outdated minjunkim-dev/runstir/runstir-app
echo "=== uninstall"
brew uninstall minjunkim-dev/runstir/runstir-app; rm "$tap/Formula/runstir-app.rb"; brew untap minjunkim-dev/runstir; echo "untap $?"; ls -la /Applications/Runstir.app
echo /nonexistent >&3
exit 1
