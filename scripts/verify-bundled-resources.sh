#!/bin/bash
# Proves that a packaged `mobile` can read a resource bundle from where it now sits. Where the compiled code looks
# depends on the build system, and a miss ends the process, so finding the files on disk is not enough.
# It reads only mobile_Core.bundle. The same build makes mobile_AndroidKit.bundle, and its lookup is the same.
set -euo pipefail
if [[ $# != 1 ]]; then
  echo 'Usage: scripts/verify-bundled-resources.sh <mobile>' >&2
  exit 64
fi
project=$(mktemp -d)
trap 'rm -rf "$project"' EXIT
# The requirements of a React Native project come from the bundled compatibility matrix.
mkdir "$project/ios"
echo '{"dependencies": {"react-native": "0.85.3"}}' > "$project/package.json"
status=0
"$1" doctor --project "$project" --platform ios --json > "$project/doctor.json" || status=$?
# Missing host requirements exit 1; only a tool failure or a crash goes above it.
if [[ $status -gt 1 ]] || ! grep -q 'compatibility matrix (react-native 0\.85' "$project/doctor.json"; then
  echo "mobile cannot read its bundled resources (exit $status)" >&2
  exit 1
fi
