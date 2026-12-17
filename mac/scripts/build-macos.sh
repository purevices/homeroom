#!/usr/bin/env bash
#
# Build the native macOS edition and a drag-to-Applications DMG.
# Run this on macOS 14 or later with Xcode Command Line Tools installed.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MAC_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ROOT="$(cd "$MAC_DIR/.." && pwd)"

VERSION="2.5.1"
BUILD_NUMBER="1"
EDITION="automatic"
ARCH="universal"
OUTPUT_BASE="$ROOT/dist/releases"
INCLUDE_LOCAL_CONFIG=0
SKIP_DASHBOARD=0
BUILD_FIXTURE=0
BUILD_PKG=0
SIGN_IDENTITY=""
PROJECT_IDENTITY=""
INSTALLER_IDENTITY=""
NOTARY_PROFILE=""

usage() {
    cat <<'EOF'
Build Homeroom for macOS and create a DMG installer.

Usage:
  mac/scripts/build-macos.sh [options]

Options:
  --version VERSION          Marketing version (default: 2.5.1)
  --build-number NUMBER      CFBundleVersion (default: 1)
  --manual                   Build the manual edition instead of automatic
  --arch arm64|x86_64|universal
                             Architecture (default: universal)
  --output DIR               Release output directory (default: dist/releases)
  --pkg                      Also build a .pkg installer
  --include-meeting-links    Bundle meeting-links.local.json and calendar.local.json
                             from dist/ (otherwise they stay private)
  --skip-dashboard           Use the existing Homeroom/dist/desktop build
  --with-test-fixture        Build FakeTeams beside the DMG, never inside it
  --sign IDENTITY            Developer ID Application identity for codesign
  --project-sign SHA1        Self-signed project identity (without notarization)
  --installer-sign IDENTITY  Developer ID Installer identity for productbuild
  --notarize-profile NAME    notarytool keychain profile; staples DMG/PKG
  --help                     Show this help

Examples:
  mac/scripts/build-macos.sh
  mac/scripts/build-macos.sh --manual --arch arm64
  mac/scripts/build-macos.sh \
    --sign "Developer ID Application: Your Name (TEAMID)" \
    --pkg --installer-sign "Developer ID Installer: Your Name (TEAMID)" \
    --notarize-profile homeroom-notary
EOF
}

fail() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version) VERSION="$2"; shift 2 ;;
        --build-number) BUILD_NUMBER="$2"; shift 2 ;;
        --manual) EDITION="manual"; shift ;;
        --automatic) EDITION="automatic"; shift ;;
        --arch) ARCH="$2"; shift 2 ;;
        --output) OUTPUT_BASE="$2"; shift 2 ;;
        --pkg) BUILD_PKG=1; shift ;;
        --include-meeting-links) INCLUDE_LOCAL_CONFIG=1; shift ;;
        --skip-dashboard) SKIP_DASHBOARD=1; shift ;;
        --with-test-fixture) BUILD_FIXTURE=1; shift ;;
        --sign) SIGN_IDENTITY="$2"; shift 2 ;;
        --project-sign) PROJECT_IDENTITY="$2"; shift 2 ;;
        --installer-sign) INSTALLER_IDENTITY="$2"; shift 2 ;;
        --notarize-profile) NOTARY_PROFILE="$2"; shift 2 ;;
        --help|-h) usage; exit 0 ;;
        *) fail "unknown option: $1 (use --help)" ;;
    esac
done

[[ "$(uname -s)" == "Darwin" ]] || fail "build the macOS app on macOS; this host is $(uname -s)"
command -v swift >/dev/null 2>&1 || fail "Swift is missing. Install Xcode Command Line Tools: xcode-select --install"
command -v sips >/dev/null 2>&1 || fail "sips is missing (Xcode Command Line Tools)"
command -v iconutil >/dev/null 2>&1 || fail "iconutil is missing (Xcode Command Line Tools)"
command -v hdiutil >/dev/null 2>&1 || fail "hdiutil is missing"
command -v plutil >/dev/null 2>&1 || fail "plutil is missing"

