#!/usr/bin/env bash
# build-ksud.sh — build the SukiSU-Nova ksud daemon for aarch64-linux-android
# on an Ubuntu x86_64 CI host. Mirrors the env of upstream
# .github/scripts/setup-rust-build.sh and scripts/build-ksud-host.sh (the
# macOS variant). Requires: rustup with the aarch64-linux-android target,
# an extracted NDK at $ANDROID_NDK_HOME, libclang for bindgen.
set -euo pipefail

KSU_REPO=https://github.com/SukiSU-Nova/SukiSU-Nova
KSU_COMMIT=4d2be92086794b33afad813e7e032dab99a97623

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
WORK=${1:-$PWD/build}
mkdir -p "$WORK"

if [ ! -d "$WORK/SukiSU-Nova/.git" ]; then
    git clone -q "$KSU_REPO" "$WORK/SukiSU-Nova"
fi
git -C "$WORK/SukiSU-Nova" checkout -q "$KSU_COMMIT"
git -C "$WORK/SukiSU-Nova" apply --check "$REPO_ROOT/patches/0002-ksud-kpm-rs-rustc-compat.patch"
git -C "$WORK/SukiSU-Nova" apply "$REPO_ROOT/patches/0002-ksud-kpm-rs-rustc-compat.patch"

NDK=${ANDROID_NDK_HOME:?ANDROID_NDK_HOME must point at an extracted NDK}
API=${KSU_ANDROID_API:-26}
TRIPLE=aarch64-linux-android
LLVM_BIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"
CLANG="$LLVM_BIN/${TRIPLE}${API}-clang"
[ -x "$CLANG" ] || { echo "missing NDK clang: $CLANG" >&2; exit 1; }

UTRIPLE=aarch64_linux_android
UUTRIPLE=AARCH64_LINUX_ANDROID
export CC_$UTRIPLE="$CLANG"
export CXX_$UTRIPLE="${CLANG}++"
export AR_$UTRIPLE="$LLVM_BIN/llvm-ar"
export CARGO_TARGET_${UUTRIPLE}_LINKER="$CLANG"
export BINDGEN_EXTRA_CLANG_ARGS_$UTRIPLE="--sysroot=$LLVM_BIN/../sysroot -I$LLVM_BIN/../sysroot/usr/include/$TRIPLE"

# build.rs derives VERSION_CODE = 30000 + 996 + git rev-list --count HEAD
# (= 35198 at this commit) — the same value build-module.sh pins as the
# module's KSU_VERSION.
# SukiSU-Nova's root Cargo.toml makes the repo a workspace, so cargo would
# place artifacts in the workspace root target/; pin CARGO_TARGET_DIR to
# make the output path independent of the workspace layout.
export CARGO_TARGET_DIR="$WORK/ksud-target"
cargo build --release --target "$TRIPLE" \
    --manifest-path "$WORK/SukiSU-Nova/userspace/ksud/Cargo.toml"
cp "$CARGO_TARGET_DIR/$TRIPLE/release/ksud" "$WORK/ksud"
echo "==> OK: $WORK/ksud"
