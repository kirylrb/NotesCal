#!/usr/bin/env bash
# Rebuilds NotesCal and restarts it. Called in the background by the git hooks
# in .githooks/ after every commit, merge/pull and rebase/amend.
# Run it by hand any time: ./scripts/dev-reload.sh
# Log: build/reload.log
set -uo pipefail
cd "$(dirname "$0")/.."

APP_NAME="NotesCal"
APP="build/$APP_NAME.app"
LOCK="build/.reload.lock"
PENDING="build/.reload.pending"
mkdir -p build

# If a rebuild is already running, ask it to go again when it finishes
# (several commits in a row, e.g. a rebase, cause only one extra build).
if ! mkdir "$LOCK" 2>/dev/null; then
    touch "$PENDING"
    exit 0
fi
trap 'rmdir "$LOCK" 2>/dev/null' EXIT

notify() { osascript -e "display notification \"$1\" with title \"$APP_NAME dev reload\"" >/dev/null 2>&1 || true; }

while :; do
    rm -f "$PENDING"
    echo "=== $(date '+%F %T')  $(git log -1 --format='%h %s')"
    if ./build.sh; then
        pkill -x "$APP_NAME" 2>/dev/null
        for _ in {1..50}; do pgrep -x "$APP_NAME" >/dev/null || break; sleep 0.1; done
        pkill -9 -x "$APP_NAME" 2>/dev/null
        open "$APP"
        echo "--- relaunched"
    else
        echo "--- BUILD FAILED, previous version left running"
        notify "Build failed, see build/reload.log"
    fi
    [[ -e "$PENDING" ]] || break
done
