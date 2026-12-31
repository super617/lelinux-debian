# Independent verification: flexible kernel dependency (flexdep)

Date: 2026-12-29 (verification run)
Worker: verifyflex (task #21), read-only on source; only this file written.
Scope: independently verify task #20 (flexdep) changes; do not trust the 18
report's results. No commit, no debos rerun, no flash.

Repo: `/home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK`

## Verdict summary

| Item | Result |
|---|---|
| A. camx deb fields / ownership / payload / ko sha256 | PASS |
| B. local-repo sync + Packages index + no old pin | PASS |
| C. validator independent positive/negative tests + bash -n | PASS |
| D. skills / README / H1-CAMX build-debs.sh | PASS |
| E. unverified items listed | PASS (listed below) |

## A. camx deb

Command:

```
D=boards/quectel-pi-h1/debs/camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb
dpkg-deb -f "$D" Package Version Depends Architecture
dpkg-deb -c "$D" | grep -v 'root/root' | wc -l
dpkg-deb -c "$D" | wc -l ; grep -c '^d' ; grep -c '^l' ; grep -c '^-'
dpkg-deb -c "$D" | grep camera_qcm6490.ko
sha256sum "$D"
dpkg-deb -x "$D" "$tmp"; find "$tmp" -name camera_qcm6490.ko -exec sha256sum {} \;
```

Output:

```
Package: camx-camera
Version: 1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1
Depends: linux-image-7.2.0-qcom-next-20260826 (>= 7.2.0-qcom-next-20260826-26quecpih1), libc6, libgcc-s1, libstdc++6, libglib2.0-0t64, libxml2, libcamera0.4
Architecture: arm64
non-root/root lines: 0
dpkg-deb -c total entries: 862  (37 dirs, 533 symlinks, 292 regular files)
-rw-r--r-- root/root  54346848 2026-12-31 20:37 ./lib/modules/7.2.0-qcom-next-20260826/updates/camera/camera_qcm6490.ko
83e651f6f18fce9c503a0b26887268b5564cbb54132f94f4fdf48941ff932fa3  $D
d129d299d5556f1ef94ec166a80c01941901c907b733ef0cb43e675bbedf9c91  .../camera_qcm6490.ko
```

Cross-check against history:
- `17-camx26-full-build.md` recorded the pre-repack 26 deb sha256
  `d517b4df...` (92738820 bytes, Depends `=`) and `camera_qcm6490.ko` sha256
  `d129d299...`. The repacked deb keeps the identical module sha256; only the
  Depends operator changed (`=` -> `>=`), size 92738440, sha256
  `83e651f6...`, matching `18-flexible-kernel-dep.md`.
- `17-camx26-full-build.md` payload count: 292 non-DEBIAN files; current deb
  has 292 regular files, same ko sha256 -> PASS.

Verdict: PASS.

## B. local-repo sync and Packages index

Command:

```
sha256sum boards/.../camx-camera_..._26quecpih1_arm64.deb \
          out/quectel-pi-h1/local-repo/camx-camera_..._26quecpih1_arm64.deb
cmp <boards deb> <local-repo deb> && echo IDENTICAL
awk '/^Package: camx-camera$/,/^$/' out/quectel-pi-h1/local-repo/Packages
ls boards/quectel-pi-h1/debs/*.deb out/quectel-pi-h1/local-repo/camx-camera*.deb
awk '/^Package:/{p=$2} /linux-image-.*\(=/{print p": "$0}' out/.../Packages
```

Output:

```
83e651f6f18fce9c503a0b26887268b5564cbb54132f94f4fdf48941ff932fa3  boards/.../camx-camera_..._26quecpih1_arm64.deb
83e651f6f18fce9c503a0b26887268b5564cbb54132f94f4fdf48941ff932fa3  out/.../camx-camera_..._26quecpih1_arm64.deb
IDENTICAL

Package: camx-camera
Version: 1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1
Depends: linux-image-7.2.0-qcom-next-20260826 (>= 7.2.0-qcom-next-20260826-26quecpih1), libc6, libgcc-s1, libstdc++6, libglib2.0-0t64, libxml2, libcamera0.4
Size: 92738440
SHA256: 83e651f6f18fce9c503a0b26887268b5564cbb54132f94f4fdf48941ff932fa3

boards/quectel-pi-h1/debs/camx-camera_..._26quecpih1_arm64.deb
out/quectel-pi-h1/local-repo/camx-camera_..._26quecpih1_arm64.deb
```

Old exact-pin check: only the 26quecpih1 deb exists in both locations (no 25
deb, no old filename). In `Packages`, the only remaining
`linux-image-... (= ...)` entries belong to the kmod/vendor debs
(`quectel-pi-h1-kmod-goodix-ts`, `-hdmi-codec-alias`, `-wlan`, `-yt6801`,
`quectel-pi-h1-vendor`), which are intentionally exact-pinned by design; the
`camx-camera` entry uses `>=`. PASS.

## C. Validator independent retest

Method (independent of 18 report): extracted the real function from the
current `tools/build-vendor-debs.sh` with
`awk '/^validate_prebuilt_deb\(\) \{/,/^\}$/'` into a temp harness under
`/tmp/verifyflex.2ZbK58`, with `KVER=7.2.0-qcom-next-20260826`,
`KDEBVER=7.2.0-qcom-next-20260826-26quecpih1`, and `die()` matching
`tools/lib.sh` (exit 1) plus `set -e`, generating tiny arm64 debs with the
depends string under test.

Syntax:

```
bash -n tools/build-vendor-debs.sh && echo vendor-ok
bash -n /home/igni/Downloads/H1-QCS6490-CAMX/build-debs.sh && echo build-debs-ok
-> vendor-ok
-> build-debs-ok
```

Results (final run, all matched expectation):

```
[OK] actual new camx deb (REQUIRE_KERNEL=yes)          expect=PASS got=PASS
[OK] linux-image-$KVER (>= ...-26quecpih1)            expect=PASS got=PASS
[OK] bare linux-image-$KVER                           expect=PASS got=PASS
[OK] linux-image-$KVER (>= ...-25quecpih1)            expect=PASS got=PASS
[OK] linux-image-$KVER (=  ...-26quecpih1)            expect=PASS got=PASS
[OK] linux-image-$KVER (>= ...-27quecpih1)            expect=FAIL got=FAIL
       DIE: ... current kernel version '...-26quecpih1' does not satisfy it
[OK] linux-image-$KVER (=  ...-25quecpih1)            expect=FAIL got=FAIL
       DIE: ... current kernel version '...-26quecpih1' does not satisfy it
[OK] wrong KVER linux-image-7.2.0-qcom-next-20260827  expect=FAIL got=FAIL
       DIE: ... depends on 'linux-image-7.2.0-qcom-next-20260827 ...'; expected package 'linux-image-7.2.0-qcom-next-20260826'
[OK] extra linux-image-6.0.0-other                    expect=FAIL got=FAIL
       DIE: ... depends on 'linux-image-6.0.0-other ...'; expected package 'linux-image-7.2.0-qcom-next-20260826'
[OK] no linux-image, REQUIRE_KERNEL=yes               expect=FAIL got=FAIL
       DIE: ... must depend on 'linux-image-7.2.0-qcom-next-20260826' (PREBUILT_DEBS_REQUIRE_KERNEL=yes)
[OK] no linux-image, REQUIRE_KERNEL=no                expect=PASS got=PASS
[OK] malformed constraint "(>= ...-26quecpih1" (unclosed) expect=FAIL got=FAIL
[OK] (>> ...-25quecpih1)                              expect=PASS got=PASS
[OK] (<= ...-26quecpih1)                              expect=PASS got=PASS
[OK] (<< ...-26quecpih1)                              expect=FAIL got=FAIL (26 is not << 26)
[OK] (<< ...-27quecpih1)                              expect=PASS got=PASS
```

Note: the malformed unclosed-parenthesis case failed because `dpkg-deb -f`
returned no valid Depends field, so `found=0` and `REQUIRE_KERNEL=yes` caught
it; a malformed-but-parseable constraint is rejected by the regex branch (not
separately exercised beyond this). All task-required cases PASS.

## D. Skills, docs, generator

1. `skills/vendor-packaging/SKILL.md` diff: Prebuilt section now says depend on
   `linux-image-$KVER (>= $KDEBVER-at-build)`, validator accepts bare/`=`,
   `>=`, `>>`, `<=`, `<<` satisfied by `$KDEBVER`, bumping `BOARD_KERNEL_REV`
   alone does not require rebuild. Acceptance table row updated to allow
   `>=` or bare for prebuilt debs while keeping exact `= $KDEBVER` for
   kmod/vendor debs. Lines 91/126 still show `Depends: linux-image-$KVER (=
   $KDEBVER)` — these are for the kmod deb and vendor deb sections, by design,
   not prebuilt debs. PASS.
2. `skills/atci-factory-debug/SKILL.md` diff: kernel revision coupling now
   says `PREBUILT_DEBS_REQUIRE_KERNEL=yes` requires a `linux-image-$KVER`
   dependency, recommended `(>= $KDEBVER-at-build)`, and bumping
   `BOARD_KERNEL_REV` alone does not require repacking. PASS.
3. `boards/quectel-pi-h1/debs/README.md`: Current 26quecpih1 section states
   Depends `(>= 7.2.0-qcom-next-20260826-26quecpih1)`, size `92738440`, sha256
   `83e651f6...`, which match `stat -c '%s'` (92738440) and `sha256sum`
   (83e651f6...) of the current deb. The 23 history section notes the rule was
   relaxed in 26quecpih1. PASS.
4. `/home/igni/Downloads/H1-QCS6490-CAMX/build-debs.sh`: `grep -n 'linux-image'`
   shows 5 occurrences (lines 555, 569, 588, 622, 724), all
   `linux-image-$KVER (>= $KDEBVER)`; `grep '(= $KDEBVER)'` returns no match;
   the Debian self-check at line 724 expects the `>=` string; `bash -n` passes.
   PASS.
5. Repo-wide residual wording grep:
   `grep -rn 'exact.*linux-image|exact kernel dep|must pin|pin the exact|requires repacking|BOARD_KERNEL_REV.*rebuild|rebuild.*BOARD_KERNEL_REV' skills/ boards/quectel-pi-h1/debs/README.md`
   returns only the new flexible wording (`vendor-packaging/SKILL.md:150`,
   `debs/README.md:22`) and an unrelated `known-issues/SKILL.md:30` S2 stamp
   entry. No contradictory "exact pin / must rebuild on BOARD_KERNEL_REV"
   statement remains. PASS.

## E. Not verified

- debos/rootfs was not rerun after the repack. `out/quectel-pi-h1/rootfs.tar`
  (mtime Dec 31 21:22) still has the pre-repack installed status:
  `Package: camx-camera ... Depends: linux-image-7.2.0-qcom-next-20260826 (=
  7.2.0-qcom-next-20260826-26quecpih1)` — i.e. the image has not been rebuilt
  with the `>=` deb yet.
- A real build with `BOARD_KERNEL_REV=27quecpih1` was not run; only the
  validator harness was exercised.
- `H1-QCS6490-CAMX/build-debs.sh` was syntax-checked and diff-inspected only;
  not executed (no regenerated H1-CAMX/debs artifacts).
- On-board `apt install`/`apt upgrade` of the repacked deb was not tested.
- The malformed-constraint rejection path with a syntactically balanced but
  invalid constraint (e.g. unknown operator) was not separately exercised;
  unclosed-parenthesis case was caught by `REQUIRE_KERNEL` rather than the
  regex branch.

## Summary for lead

Independent verification of flexdep is complete and all items A-D PASS. The
camx deb is `camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1`
with Depends `linux-image-7.2.0-qcom-next-20260826 (>=
7.2.0-qcom-next-20260826-26quecpih1)`, root/root ownership, 292 regular files
(37 dirs + 533 symlinks), module sha256 `d129d299...` unchanged; the local-repo
copy is byte-identical (sha256 `83e651f6...`) and the Packages index carries
the `>=` entry with no old camx pin. An independent temp harness extracted the
real `validate_prebuilt_deb` function and passed all 10 required cases plus 6
extra constraint/malformed cases; both scripts pass `bash -n`. The two skills,
`debs/README.md` (size/sha match), and all 5 `linux-image` lines in
`H1-CAMX/build-debs.sh` use the flexible `>=` rule with no contradictory
residual wording. Unverified: debos/rootfs not rerun (rootfs.tar still shows
the old `=` installed Depends), no real `BOARD_KERNEL_REV=27` build, H1-CAMX
generator not executed, no on-board apt test.
