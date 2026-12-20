#!/bin/bash
# Builds the on-iPhone signer (ios/sign) into ios/Vendor/sign. It is compiled as a member of a
# pinned Impactor checkout, so it uses Impactor's own lock file and patches.
set -euo pipefail
IMPACTOR_COMMIT="${IMPACTOR_COMMIT:-2ba32ea43246bd4db0265eb3120d3c72e39f5b22}"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${WORK:-$HERE/.build/impactor-ios}"
mkdir -p "$WORK"
if [ ! -d "$WORK/.git" ]; then
  git -C "$WORK" init -q
  git -C "$WORK" remote add origin https://github.com/claration/Impactor
fi
git -C "$WORK" fetch -q --depth 1 origin "$IMPACTOR_COMMIT"
git -C "$WORK" checkout -q -f FETCH_HEAD
(cd "$WORK" && python3 "$HERE/patches/impactor.py")
rm -rf "$WORK/apps/waypoint_sign"
cp -R "$HERE/sign" "$WORK/apps/waypoint_sign"
python3 - "$WORK/Cargo.toml" <<'PY'
import sys
path = sys.argv[1]
text = open(path).read()
if '"apps/waypoint_sign"' not in text:
    text = text.replace('"apps/plumesign",', '"apps/plumesign",\n    "apps/waypoint_sign",', 1)
    assert '"apps/waypoint_sign"' in text, "could not add waypoint_sign to the workspace"
open(path, "w").write(text)
PY
TARGET="${TARGET:-aarch64-apple-ios}"
SDK="${SDK:-iphoneos}"
rustup target add "$TARGET"
cd "$WORK"
# A static library keeps its exported symbols only if it is not stripped.
CARGO_PROFILE_RELEASE_STRIP=none CARGO_PROFILE_RELEASE_DEBUG=0 CARGO_PROFILE_RELEASE_INCREMENTAL=false \
BINDGEN_EXTRA_CLANG_ARGS="--sysroot=$(xcrun --sdk "$SDK" --show-sdk-path)" \
IPHONEOS_DEPLOYMENT_TARGET=17.0 \
  cargo build --release -p waypoint_sign --target "$TARGET"
cp "$HERE/sign/waypoint_sign.h" "$HERE/Vendor/sign/waypoint_sign.h"
cp "$WORK/target/$TARGET/release/libwaypoint_sign.a" "$HERE/Vendor/sign/"
ls -lh "$HERE/Vendor/sign/libwaypoint_sign.a"
