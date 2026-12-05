#!/usr/bin/env bash
# Builds NotesCal and wraps it in a signed .app bundle.
# Permission prompts (Calendar / Automation / Notifications) only work for a
# real app bundle with Info.plist + proper codesign.
#
# Default: ad-hoc signature (no Apple Developer account required).
# Works on the build machine. On other Macs the recipient must clear the
# quarantine flag and use “Open Anyway” — see README “Run on another Mac”.
#
# Optional paid identity for notarized distribution:
#   export CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
#   ./build.sh
set -euo pipefail
cd "$(dirname "$0")"

APP="build/NotesCal.app"
IDENTITY="${CODESIGN_IDENTITY:--}"   # "-" = ad-hoc

# With only the Command Line Tools (no full Xcode), SwiftPM passes two library
# search paths that don't exist and the linker warns about them. They're
# harmless, so hide just those two lines; every other warning/error still shows.
swift build -c release 2>&1 | {
    grep -v -E "ld: warning: search path '/Library/Developer/CommandLineTools/Developer/(usr/lib|Library/Frameworks)' not found" || true
}
BIN="$(swift build -c release --show-bin-path)/NotesCal"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/NotesCal"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/PrivacyInfo.xcprivacy "$APP/Contents/Resources/PrivacyInfo.xcprivacy"

# Make the executable bit explicit
chmod +x "$APP/Contents/MacOS/NotesCal"

# Codesign strategy
# - Ad-hoc ("-"): no timestamp, no deep notarization requirements.
#   Still apply Hardened Runtime + entitlements so sandbox / Notes temporary
#   exception / calendar entitlement are present.
# - Real identity: include --timestamp and --options runtime for notarization.
if [[ "$IDENTITY" == "-" ]]; then
    # Ad-hoc: sign the binary first, then the whole bundle (deep).
    # --timestamp is omitted; Apple timestamp servers reject pure ad-hoc.
    codesign --force --sign - \
        --options runtime \
        --entitlements Resources/NotesCal.entitlements \
        "$APP/Contents/MacOS/NotesCal"
    codesign --force --sign - \
        --options runtime \
        --entitlements Resources/NotesCal.entitlements \
        --deep \
        "$APP"
else
    # Developer ID / distribution identity
    codesign --force --sign "$IDENTITY" \
        --options runtime \
        --entitlements Resources/NotesCal.entitlements \
        --timestamp \
        --deep \
        "$APP" || \
    codesign --force --sign "$IDENTITY" \
        --options runtime \
        --entitlements Resources/NotesCal.entitlements \
        --deep \
        "$APP"
fi

# Quick sanity check
codesign -dv --verbose=2 "$APP" 2>&1 | head -20 || true
echo
echo "Built $APP"
echo "  identity : $IDENTITY"
if [[ "$IDENTITY" == "-" ]]; then
    echo
    echo "  Ad-hoc signature. This Mac can run it directly."
    echo "  On any OTHER Mac the recipient must:"
    echo "    1. xattr -cr NotesCal.app"
    echo "    2. Right-click → Open  (or System Settings → Privacy & Security → Open Anyway)"
    echo "  Full instructions: see README.md  →  “Run on another Mac (no Developer account)”"
fi

if [[ "${1:-}" == "--run" ]]; then
    open "$APP"
fi
