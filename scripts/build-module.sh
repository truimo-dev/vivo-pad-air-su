#!/usr/bin/env bash
# build-module.sh — build the SukiSU-Nova kernelsu.ko for the vivo Pad Air
# (PA2353 / DPD2305B, kernel 4.19.152-perf+, SD870/kona) on an Ubuntu 22.04
# x86_64 host (the GitHub Actions container image).
#
# Pipeline:
#   1. clone SukiSU-Nova @ 4d2be920 (upstream main tip; full clone so the
#      module's Kbuild and ksud's build.rs see identical git history)
#   2. apply patches/0001 (the 4.19/vivo adaptation: kernel/infra kernel_syms
#      runtime registry for unexported symbols, 4.19 fsnotify/pid/cred APIs,
#      per-version feature guards, KPM compact kallsyms fix, ...)
#   3. clone msm-4.19 @ LA.UM.9.12.c25-06900-SMxx50.QSSI13c28.0 — the exact
#      tag the device Image was built from — and sed SUBLEVEL 157 -> 152,
#      then apply patches/0002 (pad struct module to the device kernel's
#      measured layout: init@0x180, exit@0x350, sizeof 0x380)
#   4. vendor/kona-perf_defconfig; disable MODULE_SIG (the exploit load path
#      calls the kernel's internal module-load functions directly, so
#      signature enforcement never applies, but MODULE_SIG_ALL would demand
#      certs/signing_key.pem, which modules_prepare never generates)
#   5. modules_prepare, then the selinux genheaders host tool and
#      flask.h/av_permissions.h (the module includes the generated headers)
#   6. external M= build with CONFIG_KPM=y (kit parity) and a pinned
#      KSU_VERSION so module and ksud agree even if upstream main moves
#
# Output: $WORK/kernelsu.ko, asserted to carry vermagic
# "4.19.152-perf+ SMP preempt mod_unload modversions aarch64" and the
# device struct-module layout (this_module size 0x380, init@0x180,
# exit@0x350).
set -euo pipefail

KSU_REPO=https://github.com/SukiSU-Nova/SukiSU-Nova
KSU_COMMIT=4d2be92086794b33afad813e7e032dab99a97623
# 30000 + 996 + `git rev-list --count main` at 4d2be920 (= 4202); ksud's
# build.rs derives the identical value from the same commit.
KSU_VERSION=35198

KERNEL_REPO=https://git.codelinaro.org/clo/la/kernel/msm-4.19.git
KERNEL_TAG=LA.UM.9.12.c25-06900-SMxx50.QSSI13c28.0
KERNEL_BRANCH=LA.UM.9.12.c25
KERNEL_SHA=3dbc531b01c9366a56f47a0dc47710b36388c4b2

EXPECTED_VERMAGIC="4.19.152-perf+ SMP preempt mod_unload modversions aarch64"

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
WORK=${1:-$PWD/build}
JOBS=$(nproc)

mkdir -p "$WORK"

echo "==> [1/6] SukiSU-Nova @ $KSU_COMMIT"
if [ ! -d "$WORK/SukiSU-Nova/.git" ]; then
    git clone -q "$KSU_REPO" "$WORK/SukiSU-Nova"
fi
git -C "$WORK/SukiSU-Nova" checkout -q "$KSU_COMMIT"
git -C "$WORK/SukiSU-Nova" apply --check "$REPO_ROOT/patches/0001-sukisu-nova-4.19-vivo-pad-air-adapt.patch"
git -C "$WORK/SukiSU-Nova" apply "$REPO_ROOT/patches/0001-sukisu-nova-4.19-vivo-pad-air-adapt.patch"

echo "==> [2/6] msm-4.19 @ $KERNEL_TAG"
if [ ! -d "$WORK/msm-4.19/.git" ]; then
    git clone -q --depth 1 --branch "$KERNEL_TAG" "$KERNEL_REPO" "$WORK/msm-4.19" ||
    git clone -q --depth 1 --branch "$KERNEL_BRANCH" "$KERNEL_REPO" "$WORK/msm-4.19"
fi
KSHA=$(git -C "$WORK/msm-4.19" rev-parse HEAD)
if [ "$KSHA" != "$KERNEL_SHA" ]; then
    echo "FATAL: msm-4.19 HEAD $KSHA != pinned $KERNEL_SHA" >&2
    exit 1
fi

# The device kernel is built from a vivo tree whose struct module carries
# extra fields: its loader reads init/exit/sizeof of the module's
# .gnu.linkonce.this_module at 0x180/0x350/0x380. An unpatched tree emits
# 0x170/0x310/0x340, which the device kernel misparses (the init pointer
# relocation lands on num_gpl_future_syms and oopses verify_export_symbols).
# 0002 pads the struct to the device layout before anything is compiled.
git -C "$WORK/msm-4.19" apply --check "$REPO_ROOT/patches/0002-device-struct-module-layout.patch"
git -C "$WORK/msm-4.19" apply "$REPO_ROOT/patches/0002-device-struct-module-layout.patch"

# The device kernel's task_struct also diverges from this header:
# group_leader/thread_node/fs/files/signal/sighand/seccomp sit at
# +0x10/+0x18/+0x28/+0x28/+0x28/+0x28/+0x28, while cred moves to
# 0x660 (between children and sibling) and real_cred to 0x818
# (measured from the device Image and cross-checked against the
# loader's target header; with stock offsets the module's walks and
# cred reads corrupted memory and oopsed run 28a2, and the run-29
# self-test caught the misplaced cred). 0003 relocates the fields in
# sched.h so the module compiles against the device layout; the
# module re-verifies the layout at init (ksu_verify_task_layout,
# gating the cred offsets on the dance-escalated current) and
# refuses to load on mismatch.
git -C "$WORK/msm-4.19" apply --check "$REPO_ROOT/patches/0003-device-task-struct-layout.patch"
git -C "$WORK/msm-4.19" apply "$REPO_ROOT/patches/0003-device-task-struct-layout.patch"

