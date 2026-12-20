#!/bin/bash
# Builds em_proxy for iPhone into ios/Vendor/em_proxy. Needs a Mac with Xcode and Rust.
set -euo pipefail
EMPROXY_COMMIT="${EMPROXY_COMMIT:-f7104143278a907305103de848dadbb4189fa7ea}"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${WORK:-$HERE/.build/em_proxy}"
mkdir -p "$WORK"
if [ ! -d "$WORK/.git" ]; then
  git -C "$WORK" init -q
  git -C "$WORK" remote add origin https://github.com/jkcoxson/em_proxy
fi
git -C "$WORK" fetch -q --depth 1 origin "$EMPROXY_COMMIT"
git -C "$WORK" checkout -q -f FETCH_HEAD
TARGET="${TARGET:-aarch64-apple-ios}"
rustup target add "$TARGET"
cd "$WORK"
IPHONEOS_DEPLOYMENT_TARGET=17.0 cargo build --release --lib --target "$TARGET"
cp "$WORK/target/$TARGET/release/libem_proxy.a" "$HERE/Vendor/em_proxy/"
echo "em_proxy built at $EMPROXY_COMMIT"
