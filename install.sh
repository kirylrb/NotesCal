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
        echo "then run:  $INSTALL_LINE -s -- --source"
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

# Opens the app and waits to see that it's running: 10 seconds, or as many
# half-second checks as the second argument says.
launches() {
    open "$1" 2>/dev/null || return 1
    for (( i = 0; i < ${2:-20}; i++ )); do
        is_running && return 0
        sleep 0.5
    done
    return 1
}

# Replaces any installed copy with $tmp/$APP and clears download marks (curl
# doesn't add the quarantine flag, but something else might have).
install_app() {
    quit_running_copy
    rm -rf "${dest:?}/$APP"
    ditto "$tmp/$APP" "$dest/$APP"
    xattr -cr "$dest/$APP" 2>/dev/null || true
    echo "Installed NotesCal in $dest."
}

# The last resort needs the user: Gatekeeper's Open Anyway can't be clicked
# from a script, and turning Gatekeeper off for the whole Mac would expose
# every other app, so this script never does that. It opens the right pane
# and, when there's a terminal to ask in, waits there and starts NotesCal
# itself, so the user doesn't have to find the app afterwards.
explain_open_anyway() {
    {
        echo
        echo "NotesCal is installed in $dest but macOS didn't let it start."
        echo "  1. If a message about NotesCal is showing, click Done (not Move to Trash)."
        echo "  2. In System Settings → Privacy & Security (opening now), scroll down to"
        echo "     the message about NotesCal, click Open Anyway and enter your password."
    } >&2
    open "x-apple.systempreferences:com.apple.preference.security?General" 2>/dev/null || true

    # stdin is this script when it's piped from curl, so ask on the terminal.
    # No terminal (run from another program): the steps above are all we can do.
    if ! { exec 3</dev/tty; } 2>/dev/null; then
        exit 1
    fi
    echo "  3. Come back here and press Return; NotesCal then starts, and macOS asks"
    echo "     once more: click Open."
    read -r -u 3 _ || exit 1
    exec 3<&-
    # A minute, as the user still has to click Open in macOS's question.
    if launches "$dest/$APP" 120; then
        echo "NotesCal is running."
        return 0
    fi
    echo "NotesCal still didn't start. Open it from $dest once you've clicked Open Anyway." >&2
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

    # Global, not local: the helpers above use them, and the EXIT trap runs
    # after main has returned.
    dest="/Applications"
    if [[ ! -w "$dest" ]]; then
        dest="$HOME/Applications"
        mkdir -p "$dest"
    fi
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT

    if [[ $source == 1 ]]; then
        build_from_source
        install_app
        launches "$dest/$APP" || explain_open_anyway
        return
    fi

    # Try every way that needs no clicks, from quickest to slowest.
    fetch_release
    install_app
    launches "$dest/$APP" && return

    echo "macOS didn't start the downloaded app. Signing it again on this Mac…"
    codesign --force --deep --sign - --options runtime --preserve-metadata=entitlements \
        "$dest/$APP" >/dev/null 2>&1 || true
    xattr -cr "$dest/$APP" 2>/dev/null || true
    launches "$dest/$APP" && return

    echo "Still blocked. Building NotesCal on this Mac instead, which macOS never blocks…"
    rm -rf "${tmp:?}/$APP"
    build_from_source
    install_app
    launches "$dest/$APP" || explain_open_anyway
}

main "$@"
