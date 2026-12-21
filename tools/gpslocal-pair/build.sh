#!/bin/zsh
# Compile gpslocal-pair pour Mac (Intel + Apple Silicon) à partir de la
# bibliothèque open source idevice (MIT, github.com/jkcoxson/idevice).
# Usage : ./build.sh      -> ./gpslocal-pair
set -euo pipefail
HERE="${0:A:h}"
SRC="${IDEVICE_SRC:-$HERE/.build/idevice}"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$HERE/.build/target}"
export MACOSX_DEPLOYMENT_TARGET=12.0

command -v cargo >/dev/null || { echo "Rust manquant : https://rustup.rs"; exit 1; }
REV="${IDEVICE_REV:-49e95846aede47a819177fcd51fcfbf92f1087a1}" # même version que l'app et la CI
if [[ ! -d "$SRC" ]]; then
  git clone https://github.com/jkcoxson/idevice.git "$SRC"
fi
git -C "$SRC" fetch -q --depth 1 origin "$REV" && git -C "$SRC" checkout -q FETCH_HEAD

mkdir -p "$HERE/.build"
FEATURES="ring,tcp,usbmuxd,core_device_proxy,tunnel_tcp_stack,rsd"
slices=()
for arch in x86_64 aarch64; do
  rustup target add "$arch-apple-darwin" >/dev/null
  (cd "$SRC/ffi" && cargo build --release --target "$arch-apple-darwin" --no-default-features --features "$FEATURES")
  carch=$([[ $arch == aarch64 ]] && echo arm64 || echo x86_64)
  clang -O2 -arch "$carch" -mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET -I "$SRC/ffi" \
    "$HERE/gpslocal_pair.c" "$CARGO_TARGET_DIR/$arch-apple-darwin/release/libidevice_ffi.a" \
    -framework Security -framework SystemConfiguration -framework CoreFoundation \
    -o "$HERE/.build/gpslocal-pair-$carch"
  slices+=("$HERE/.build/gpslocal-pair-$carch")
done
lipo -create "${slices[@]}" -output "$HERE/gpslocal-pair"
codesign -s - -f "$HERE/gpslocal-pair"
echo "OK -> $HERE/gpslocal-pair"
