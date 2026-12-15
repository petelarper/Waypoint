#!/bin/bash
# Waypoint installer: downloads the newest version, builds it and puts it in Applications.
# Everything is inside main() so a half-downloaded script does nothing.

fail() { printf '\n%s\n' "$1" >&2; exit 1; }
say() { printf '\n%s\n' "$1"; }

find_python() {
  for p in python3 python3.14 python3.13 python3.12 python3.11 python3.10 \
           /opt/homebrew/bin/python3 /usr/local/bin/python3; do
    if command -v "$p" >/dev/null 2>&1 &&
       "$p" -c 'import sys, venv; sys.exit(sys.version_info < (3, 10))' </dev/null >/dev/null 2>&1; then
      command -v "$p"
      return 0
    fi
  done
  return 1
}

main() {
  set -e
  [ "$(uname)" = "Darwin" ] || fail "Waypoint only runs on macOS."
  PYTHON="$(find_python)" || fail "Waypoint needs Python 3.10 or newer.
Install it from https://www.python.org/downloads/macos/ and run this command again."
  if pgrep -f "Waypoint.app/Contents/MacOS/Waypoint" >/dev/null 2>&1; then
    fail "Waypoint is open. Quit it (Cmd+Q) and run this command again."
  fi

  WORK="$(mktemp -d)"
  trap 'rm -rf "$WORK"' EXIT

  say "Downloading the newest Waypoint..."
  URL="${WAYPOINT_ZIP_URL:-https://github.com/petelarper/Waypoint/archive/refs/heads/main.zip}"
  curl -fsSL "$URL" -o "$WORK/waypoint.zip" </dev/null || fail "Download failed. Check your internet connection."
  unzip -q "$WORK/waypoint.zip" -d "$WORK/src" </dev/null
  SOURCE="$(echo "$WORK"/src/*)"
  VERSION="$(cat "$SOURCE/version.txt")"

  say "Building Waypoint $VERSION. This takes a few minutes."
  PYTHON="$PYTHON" SKIP_DMG=1 bash "$SOURCE/build.command" </dev/null ||
    fail "The build failed. Copy the messages above into a GitHub issue."

  DEST="${WAYPOINT_APP_DIR:-/Applications}"
  [ -w "$DEST" ] || DEST="$HOME/Applications"
  mkdir -p "$DEST"
  rm -rf "$DEST/Waypoint.app"
  cp -R "$SOURCE/dist/Waypoint.app" "$DEST/"

  say "Installed Waypoint $VERSION in $DEST."
  echo "Plug in your iPhone, unlock it and tap Trust. It updates itself from now on."
  [ -n "$WAYPOINT_NO_OPEN" ] || open "$DEST/Waypoint.app"
}

main "$@"
