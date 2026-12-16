#!/usr/bin/env bash
# Only used on an ephemeral GitHub-hosted runner for an explicit release build.
set -euo pipefail
: "${SIGNING_P12:?Missing project certificate}" "${P12_PASSWORD:?Missing certificate password}"
: "${MEETING_LINKS_JSON:?Missing meeting links}" "${RUNNER_TEMP:?}" "${GITHUB_ENV:?}"
umask 077
keychain="$RUNNER_TEMP/homeroom.keychain-db"
p12="$RUNNER_TEMP/homeroom.p12"
trap 'rm -f "$p12"' EXIT
password=$(openssl rand -hex 32)
printf '%s' "$SIGNING_P12" | base64 -D > "$p12"
unset SIGNING_P12
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 1800 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$p12" -k "$keychain" -P "$P12_PASSWORD" -T /usr/bin/codesign -f pkcs12
unset P12_PASSWORD
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain"
identity=$(security find-identity -p codesigning "$keychain" | awk '/"Homeroom Orosa Release"/ { print $2; exit }')
[[ "$identity" =~ ^[A-Fa-f0-9]{40}$ ]] || { echo 'No project code signing identity'; exit 1; }
echo "SIGNING_IDENTITY=$identity" >> "$GITHUB_ENV"

mkdir -p dist
printf '%s' "$MEETING_LINKS_JSON" > dist/meeting-links.local.json
unset MEETING_LINKS_JSON
node <<'JS'
const fs = require('node:fs')
try {
  const links = JSON.parse(fs.readFileSync('dist/meeting-links.local.json', 'utf8').replace(/^\uFEFF/, ''))
  const subjects = ['Filipino', 'MAPEH', 'TLE', 'Math', 'AP', 'Values Education', 'English', 'ICT', 'Science']
  if (Object.keys(links).length !== subjects.length || !subjects.every(s => {
    const u = new URL(links[s])
    return u.protocol === 'https:' && ['teams.microsoft.com','teams.cloud.microsoft','teams.live.com'].includes(u.hostname)
      && !u.username && !u.password && !u.port && /^\/(meet|l\/meetup-join)\/.+/.test(u.pathname)
  })) throw new Error()
  console.log('Validated all nine Orosa meeting links.')
} catch {
  console.error('Invalid meeting link configuration.')
  process.exit(1)
}
JS
