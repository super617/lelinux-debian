# Flexible kernel dependency for prebuilt camx-camera deb

Date: 2026-12-29
Task: #20 (flexdep)
Status: implemented and self-tested; no commit, debos not rerun.

## Goal

Replace the exact kernel pin of the prebuilt `camx-camera` deb with a flexible
`>=` floor so bumping `BOARD_KERNEL_REV` alone no longer requires repacking the
camera deb. Rebuild is still required when `KVER` changes or the kernel ABI
breaks `camera_qcm6490.ko`.

## Changes

1. `boards/quectel-pi-h1/debs/camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb`
   repacked at the same version, only `Depends` changed:
   - before: `linux-image-7.2.0-qcom-next-20260826 (= 7.2.0-qcom-next-20260826-26quecpih1)`
   - after:  `linux-image-7.2.0-qcom-next-20260826 (>= 7.2.0-qcom-next-20260826-26quecpih1)`
   - size 92738820 -> 92738440 bytes; sha256
     `83e651f6f18fce9c503a0b26887268b5564cbb54132f94f4fdf48941ff932fa3`
   - repacked with `dpkg-deb --root-owner-group -Zzstd -b` (original used zstd).
   - `out/quectel-pi-h1/local-repo/` synced via
     `tools/build-vendor-debs.sh quectel-pi-h1`; `Packages` index refreshed.
2. `tools/build-vendor-debs.sh`: `validate_prebuilt_deb` now accepts any
   `linux-image-$KVER` dependency (bare name or `=`, `>=`, `>>`, `<=`, `<<`)
   whose constraint is satisfied by `$KDEBVER` via `dpkg --compare-versions`;
   wrong `KVER`, malformed/unsatisfied constraint or another `linux-image-*`
   still dies. `PREBUILT_DEBS_REQUIRE_KERNEL=yes` still requires at least one
   `linux-image-$KVER` dependency.
3. Docs updated: `skills/vendor-packaging/SKILL.md` (Prebuilt section and
   acceptance table), `skills/atci-factory-debug/SKILL.md` (kernel revision
   coupling), `boards/quectel-pi-h1/board.env` (comment),
   `boards/quectel-pi-h1/debs/README.md` (Current 26 section and policy notes;
   old 25/24/23 history retained).
4. `/home/igni/Downloads/H1-QCS6490-CAMX/build-debs.sh`: generated kernel
   dependency changed from `(= $KDEBVER)` to `(>= $KDEBVER)` in
   `v4l2loopback-modules-$KVER`, `camx-modules-$KVER`, combined `camx-camera`
   Debian control, `UBUNTU_DEPENDS`, and the Debian `Depends` self-check.

## Commands and evidence

### Deb repack verification

```
dpkg-deb -f <deb> > /tmp/camx-fields.before
dpkg-deb -c <deb> > /tmp/camx-contents.before
dpkg-deb -R <deb> /tmp/camx-deb-extract
# edit /tmp/camx-deb-extract/DEBIAN/control with edit tool
dpkg-deb --root-owner-group -Zzstd -b /tmp/camx-deb-extract /tmp/camx-camera.new.deb
dpkg-deb -f <new> > /tmp/camx-fields.after     # diff: only Depends line
dpkg-deb -c <new> > /tmp/camx-contents.after   # names/modes/owner/sizes identical
find ... sha256sum                             # 292 payload files identical
```

- Field diff: only the `Depends` line (`=` -> `>=`).
- Payload sha256: all 292 non-DEBIAN files identical, including
  `lib/modules/7.2.0-qcom-next-20260826/updates/camera/camera_qcm6490.ko`
  (`d129d299d5556f1ef94ec166a80c01941901c907b733ef0cb43e675bbedf9c91`).
- Ownership: 0 non-`root/root` lines in `dpkg-deb -c`.
- Directory timestamps changed (repack time); file modes/owners/sizes unchanged.
- `tools/build-vendor-debs.sh quectel-pi-h1` ran end-to-end and published the
  new camx deb; `out/.../Packages` shows the `>=` Depends and new SHA256.

### Validator positive/negative tests

Extracted the real `validate_prebuilt_deb` function into a temp harness with
`KVER=7.2.0-qcom-next-20260826`,
`KDEBVER=7.2.0-qcom-next-20260826-26quecpih1`, and tiny generated debs:

| Case | Result |
|---|---|
| `>= 26quecpih1` (new deb) | PASS |
| bare `linux-image-$KVER` | PASS |
| `>= 25quecpih1` | PASS |
| `= 26quecpih1` | PASS |
| `>= 27quecpih1` | FAIL (does not satisfy) |
| `= 25quecpih1` | FAIL (does not satisfy) |
| wrong KVER `20260827` | FAIL (expected package mismatch) |
| extra `linux-image-6.0.0-other` | FAIL (expected package mismatch) |
| no linux-image, `REQUIRE_KERNEL=yes` | FAIL (must depend on `linux-image-$KVER`) |
| no linux-image, `REQUIRE_KERNEL=no` | PASS |

### Syntax / residual checks

- `bash -n tools/build-vendor-debs.sh` -> ok
- `bash -n /home/igni/Downloads/H1-QCS6490-CAMX/build-debs.sh` -> ok
- `grep` in `skills/` and `boards/quectel-pi-h1/debs/README.md` found no
  remaining "exact pin / must rebuild on BOARD_KERNEL_REV" rule; historical
  25/24/23 sections keep their original dependency records with a note that the
  rule was relaxed in 26quecpih1.
- `grep '(= \$KDEBVER)'` in `build-debs.sh` -> no matches.

## Not verified

- A real build with a future `BOARD_KERNEL_REV=27quecpih1` was not run; the
  validator acceptance for that case is proven only by the negative test above
  (old deb's `>= 26quecpih1` would pass against a 27 kernel).
- debos/rootfs was not rerun after repacking; `out/quectel-pi-h1/rootfs.tar`
  still contains the pre-repack camera deb until the next rootfs stage runs.
- `/home/igni/Downloads/H1-QCS6490-CAMX/build-debs.sh` was syntax-checked only;
  not executed (full CamX rebuild is expensive).
- On-board apt install/upgrade of the repacked deb was not tested.