[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || fail "version must look like 1, 1.0, or 1.0.0"
[[ "$BUILD_NUMBER" =~ ^[0-9]+$ ]] || fail "build number must be numeric"

case "$ARCH" in
    arm64|x86_64) ARCH_LABEL="$ARCH"; ARCHES=("$ARCH") ;;
    universal) ARCH_LABEL="universal"; ARCHES=("arm64" "x86_64") ;;
    *) fail "--arch must be arm64, x86_64, or universal" ;;
esac

if [[ "$EDITION" == "manual" ]]; then
    APP_NAME="Homeroom Manual"
    BUNDLE_ID="com.purevices.homeroom.manual"
    ASSET_NAME="Homeroom-Manual"
    EDITION_DIR="manual"
else
    APP_NAME="Homeroom"
    BUNDLE_ID="com.purevices.homeroom"
    ASSET_NAME="Homeroom-Orosa"
    EDITION_DIR="automatic"
fi

if [[ -n "$NOTARY_PROFILE" && -z "$SIGN_IDENTITY" ]]; then
    fail "--notarize-profile requires --sign with a Developer ID Application identity"
fi
if [[ -n "$PROJECT_IDENTITY" && -n "$SIGN_IDENTITY" ]]; then
    fail "choose one signing identity"
fi
if [[ -n "$INSTALLER_IDENTITY" && "$BUILD_PKG" -eq 0 ]]; then
    printf 'warning: --installer-sign has no effect without --pkg\n' >&2
fi

OUTPUT_DIR="$OUTPUT_BASE/$EDITION_DIR-v$VERSION"
WORK="$ROOT/dist/homeroom-build/macos/$EDITION_DIR-$VERSION-$ARCH_LABEL"
DASHBOARD="$ROOT/Homeroom/dist/desktop"
APP="$WORK/$APP_NAME.app"
DMG_NAME="$ASSET_NAME-$VERSION-macos-$ARCH_LABEL.dmg"
DMG="$OUTPUT_DIR/$DMG_NAME"
PKG_NAME="$ASSET_NAME-$VERSION-macos-$ARCH_LABEL.pkg"
PKG="$OUTPUT_DIR/$PKG_NAME"

rm -rf "$WORK"
mkdir -p "$WORK" "$OUTPUT_DIR"

printf 'Homeroom macOS build\n'
printf '  edition:  %s\n' "$EDITION"
printf '  version:  %s (%s)\n' "$VERSION" "$BUILD_NUMBER"
printf '  arch:     %s\n' "$ARCH_LABEL"
printf '  output:   %s\n\n' "$OUTPUT_DIR"

# 1. Dashboard ---------------------------------------------------------------

if [[ "$SKIP_DASHBOARD" -eq 0 ]]; then
    if [[ ! -f "$ROOT/Homeroom/node_modules/vite/package.json" ]]; then
        if [[ -f "$DASHBOARD/desktop.html" ]]; then
            printf 'warning: Homeroom/node_modules is missing; using the existing dashboard build\n' >&2
        else
            fail "install the frontend dependencies in Homeroom first (npm install), or pass --skip-dashboard with an existing build"
        fi
    else
        command -v node >/dev/null 2>&1 || fail "Node.js is required to build the dashboard"
        printf 'Building the dashboard...\n'
        (
            cd "$ROOT/Homeroom"
            node ./node_modules/vite/bin/vite.js build --config vite.desktop.config.ts
        )
    fi
fi

[[ -f "$DASHBOARD/desktop.html" ]] || fail "dashboard build is missing at $DASHBOARD"
if grep -Eq '(src|href)="/' "$DASHBOARD/desktop.html"; then
    fail "dashboard uses root-absolute asset URLs; rebuild it with Homeroom/vite.desktop.config.ts (base: \"./\")"
fi

# 2. Swift binary ------------------------------------------------------------

