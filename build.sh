#!/usr/bin/env bash
# Builds NotesCal and wraps it in a signed .app bundle.
# Permission prompts (Calendar / Automation / Notifications) only work for a
# real app bundle with Info.plist + proper codesign.
#
# Default: ad-hoc signature (no Apple Developer account required).
# Works on the build machine. Other Macs install it with install.sh (which can
# also build it there with --source) — see README “Running it on another Mac”.
#
# Optional paid identity for notarized distribution:
#   export CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
#   ./build.sh
#
# Options:
#   --run   open the app after building
#   --dist  build for both Apple silicon and Intel and zip the app into
#           build/NotesCal.zip, the file install.sh downloads from a release
set -euo pipefail
cd "$(dirname "$0")"

APP="build/NotesCal.app"
ZIP="build/NotesCal.zip"
IDENTITY="${CODESIGN_IDENTITY:--}"   # "-" = ad-hoc

RUN=0 DIST=0
for arg in "$@"; do
    case "$arg" in
        --run) RUN=1 ;;
        --dist) DIST=1 ;;
        *) echo "usage: ./build.sh [--run] [--dist]" >&2; exit 2 ;;
    esac
done

# With only the Command Line Tools (no full Xcode), SwiftPM passes two library
# search paths that don't exist and the linker warns about them. They're
# harmless, so hide just those two lines; every other warning/error still shows.
build() {
    swift build -c release "$@" 2>&1 | {
        grep -v -E "ld: warning: search path '/Library/Developer/CommandLineTools/Developer/(usr/lib|Library/Frameworks)' not found" || true
    }
}

if [[ $DIST == 1 ]]; then
    # One binary for both kinds of Mac. Each architecture gets its own build
    # folder: SwiftPM puts both in the same output folder otherwise.
    BIN="build/NotesCal-universal"
    mkdir -p build
    for arch in arm64 x86_64; do
        build --triple "$arch-apple-macosx14.0" --scratch-path ".build/$arch"
    done
    lipo -create -output "$BIN" \
        "$(swift build -c release --triple arm64-apple-macosx14.0 --scratch-path .build/arm64 --show-bin-path)/NotesCal" \
        "$(swift build -c release --triple x86_64-apple-macosx14.0 --scratch-path .build/x86_64 --show-bin-path)/NotesCal"
else
    build
    BIN="$(swift build -c release --show-bin-path)/NotesCal"
fi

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
    echo "  Other Macs should install it with install.sh (see README → “Running it on another Mac”)."
fi

if [[ $DIST == 1 ]]; then
    # ditto keeps the bundle's permissions and signature intact; zip -r can't
    # be trusted to.
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
    echo
    echo "Packaged $ZIP ($(lipo -archs "$APP/Contents/MacOS/NotesCal"))"
fi

if [[ $RUN == 1 ]]; then
    open "$APP"
fi
