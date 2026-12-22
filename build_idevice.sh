#!/bin/zsh
# Compile la bibliothèque open source idevice (MIT, github.com/jkcoxson/idevice)
# pour iPhone (arm64) et copie libidevice_ffi.a + idevice.h dans Vendor/.
# À lancer une seule fois depuis le dossier GPSLocal :  ./build_idevice.sh
set -euo pipefail

HERE="${0:A:h}"
WORK="$HERE/.build-idevice"
VENDOR="$HERE/Vendor"
REV="${IDEVICE_REV:-49e95846aede47a819177fcd51fcfbf92f1087a1}" # même version que la CI (format du plist identique)

command -v cargo >/dev/null || { echo "Rust manquant : https://rustup.rs"; exit 1; }
rustup target add aarch64-apple-ios

if [[ ! -d "$WORK/idevice" ]]; then
  mkdir -p "$WORK"
  git clone https://github.com/jkcoxson/idevice.git "$WORK/idevice"
fi
git -C "$WORK/idevice" fetch --depth 1 origin "$REV" && git -C "$WORK/idevice" checkout -qf FETCH_HEAD

# Création du fichier d'appairage sur l'iPhone (même fichier que dans Sideload Local).
cp "$HERE/tools/local-pairing/local_pairing.rs" "$WORK/idevice/ffi/src/"
grep -q "mod local_pairing" "$WORK/idevice/ffi/src/lib.rs" || echo "pub mod local_pairing;" >> "$WORK/idevice/ffi/src/lib.rs"

cd "$WORK/idevice/ffi"
# Uniquement ce dont l'app a besoin : tunnel CoreDeviceProxy, RSD, DVT,
# simulation de localisation et montage de l'image développeur.
BINDGEN_EXTRA_CLANG_ARGS="--sysroot=$(xcrun --sdk iphoneos --show-sdk-path)" \
IPHONEOS_DEPLOYMENT_TARGET=17.0 \
cargo build --release --target aarch64-apple-ios --no-default-features \
  --features "ring,tcp,core_device_proxy,tunnel_tcp_stack,rsd,dvt,location_simulation,mobile_image_mounter,tss"

mkdir -p "$VENDOR"
cp "$WORK/idevice/target/aarch64-apple-ios/release/libidevice_ffi.a" "$VENDOR/"
cp "$WORK/idevice/ffi/idevice.h" "$VENDOR/"
echo "OK -> $VENDOR/libidevice_ffi.a et $VENDOR/idevice.h"
