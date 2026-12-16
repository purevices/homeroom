#!/usr/bin/env bash
# Runs on a clean CI Mac. No sign-in, real meeting links, or Teams installation required.
set -euo pipefail
cd "$1"
shasum -a 256 -c ./*.dmg.sha256
work=$(mktemp -d)
mount="$work/mounted"
fixture_pid=""
cleanup() {
    if [[ -n "$fixture_pid" ]]; then kill "$fixture_pid" 2>/dev/null || true; fi
    hdiutil detach "$mount" >/dev/null || true
}
trap cleanup EXIT
hdiutil attach -readonly -nobrowse -mountpoint "$mount" ./*.dmg >/dev/null
ditto "$mount/Homeroom.app" "$work/Homeroom.app"
app="$work/Homeroom.app/Contents/MacOS/Homeroom"
chmod +x ./FakeTeams
for binary in "$app" ./FakeTeams; do
    lipo -archs "$binary"
    lipo "$binary" -verify_arch "$(uname -m)"
done
codesign --verify --deep --strict --verbose=2 "$work/Homeroom.app"
"$app" --version
"$app" --self-test
./FakeTeams &
fixture_pid=$!
sleep 3
kill -0 "$fixture_pid"
"$app" --teams-test "$fixture_pid"
