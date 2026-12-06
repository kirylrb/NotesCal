#!/usr/bin/env bash
# Builds NotesCal and runs the end-to-end UI tests (UITests/DragDropUITests.swift)
# against it in UI-test mode: fixture data, no access to your Calendar, Notes or
# Reminders, and your settings are left alone.
#
# The mouse is driven for real, so don't touch it while the tests run (~20s).
# Needs Accessibility permission for the terminal (or CI runner) running this.
set -euo pipefail
cd "$(dirname "$0")/.."

SCRATCH="${SCRATCH:-.build-uitests}"
swift build --scratch-path "$SCRATCH"
BIN="$(swift build --scratch-path "$SCRATCH" --show-bin-path)/NotesCal"

mkdir -p "$SCRATCH/uitests"
swiftc -swift-version 5 -O UITests/DragDropUITests.swift -o "$SCRATCH/uitests/DragDropUITests"
"$SCRATCH/uitests/DragDropUITests" "$BIN"
