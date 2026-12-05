#!/bin/bash
#
# Builds idevice's C interface (https://github.com/jkcoxson/idevice, MIT) for
# iOS and the iOS simulator and packages it as IDevice/IDevice.xcframework.
# Bridge uses it to reach the iPhone's own Music library through LocalDevVPN.
# Run this before `xcodegen generate`. Needs a Mac with Xcode; installs Rust
# through rustup when cargo is missing.
#
# To upgrade, change IDEVICE_COMMIT. The result is reused while the commit is
# the same (the stamp file records it), so CI can cache the IDevice folder.

set -euo pipefail

IDEVICE_COMMIT="49e95846aede47a819177fcd51fcfbf92f1087a1"
DEPLOYMENT_TARGET="26.0"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/IDevice"
STAMP="$DEST/.version"

if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$IDEVICE_COMMIT" ] \
    && [ -d "$DEST/IDevice.xcframework" ]; then
    echo "idevice $IDEVICE_COMMIT already present."
    exit 0
fi

if ! command -v cargo >/dev/null 2>&1; then
    if [ -x "$HOME/.cargo/bin/cargo" ]; then
        export PATH="$HOME/.cargo/bin:$PATH"
    else
        curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
            | sh -s -- -y --profile minimal
        export PATH="$HOME/.cargo/bin:$PATH"
    fi
fi
rustup target add aarch64-apple-ios aarch64-apple-ios-sim

SRC="${IDEVICE_SRC:-$(mktemp -d)/idevice}"
if [ ! -d "$SRC/.git" ]; then
    git init --quiet "$SRC"
    git -C "$SRC" remote add origin https://github.com/jkcoxson/idevice.git
fi
git -C "$SRC" fetch --quiet --depth 1 origin "$IDEVICE_COMMIT"
git -C "$SRC" checkout --quiet --force FETCH_HEAD

cd "$SRC/ffi"

BINDGEN_EXTRA_CLANG_ARGS="--sysroot=$(xcrun --sdk iphoneos --show-sdk-path)" \
IPHONEOS_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" \
RUSTFLAGS="-C link-arg=-miphoneos-version-min=$DEPLOYMENT_TARGET" \
    cargo build --release --locked --target aarch64-apple-ios

BINDGEN_EXTRA_CLANG_ARGS="--sysroot=$(xcrun --sdk iphonesimulator --show-sdk-path)" \
IPHONEOS_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" \
RUSTFLAGS="-C link-arg=-mios-simulator-version-min=$DEPLOYMENT_TARGET" \
    cargo build --release --locked --target aarch64-apple-ios-sim

HEADERS="$(mktemp -d)"
cp "$SRC/ffi/idevice.h" "$HEADERS/idevice.h"
cat > "$HEADERS/module.modulemap" <<'EOF'
module IDevice {
  header "idevice.h"
  export *
}
EOF

rm -rf "$DEST/IDevice.xcframework"
mkdir -p "$DEST"
xcodebuild -create-xcframework \
    -library "$SRC/target/aarch64-apple-ios/release/libidevice_ffi.a" -headers "$HEADERS" \
    -library "$SRC/target/aarch64-apple-ios-sim/release/libidevice_ffi.a" -headers "$HEADERS" \
    -output "$DEST/IDevice.xcframework"
cp "$SRC/LICENSE.txt" "$DEST/LICENSE.txt"
echo "$IDEVICE_COMMIT" > "$STAMP"

echo "Installed idevice $IDEVICE_COMMIT in $DEST/IDevice.xcframework"
