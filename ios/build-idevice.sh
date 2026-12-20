#!/bin/bash
# Builds the idevice library for iPhone into ios/Vendor/idevice. Needs a Mac with Xcode and Rust.
set -euo pipefail
IDEVICE_COMMIT="${IDEVICE_COMMIT:-49e95846aede47a819177fcd51fcfbf92f1087a1}"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${WORK:-$HERE/.build/idevice}"
mkdir -p "$WORK"
if [ ! -d "$WORK/.git" ]; then
  git -C "$WORK" init -q
  git -C "$WORK" remote add origin https://github.com/jkcoxson/idevice
fi
git -C "$WORK" fetch -q --depth 1 origin "$IDEVICE_COMMIT"
git -C "$WORK" checkout -q -f FETCH_HEAD
rustup target add aarch64-apple-ios
cd "$WORK/ffi"
BINDGEN_EXTRA_CLANG_ARGS="--sysroot=$(xcrun --sdk iphoneos --show-sdk-path)" \
IPHONEOS_DEPLOYMENT_TARGET=17.0 \
  cargo build --release --target aarch64-apple-ios
cp idevice.h "$HERE/Vendor/idevice/idevice.h"
cp "$WORK/target/aarch64-apple-ios/release/libidevice_ffi.a" "$HERE/Vendor/idevice/"
echo "idevice built at $IDEVICE_COMMIT"
