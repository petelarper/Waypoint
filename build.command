#!/bin/bash
# Builds Waypoint.app and Waypoint.dmg on your Mac.
set -e
cd "$(dirname "$0")"
echo "1/5 Installing build tools..."
"${PYTHON:-python3}" -m venv .buildvenv
./.buildvenv/bin/pip install -q --upgrade pip
./.buildvenv/bin/pip install -q pymobiledevice3 pywebview pyinstaller

echo "2/5 Downloading the map library..."
mkdir -p web/vendor build
for f in js css; do
  curl -fsSL "https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.min.$f" -o "web/vendor/leaflet.$f"
done

echo "3/5 Making the icon..."
rm -rf build/icon.iconset && mkdir build/icon.iconset
for s in 16 32 128 256 512; do
  sips -z $s $s icon.png --out "build/icon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) icon.png --out "build/icon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns build/icon.iconset -o build/icon.icns

echo "4/5 Building the app (a few minutes)..."
COLLECT=()
for p in pymobiledevice3 pykdebugparser developer_disk_image ipsw_parser pycrashreport pyimg4 apple_compress readchar certifi; do
  COLLECT+=(--collect-all "$p")
done
# Libraries load data files at run time that PyInstaller cannot detect, so include all of them
for p in $(./.buildvenv/bin/python - <<'PY'
import importlib.util
from importlib.metadata import packages_distributions
skip = {"pip", "setuptools", "PyInstaller", "_pyinstaller_hooks_contrib", "altgraph", "macholib", "_distutils_hack"}
for name in sorted(packages_distributions()):
    if name.isidentifier() and name not in skip:
        spec = importlib.util.find_spec(name)
        if spec and spec.submodule_search_locations is not None:
            print(name)
PY
); do
  COLLECT+=(--collect-data "$p")
done
./.buildvenv/bin/pyinstaller --noconfirm --windowed --name Waypoint \
  --icon "$PWD/build/icon.icns" --add-data "$PWD/web:web" --add-data "$PWD/version.txt:." --specpath build \
  --osx-bundle-identifier local.waypoint \
  --recursive-copy-metadata pymobiledevice3 "${COLLECT[@]}" \
  --paths "$PWD" --log-level WARN launcher.py
echo "Checking the packaged app..."
rm -f "$HOME/Library/Application Support/Waypoint/selftest.ok"
dist/Waypoint.app/Contents/MacOS/Waypoint --selftest || true
if [ ! -f "$HOME/Library/Application Support/Waypoint/selftest.ok" ]; then
  echo "The app built but failed its check. Send the messages above to get it fixed."; exit 1
fi

[ -n "$SKIP_DMG" ] && exit 0   # the installer only needs the app
echo "5/5 Making the DMG..."
rm -rf build/dmg Waypoint.dmg && mkdir build/dmg
cp -R dist/Waypoint.app build/dmg/
ln -s /Applications build/dmg/Applications
hdiutil create -volname Waypoint -srcfolder build/dmg -ov -format UDZO Waypoint.dmg >/dev/null
echo "Done: $PWD/Waypoint.dmg"
open -R Waypoint.dmg
