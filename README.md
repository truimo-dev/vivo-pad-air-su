# vivo-pad-air-su

Self-built **SukiSU-Nova** root stack (kernel module + ksud) for the
**vivo Pad Air** (PA2353 / DPD2305B, Snapdragon 870 / kona), kernel
`4.19.152-perf+`, locked bootloader. Replaces the PA2170 prebuilt kit module
with a fully source-built stack adapted to this device.

Built on GitHub Actions (public repo, no local cross toolchain needed).

## Pinned sources

| Component | Source | Pin |
|---|---|---|
| SukiSU | `SukiSU-Nova/SukiSU-Nova` | `4d2be920` (= upstream `main` tip when this repo was created) |
| Kernel | `git.codelinaro.org/clo/la/kernel/msm-4.19` | tag `LA.UM.9.12.c25-06900-SMxx50.QSSI13c28.0` = `3dbc531b`, SUBLEVEL sed'd 157→152 |
| Toolchain | Ubuntu 22.04 container | `gcc-aarch64-linux-gnu` (gcc-11) |

Both module and ksud derive `KSU_VERSION = 35198`
(`30000 + 996 + git rev-list --count main` at `4d2be920`), so the
supercall version handshake matches.

## Patches

- **`patches/0001-sukisu-nova-4.19-vivo-pad-air-adapt.patch`** — the whole
  4.19/vivo adaptation of the SukiSU-Nova kernel module (31 files):
  - `kernel/infra/kernel_syms.{c,h}`: runtime registry resolving ~51
    unexported-or-stripped symbols (fsnotify 4.19 API, `tasklist_lock`,
    `uts_sem`, `get_task_cred`, `find_task_by_vpid`, selinux policy-engine
    internals, `update_mapping_prot`, ...) plus kallsyms-delta entries for
    name-stripped symbols, all resolved from the `kln` module parameter
    (`kallsyms_lookup_name` address, passed by the GhostLock exploit chain).
  - 4.19 API fixes: fsnotify signatures, `probe_user_read/write` instead of
    `*_nofault`, `strncpy_from_unsafe_user` (registry), 4.19 `fops` member
    guards (`iopoll`/`remap_file_range`/`security_inode_init_security_anon`).
  - Version branches that are dead code on 4.19 were left alone; live ones
    were converted to the registry.
  - KPM compact: `kallsyms_lookup_name` is not exported on this device, so
    the compact symbol table resolves it at runtime instead of linking it.
- **`patches/0002-ksud-kpm-rs-rustc-compat.patch`** — ksud rustc compat
  (`map_or_default` → `map().unwrap_or_default()`).

## CI

`.github/workflows/build.yml` runs two jobs:

- **module** — `scripts/build-module.sh`: clones both sources, applies
  patches, `vendor/kona-perf_defconfig` + `MODULE_SIG` off (the exploit
  load path calls kernel-internal module-load functions, so signature
  enforcement never applies) + the QC `python2` `gcc-wrapper.py` dropped
  from `CC` (Ubuntu 22.04 has no python2; every `$(CC)` probe would die),
  `modules_prepare`, selinux genheaders, then the external `M=` build with
  `CONFIG_KPM=y`. Asserts the vermagic
  equals `4.19.152-perf+ SMP preempt mod_unload modversions aarch64`.
- **ksud** — `scripts/build-ksud.sh`: rust + NDK r27c cross build for
  `aarch64-linux-android` (API 26).

Artifacts: `kernelsu-ko`, `ksud-aarch64-linux-android`.

The module is **not** loadable via `insmod` on the device: the kernel has
`CONFIG_MODULE_SIG_FORCE=y` and no Module.symvers CRCs were linked — both
irrelevant to the GhostLock exploit chain, which loads it through the
kernel's internal module-load path with `MODULE_INIT_IGNORE_MODVERSIONS |
MODULE_INIT_IGNORE_VERMAGIC` and passes `kln` as a module parameter.

## Local builds

- `scripts/build-ksud-host.sh` (macOS host, vendored from the working tree)
  builds the same ksud against a local NDK + rustup.
- Module builds must run on Linux (CI), see `scripts/build-module.sh`.

## Related workspace artifacts (not in this repo)

- Device kallsyms / exports / kit imports:
  `../ghostlock-pd1950/logs/` — used to audit the built module's imports
  (every import must be either in `vivo-exports-true.txt` or resolved via
  the registry at runtime).
- Build doc: `../PAD_AIR_TEMP_ROOT.md`.
