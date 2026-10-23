#!/usr/bin/env bash
# Builds NotesCal and wraps it in a signed .app bundle. macOS permission prompts
# (Calendar / Automation / Notifications) only work for a real app bundle with Info.plist.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/NotesCal.app"
# Ad-hoc by default. For distribution set e.g.:
#   export CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
# or:
#   export CODESIGN_IDENTITY="Apple Distribution: Your Name (TEAMID)"
IDENTITY="${CODESIGN_IDENTITY:--}"

# With only the Command Line Tools (no full Xcode), SwiftPM passes two library search
# paths that don't exist and the linker warns about them. They're harmless, so hide just
# those two lines; every other warning and error still shows, and a failed build still fails.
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

# Hardened Runtime is required for notarization. Ad-hoc still works for local runs.
codesign --force --sign "$IDENTITY" \
  --options runtime \
  --entitlements Resources/NotesCal.entitlements \
  --timestamp \
  "$APP" 2>/dev/null || \
codesign --force --sign "$IDENTITY" \
  --options runtime \
  --entitlements Resources/NotesCal.entitlements \
  "$APP"

echo "Built $APP (identity: $IDENTITY)"
if [[ "${1:-}" == "--run" ]]; then
    open "$APP"
fi
