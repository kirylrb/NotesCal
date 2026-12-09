#!/bin/bash
# Installs the latest NotesCal release into /Applications (or ~/Applications
# when /Applications isn't writable) and opens it:
#
#   curl -fsSL https://raw.githubusercontent.com/kirylrb/NotesCal/main/install.sh | bash
#
# Run it again to update. The app is ad hoc signed, not notarized: macOS only
# checks notarization for files a browser or chat app marks as downloaded, and
# curl doesn't mark them, so the app opens without the "can't be verified"
# block. That also means you're trusting this script and the release it
# fetches; both are in the public repository for you to read first.
set -euo pipefail

# Everything runs from main, so a partly downloaded script does nothing.
main() {
    local repo="kirylrb/NotesCal"
    local url="${NOTESCAL_ZIP_URL:-https://github.com/$repo/releases/latest/download/NotesCal.zip}"
    local app="NotesCal.app"
    local bundle_id="com.example.NotesCal"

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

    echo "Downloading NotesCal…"
    curl -fL --progress-bar -o "$tmp/NotesCal.zip" "$url"
    ditto -x -k "$tmp/NotesCal.zip" "$tmp"
    if [[ ! -d "$tmp/$app" ]]; then
        echo "The download doesn't contain $app." >&2
        exit 1
    fi
    if ! codesign --verify --deep --strict "$tmp/$app" 2>/dev/null; then
        echo "The downloaded app's signature doesn't check out; not installing it." >&2
        exit 1
    fi

    # Quit a running copy before replacing it.
    if pgrep -xq NotesCal; then
        echo "Quitting NotesCal…"
        osascript -e "tell application id \"$bundle_id\" to quit" >/dev/null 2>&1 || true
        for _ in {1..20}; do
            pgrep -xq NotesCal || break
            sleep 0.25
        done
    fi

    rm -rf "${dest:?}/$app"
    ditto "$tmp/$app" "$dest/$app"
    # curl doesn't add the quarantine flag; clear it anyway in case something did.
    xattr -dr com.apple.quarantine "$dest/$app" 2>/dev/null || true

    echo "Installed NotesCal in $dest."
    open "$dest/$app"
}

main "$@"
