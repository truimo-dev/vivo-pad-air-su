#!/usr/bin/env bash
# build-ksud-host.sh — build SukiSU-Nova ksud for aarch64 Android on this Mac.
#
# Mirrors .github/scripts/setup-rust-build.sh + .github/workflows/ksud.yml,
# adapted for a macOS host:
#   - NDK host tag is darwin-x86_64 (runs under Rosetta on this ARM Mac)
#   - cargo/rustc come from rustup (~/.cargo/bin), which has the
#     aarch64-linux-android target installed; Homebrew rust does not
#   - bindgen needs libclang from Homebrew llvm
#   - API level 26, same as CI
#
# Output: target/aarch64-linux-android/release/ksud
set -eu

ROOT=$(cd "$(dirname "$0")" && pwd)
NDK=${ANDROID_NDK_HOME:-$HOME/Library/Android/sdk/ndk/30.0.15729638}
API=${KSU_ANDROID_API:-26}
TRIPLE=aarch64-linux-android

LLVM_BIN="$NDK/toolchains/llvm/prebuilt/darwin-x86_64/bin"
CLANG="$LLVM_BIN/${TRIPLE}${API}-clang"
[ -x "$CLANG" ] || { echo "missing NDK clang: $CLANG"; exit 1; }

export PATH="$HOME/.cargo/bin:$PATH"
UTRIPLE=aarch64_linux_android
UUTRIPLE=AARCH64_LINUX_ANDROID
export CC_$UTRIPLE="$CLANG"
export CXX_$UTRIPLE="${CLANG}++"
export AR_$UTRIPLE="$LLVM_BIN/llvm-ar"
export CARGO_TARGET_${UUTRIPLE}_LINKER="$CLANG"
export BINDGEN_EXTRA_CLANG_ARGS_$UTRIPLE="--sysroot=$LLVM_BIN/../sysroot -I$LLVM_BIN/../sysroot/usr/include/$TRIPLE"
export LIBCLANG_PATH=${LIBCLANG_PATH:-/opt/homebrew/opt/llvm/lib}
export ANDROID_NDK_HOME="$NDK"

# build.rs derives VERSION_CODE = 30000 + 996 + git rev-list --count HEAD,
# so an unshallow checkout is required for a realistic version (35198 here).
cmd=${1:-build}
exec cargo "$cmd" --target "$TRIPLE" --release --manifest-path "$ROOT/userspace/ksud/Cargo.toml"
