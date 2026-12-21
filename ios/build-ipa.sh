#!/bin/bash
# Builds an unsigned WaypointGo.ipa. Waypoint on the Mac signs it with your Apple ID when it installs it.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"
[ -f Vendor/idevice/libidevice_ffi.a ] || ./build-idevice.sh
[ -f Vendor/em_proxy/libem_proxy.a ] || ./build-emproxy.sh
[ -f Vendor/sign/libwaypoint_sign.a ] || ./build-sign.sh
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen generate
rm -rf .build/xcode Payload WaypointGo.ipa
xcodebuild -project WaypointGo.xcodeproj -scheme WaypointGo -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath .build/xcode \
  CODE_SIGNING_ALLOWED=NO WAYPOINT_BUILT="$(date +%s)" MARKETING_VERSION="$(tr -d '[:space:]' < ../version.txt)" build
mkdir Payload
cp -R .build/xcode/Build/Products/Release-iphoneos/WaypointGo.app Payload/
zip -qry WaypointGo.ipa Payload
rm -rf Payload
ls -lh WaypointGo.ipa
