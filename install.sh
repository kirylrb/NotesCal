#!/bin/bash
# Installs NotesCal into /Applications (or ~/Applications when /Applications
# isn't writable) and opens it:
#
#   curl -fsSL https://raw.githubusercontent.com/kirylrb/NotesCal/main/install.sh | bash
#
# Run it again to update. Two ways to get the app:
#
#   (default)  download the latest release. The app is ad hoc signed, not
#              notarized: macOS only checks notarization for files a browser or
#              chat app marks as downloaded, and curl doesn't mark them, so it
#              opens without the "can't be verified" block.
#   --source   build it on this Mac from the source code instead. An app built
#              on the Mac it runs on is never blocked, so this is the fallback
#              when the downloaded app won't open. It needs Apple's free
#              Command Line Tools and takes a few minutes:
#
#   curl -fsSL https://raw.githubusercontent.com/kirylrb/NotesCal/main/install.sh | bash -s -- --source
#
# Either way you're trusting this script and what it fetches; both are in the
# public repository for you to read first.
set -euo pipefail

REPO="kirylrb/NotesCal"
APP="NotesCal.app"
BUNDLE_ID="com.example.NotesCal"
INSTALL_LINE="curl -fsSL https://raw.githubusercontent.com/$REPO/main/install.sh | bash"

# Downloads the release zip into $tmp and unpacks it.
fetch_release() {
    local url="${NOTESCAL_ZIP_URL:-https://github.com/$REPO/releases/latest/download/NotesCal.zip}"
    echo "Downloading NotesCal…"
    curl -fL --progress-bar -o "$tmp/NotesCal.zip" "$url"
    ditto -x -k "$tmp/NotesCal.zip" "$tmp"
    if [[ ! -d "$tmp/$APP" ]]; then
        echo "The download doesn't contain $APP." >&2
        exit 1
    fi
    if ! codesign --verify --deep --strict "$tmp/$APP" 2>/dev/null; then
        echo "The downloaded app's signature doesn't check out; not installing it." >&2
        echo "Try building it on this Mac instead:  $INSTALL_LINE -s -- --source" >&2
        exit 1
    fi
}

# Downloads the source code into $tmp, builds the app there with build.sh and
# moves it to $tmp/$APP.
build_from_source() {
    if ! xcrun --find swift >/dev/null 2>&1; then
        echo "Building NotesCal needs Apple's free Command Line Tools."
        echo "A window opens to install them: click Install, wait until it finishes,"
        echo "then run this same line again."
        xcode-select --install >/dev/null 2>&1 || true
        exit 1
    fi
    local ref="${NOTESCAL_REF:-main}"
    echo "Downloading the NotesCal source code…"
    curl -fL --progress-bar -o "$tmp/src.tar.gz" "https://github.com/$REPO/archive/$ref.tar.gz"
    mkdir "$tmp/src"
    tar -xzf "$tmp/src.tar.gz" -C "$tmp/src" --strip-components 1
    echo "Building NotesCal (a few minutes)…"
    (cd "$tmp/src" && ./build.sh)
    mv "$tmp/src/build/$APP" "$tmp/$APP"
}

# Only this user's copy: another account on the Mac may be running its own.
# ps rather than pgrep -u, which finds nothing in some sandboxed shells; grep
# without -q reads to the end, so ps doesn't die of SIGPIPE under pipefail.
is_running() {
    ps -x -U "$(id -u)" -o comm= | grep -E '(^|/)NotesCal$' >/dev/null
}

quit_running_copy() {
    is_running || return 0
    echo "Quitting NotesCal…"
    osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
    for _ in {1..20}; do
        is_running || return 0
        sleep 0.25
    done
}

# Opens the app and waits a few seconds to see that it's running. When macOS
# refuses it, says what to do next instead of leaving the user with a dialog.
open_and_check() {
    local path="$1" source="$2"
    if open "$path" 2>/dev/null; then
        for _ in {1..20}; do
            is_running && return 0
            sleep 0.5
        done
    fi
    {
        echo
        echo "NotesCal is installed in $path but didn't start."
        echo "If macOS showed a message that it can't open or verify NotesCal:"
        echo "  1. Click Done (not Move to Trash)."
        echo "  2. Open System Settings → Privacy & Security, scroll down to the"
        echo "     message about NotesCal and click Open Anyway, then enter your password."
        if [[ $source == 0 ]]; then
            echo "Or build it on this Mac instead, which macOS never blocks:"
            echo "  $INSTALL_LINE -s -- --source"
        fi
    } >&2
    exit 1
}

# Everything runs from main, so a partly downloaded script does nothing.
main() {
    local source=0
    for arg in "$@"; do
        case "$arg" in
            --source) source=1 ;;
            *) echo "usage: install.sh [--source]" >&2; exit 2 ;;
        esac
    done

    local version major
    version="$(sw_vers -productVersion)"
    major="${version%%.*}"
    if (( major < 14 )); then
        echo "NotesCal needs macOS 14 or later. This Mac has macOS $version." >&2
        exit 1
    fi

    local dest="/Applications"
    if [[ ! -w "$dest" ]]; then
        dest="$HOME/Applications"
        mkdir -p "$dest"
    fi

    # Global, not local: the EXIT trap runs after main has returned.
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT

    if [[ $source == 1 ]]; then
        build_from_source
    else
        fetch_release
    fi

    quit_running_copy
    rm -rf "${dest:?}/$APP"
    ditto "$tmp/$APP" "$dest/$APP"
    # curl doesn't add the quarantine flag; clear it and any other download
    # marks anyway in case something did.
    xattr -cr "$dest/$APP" 2>/dev/null || true

    echo "Installed NotesCal in $dest."
    open_and_check "$dest/$APP" "$source"
}

main "$@"
