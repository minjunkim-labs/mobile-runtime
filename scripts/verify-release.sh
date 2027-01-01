#!/bin/bash
set -euo pipefail
if [[ $# != 1 ]]; then
  echo 'Usage: scripts/verify-release.sh <archive.tar.gz>' >&2
  exit 64
fi
archive=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
(cd "$(dirname "$archive")" && shasum -a 256 -c "$(basename "$archive").sha256")
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
tar -xzf "$archive" -C "$scratch"
package=$(find "$scratch" -mindepth 1 -maxdepth 1 -type d)
test -x "$package/mobile"
test -f "$package/mobile_Core.bundle/Contents/Resources/matrix.json" || \
  test -f "$package/mobile_Core.bundle/matrix.json"
test -f "$package/mobile_AndroidKit.bundle/Contents/Resources/mobile-doctor.gradle" || \
  test -f "$package/mobile_AndroidKit.bundle/mobile-doctor.gradle"
test -s "$package/LICENSE"
test -s "$package/THIRD_PARTY_NOTICES.md"
test -s "$package/INSTALL.md"
test -s "$package/BUILD.json"
mkdir "$scratch/bin"
ln -s "$package/mobile" "$scratch/bin/mobile"
mobile="$scratch/bin/mobile"
cd "$scratch"
"$mobile" --help > /dev/null
"$mobile" doctor --platform android --help > /dev/null
for platform in ios android; do
  result="$scratch/$platform.json"
  status=0
  "$mobile" doctor --platform "$platform" --json > "$result" || status=$?
  # Host requirements can fail outside a project; a tool failure cannot pass this smoke.
  test "$status" -le 1
  python3 -I - "$result" "$package/BUILD.json" <<'PY'
import json
import sys
from pathlib import Path
result, metadata = (json.loads(Path(path).read_text()) for path in sys.argv[1:])
if result['toolVersion'] != metadata['toolVersion'] or result['command'] != 'doctor':
    raise SystemExit('Archive doctor JSON differs from release metadata')
PY
done
# A React Native project makes doctor load a bundled resource through the installed symlink; a miss ends the process.
mkdir -p "$scratch/project/ios"
echo '{"dependencies": {"react-native": "0.85.3"}}' > "$scratch/project/package.json"
status=0
"$mobile" doctor --project "$scratch/project" --platform ios --json > /dev/null || status=$?
if [[ $status -gt 1 ]]; then
  echo "The installed CLI cannot load its own resources (exit $status)" >&2
  exit 1
fi
echo 'Archive smoke passed outside the build directory (iOS + Android).'
