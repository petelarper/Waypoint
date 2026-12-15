#!/bin/bash
# Waypoint installer: downloads the prebuilt app and puts it in Applications.
# No Python needed. If no prebuilt app exists for this Mac, it builds from source instead.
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

install_prebuilt() {
  local url mnt dest
  url="${WAYPOINT_DMG_URL:-https://github.com/petelarper/Waypoint/releases/latest/download/Waypoint.dmg}"
  mnt="$WORK/mnt"
  say "Downloading Waypoint..."
  curl -fSL --progress-bar "$url" -o "$WORK/Waypoint.dmg" </dev/null || return 1
  mkdir -p "$mnt"
  hdiutil attach "$WORK/Waypoint.dmg" -nobrowse -readonly -quiet -mountpoint "$mnt" || return 1
  if [ ! -d "$mnt/Waypoint.app" ]; then
    hdiutil detach "$mnt" -quiet -force >/dev/null 2>&1
    return 1
  fi
  dest="${WAYPOINT_APP_DIR:-/Applications}"
  [ -w "$dest" ] || dest="$HOME/Applications"
  mkdir -p "$dest"
  rm -rf "$dest/Waypoint.app"
  if ! cp -R "$mnt/Waypoint.app" "$dest/"; then
    hdiutil detach "$mnt" -quiet -force >/dev/null 2>&1
    return 1
  fi
  hdiutil detach "$mnt" -quiet >/dev/null 2>&1 || hdiutil detach "$mnt" -quiet -force >/dev/null 2>&1
  # Files fetched with curl are not flagged by macOS, but clear the flag in case.
  xattr -dr com.apple.quarantine "$dest/Waypoint.app" >/dev/null 2>&1
  INSTALLED_IN="$dest"
  return 0
}

build_from_source() {
  local python url source version dest
  python="$(find_python)" || fail "No prebuilt Waypoint is available for this Mac, so it has to be built, and that needs Python 3.10 or newer.
Install it from https://www.python.org/downloads/macos/ and run this command again."
  say "Downloading the source..."
  url="${WAYPOINT_ZIP_URL:-https://github.com/petelarper/Waypoint/archive/refs/heads/main.zip}"
  curl -fsSL "$url" -o "$WORK/waypoint.zip" </dev/null || fail "Download failed. Check your internet connection."
  unzip -q "$WORK/waypoint.zip" -d "$WORK/src" </dev/null
  source="$(echo "$WORK"/src/*)"
  version="$(cat "$source/version.txt")"
  say "Building Waypoint $version. This takes a few minutes."
  PYTHON="$python" SKIP_DMG=1 bash "$source/build.command" </dev/null ||
    fail "The build failed. Copy the messages above into a GitHub issue."
  dest="${WAYPOINT_APP_DIR:-/Applications}"
  [ -w "$dest" ] || dest="$HOME/Applications"
  mkdir -p "$dest"
  rm -rf "$dest/Waypoint.app"
  cp -R "$source/dist/Waypoint.app" "$dest/"
  INSTALLED_IN="$dest"
}

main() {
  set -e
  [ "$(uname)" = "Darwin" ] || fail "Waypoint only runs on macOS."
  if pgrep -f "Waypoint.app/Contents/MacOS/Waypoint" >/dev/null 2>&1; then
    fail "Waypoint is open. Quit it (Cmd+Q) and run this command again."
  fi

  WORK="$(mktemp -d)"
  trap 'hdiutil detach "$WORK/mnt" -quiet -force >/dev/null 2>&1; rm -rf "$WORK"' EXIT

  if [ -z "$WAYPOINT_FROM_SOURCE" ] && [ "$(uname -m)" = "arm64" ]; then
    install_prebuilt || say "No prebuilt app could be downloaded, so it will be built from source instead."
  fi
  [ -n "$INSTALLED_IN" ] || build_from_source

  say "Installed Waypoint in $INSTALLED_IN."
  echo "Plug in your iPhone, unlock it and tap Trust. It updates itself from now on."
  [ -n "$WAYPOINT_NO_OPEN" ] || open "$INSTALLED_IN/Waypoint.app"
}

main "$@"