HOST_ARCH="$(uname -m)"
SLICES=()
FIXTURES=()
for slice in "${ARCHES[@]}"; do
    printf 'Compiling Homeroom for %s...\n' "$slice"
    SCRATCH="$WORK/swift-$slice"
    swift build \
        --package-path "$MAC_DIR" \
        --scratch-path "$SCRATCH" \
        -c release \
        --product Homeroom \
        --arch "$slice"
    BIN_DIR="$(swift build \
        --package-path "$MAC_DIR" \
        --scratch-path "$SCRATCH" \
        -c release \
        --arch "$slice" \
        --show-bin-path)"
    [[ -x "$BIN_DIR/Homeroom" ]] || fail "Swift build did not produce $BIN_DIR/Homeroom"
    cp "$BIN_DIR/Homeroom" "$WORK/Homeroom-$slice"
    SLICES+=("$WORK/Homeroom-$slice")
    if [[ "$BUILD_FIXTURE" -eq 1 ]]; then
        swift build --package-path "$MAC_DIR" --scratch-path "$SCRATCH" \
            -c release --arch "$slice" --product FakeTeams
        FIXTURES+=("$BIN_DIR/FakeTeams")
    fi
done

BINARY="$WORK/Homeroom"
if [[ "${#SLICES[@]}" -eq 1 ]]; then
    cp "${SLICES[0]}" "$BINARY"
else
    lipo -create -output "$BINARY" "${SLICES[@]}"
fi
chmod +x "$BINARY"
lipo "$BINARY" -verify_arch "${ARCHES[@]}"
if [[ "$BUILD_FIXTURE" -eq 1 ]]; then
    FIXTURE="$OUTPUT_DIR/FakeTeams"
    lipo -create "${FIXTURES[@]}" -output "$FIXTURE"
    chmod +x "$FIXTURE"
    codesign --force --sign - "$FIXTURE"
    lipo "$FIXTURE" -verify_arch "${ARCHES[@]}"
    lipo -archs "$FIXTURE"
fi
printf '\nBinary: '
file "$BINARY"

# 3. App bundle --------------------------------------------------------------

printf '\nAssembling %s...\n' "$APP_NAME"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/dashboard"
cp "$BINARY" "$APP/Contents/MacOS/Homeroom"
chmod +x "$APP/Contents/MacOS/Homeroom"
cp "$MAC_DIR/Resources/Info.plist" "$APP/Contents/Info.plist"
cp -R "$DASHBOARD"/. "$APP/Contents/Resources/dashboard/"
printf 'APPL????' > "$APP/Contents/PkgInfo"

PLIST="$APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$PLIST"
plutil -replace CFBundleName -string "$APP_NAME" "$PLIST"
plutil -replace CFBundleDisplayName -string "$APP_NAME" "$PLIST"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$PLIST"
plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$PLIST"
plutil -replace HomeroomEdition -string "$EDITION" "$PLIST"
if [[ "$EDITION" == "manual" ]]; then
    plutil -replace LSUIElement -bool false "$PLIST"
fi
plutil -lint "$PLIST" >/dev/null

if [[ -f "$MAC_DIR/Resources/AppIcon.png" ]]; then
    ICONSET="$WORK/AppIcon.iconset"
    mkdir -p "$ICONSET"
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" "$MAC_DIR/Resources/AppIcon.png" \
            --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
        double=$((size * 2))
        sips -z "$double" "$double" "$MAC_DIR/Resources/AppIcon.png" \
            --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

if [[ "$INCLUDE_LOCAL_CONFIG" -eq 1 ]]; then
    SEED="$ROOT/dist/meeting-links.local.json"
    CALENDAR="$ROOT/dist/calendar.local.json"
    [[ -f "$SEED" ]] || fail "--include-meeting-links was requested but $SEED is missing"
    cp "$SEED" "$APP/Contents/Resources/meeting-links.local.json"
    if [[ -f "$CALENDAR" ]]; then
        cp "$CALENDAR" "$APP/Contents/Resources/calendar.local.json"
    fi
    printf 'Included local meeting links and calendar overrides.\n'
fi

# 4. Checks and signing ------------------------------------------------------

if [[ "$ARCH_LABEL" == "universal" || "$ARCH_LABEL" == "$HOST_ARCH" ]]; then
    printf '\nRunning the packaged self-test...\n'
    "$APP/Contents/MacOS/Homeroom" --self-test "$WORK/self-test.txt"
    cat "$WORK/self-test.txt"
    printf '\n'
    "$APP/Contents/MacOS/Homeroom" --version
else
    printf '\nSkipping the self-test: the %s build cannot run on this %s host without emulation.\n' \
        "$ARCH_LABEL" "$HOST_ARCH"
fi