K="$WORK/msm-4.19"
MAKE="make -C $K ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-"

echo "==> [3/6] SUBLEVEL 157 -> 152, defconfig, MODULE_SIG off, CC wrapper off"
sed -i 's/^SUBLEVEL = 157$/SUBLEVEL = 152/' "$K/Makefile"
grep -q '^SUBLEVEL = 152$' "$K/Makefile" || { echo "FATAL: SUBLEVEL sed missed" >&2; exit 1; }
# msm-4.19 wraps the compiler in a python2 warnings-as-errors scanner:
#   CC = $(PYTHON2) $(srctree)/scripts/gcc-wrapper.py $(REAL_CC)
# Ubuntu 22.04 has no python2, so every $(CC) probe (gcc-version.sh,
# Kconfig $(shell,...), cc-option checks) dies with "python2: not found".
# Drop the wrapper: CC = REAL_CC (= $(CROSS_COMPILE)gcc). Enforcement of
# forbidden warnings is irrelevant for an external module build.
sed -i 's|^CC[[:space:]]*= \$(PYTHON2) .*$|CC\t\t= $(REAL_CC)|' "$K/Makefile"
if grep -q 'gcc-wrapper.py' "$K/Makefile"; then
    echo "FATAL: gcc-wrapper sed missed" >&2
    exit 1
fi
$MAKE vendor/kona-perf_defconfig
"$K/scripts/config" -d MODULE_SIG -d MODULE_SIG_FORCE -d MODULE_SIG_ALL
$MAKE olddefconfig

echo "==> [4/6] modules_prepare"
$MAKE -j"$JOBS" modules_prepare

echo "==> [5/6] selinux generated headers"
$MAKE scripts/selinux/genheaders/
# Same invocation as security/selinux/Makefile's cmd_flask: the host tool
# writes both headers into the (in-tree) objtree location the module's
# ccflags point at.
( cd "$K" && ./scripts/selinux/genheaders/genheaders \
    security/selinux/flask.h security/selinux/av_permissions.h )
[ -f "$K/security/selinux/flask.h" ] || { echo "FATAL: flask.h not generated" >&2; exit 1; }

echo "==> [6/6] kernelsu.ko"
# RELEASE_API_BASE points the Kbuild's optional release-API curl at an
# unsupported scheme so it fails fast instead of timing out; KSU_VERSION is
# pinned on the command line (command-line variables beat the Kbuild's :=
# assignments). Undefined imports are warnings for external modules (-w is
# passed automatically when KBUILD_EXTMOD is set), so no full kernel build
# and no Module.symvers are needed: the exploit loader ignores both vermagic
# and modversion CRCs anyway (the vermagic is still asserted below to match
# the kit, since userspace insmod paths do check it).
$MAKE -j"$JOBS" M="$WORK/SukiSU-Nova/kernel" CONFIG_KPM=y \
    KSU_VERSION=$KSU_VERSION RELEASE_API_BASE=invalid:// modules

KO="$WORK/SukiSU-Nova/kernel/kernelsu.ko"
[ -f "$KO" ] || { echo "FATAL: $KO missing" >&2; exit 1; }
VERMAGIC=$(modinfo -F vermagic "$KO")
echo "==> vermagic: $VERMAGIC"
if [ "$VERMAGIC" != "$EXPECTED_VERMAGIC" ]; then
    echo "FATAL: vermagic mismatch (want: $EXPECTED_VERMAGIC)" >&2
    exit 1
fi

# Assert the device-layout fix took effect: .gnu.linkonce.this_module must
# be sizeof(struct module) = 0x380 with the init_module relocation at 0x180
# and cleanup_module at 0x350, matching the vivo device kernel's layout.
READELF=$(command -v readelf || command -v aarch64-linux-gnu-readelf) || {
    echo "FATAL: no readelf found" >&2
    exit 1
}
MODSZ=$($READELF -SW "$KO" | awk '$2 == ".gnu.linkonce.this_module" {print $6}
    $3 == ".gnu.linkonce.this_module" {print $7}')
INIT_OFF=$($READELF -rW "$KO" | awk '
    /^Relocation section/ {m = /\.rela\.gnu\.linkonce\.this_module/}
    m && $5 == "init_module" {print $1}')
EXIT_OFF=$($READELF -rW "$KO" | awk '
    /^Relocation section/ {m = /\.rela\.gnu\.linkonce\.this_module/}
    m && $5 == "cleanup_module" {print $1}')
echo "==> this_module: size=$MODSZ init@$INIT_OFF exit@$EXIT_OFF"
[ "$MODSZ" = "000380" ] || { echo "FATAL: this_module size $MODSZ != 0x380" >&2; exit 1; }
[ "$INIT_OFF" = "0000000000000180" ] || { echo "FATAL: init_module reloc $INIT_OFF != 0x180" >&2; exit 1; }
[ "$EXIT_OFF" = "0000000000000350" ] || { echo "FATAL: cleanup_module reloc $EXIT_OFF != 0x350" >&2; exit 1; }

cp "$KO" "$WORK/kernelsu.ko"
echo "==> OK: $WORK/kernelsu.ko"