xattr -cr "$APP"
if [[ -n "$PROJECT_IDENTITY" ]]; then
    printf '\nSigning with the Homeroom project certificate...\n'
    codesign --force --options runtime --timestamp=none --sign "$PROJECT_IDENTITY" "$APP"
    codesign -d -r- "$APP" 2>&1 | grep -i "$PROJECT_IDENTITY"
elif [[ -n "$SIGN_IDENTITY" ]]; then
    printf '\nSigning with %s...\n' "$SIGN_IDENTITY"
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
    printf '\nAd-hoc signing (no Developer ID supplied)...\n'
    codesign --force --sign - "$APP"
fi
codesign --verify --deep --strict --verbose=2 "$APP"
printf '\nSignature:\n'
codesign -dv --verbose=4 "$APP" 2>&1 | sed -n '1,12p'

if [[ -n "$SIGN_IDENTITY" ]]; then
    if ! spctl --assess --type execute --verbose=2 "$APP" >/dev/null 2>&1; then
        printf 'note: the app is signed but not notarized yet; Gatekeeper assessment will pass after notarization\n' >&2
    fi
fi

# 5. DMG ---------------------------------------------------------------------

printf '\nCreating the DMG...\n'
DMG_STAGE="$WORK/dmg"
mkdir -p "$DMG_STAGE"
cp -R "$APP" "$DMG_STAGE/"
ln -s /Applications "$DMG_STAGE/Applications"
rm -f "$DMG"
hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$DMG_STAGE" \
    -ov -format UDZO \
    "$DMG" >/dev/null
printf 'Created %s\n' "$DMG"

# 6. Optional PKG ------------------------------------------------------------

PKG_CREATED=0
if [[ "$BUILD_PKG" -eq 1 ]]; then
    printf '\nCreating the PKG...\n'
    PKG_ROOT="$WORK/pkgroot"
    mkdir -p "$PKG_ROOT/Applications"
    cp -R "$APP" "$PKG_ROOT/Applications/"
    UNSIGNED_PKG="$WORK/unsigned.pkg"
    pkgbuild \
        --root "$PKG_ROOT" \
        --identifier "$BUNDLE_ID.pkg" \
        --version "$VERSION" \
        --install-location "/" \
        --ownership recommended \
        "$UNSIGNED_PKG" >/dev/null

    rm -f "$PKG"
    if [[ -n "$INSTALLER_IDENTITY" ]]; then
        productbuild --package "$UNSIGNED_PKG" --sign "$INSTALLER_IDENTITY" "$PKG" >/dev/null
    else
        cp "$UNSIGNED_PKG" "$PKG"
    fi
    PKG_CREATED=1
    printf 'Created %s\n' "$PKG"
fi

# 7. Notarization ------------------------------------------------------------

if [[ -n "$NOTARY_PROFILE" ]]; then
    printf '\nSubmitting to the Apple notary service...\n'
    ARTIFACTS=("$DMG")
    if [[ "$PKG_CREATED" -eq 1 ]]; then
        if [[ -n "$INSTALLER_IDENTITY" ]]; then
            ARTIFACTS+=("$PKG")
        else
            printf 'warning: skipping PKG notarization because it is not signed with a Developer ID Installer identity\n' >&2
        fi
    fi
    for artifact in "${ARTIFACTS[@]}"; do
        xcrun notarytool submit "$artifact" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$artifact"
        xcrun stapler validate "$artifact"
    done
fi

# 8. Checksums ---------------------------------------------------------------

(
    cd "$OUTPUT_DIR"
    shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256"
    if [[ "$PKG_CREATED" -eq 1 ]]; then
        shasum -a 256 "$PKG_NAME" > "$PKG_NAME.sha256"
    fi
)

printf '\nDone.\n'
printf '  app: %s\n' "$APP"
printf '  dmg: %s\n' "$DMG"
if [[ "$PKG_CREATED" -eq 1 ]]; then
    printf '  pkg: %s\n' "$PKG"
fi
printf '\nThe app uses ~/Library/Application Support/Classbell and ~/Library/Logs/Classbell.\n'
if [[ -z "$SIGN_IDENTITY" ]]; then
    printf 'This app is not notarized by Apple. Check Privacy & Security on first launch.\n'
fi
