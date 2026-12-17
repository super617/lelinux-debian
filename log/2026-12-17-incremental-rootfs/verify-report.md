# Independent verification — incremental build mechanism (task #6)

Reviewer: teammate `verify`. Date 2026-12-17. Repo: QCS6490-LE2.1-Debian-SDK.
Files under review: `build-firmware.sh`, `tools/lib.sh` (inputs_hash/stamp_*),
`tools/update-rootfs.sh`, plus `log/2026-12-17-incremental-rootfs/PLAN{,-stamps}.md`.

Working tree was dirty before the review (16 modified + several untracked paths from
earlier work). Baseline captured to `/tmp/verify-gitdiff-before.txt` /
`/tmp/verify-gitstatus-before.txt`; after every test `git diff --stat` and
`git status --porcelain` were byte-identical to that baseline (all test edits
reverted, the one temp file deleted). `out/` is gitignored, so stamp manipulation
for the chaining proof is not a tracked change.

## Result table

| # | Test | Result | Evidence file |
|---|---|---|---|
| 1 | `bash -n` on the three scripts | **PASS** (rc=0 ×3) | this file |
| 1 | `shellcheck -x` (0.9.0) | **PASS for build-firmware.sh / update-rootfs.sh**; lib.sh reports 3 pre-existing findings only (SC2148 no shebang, SC2010 ls\|grep, SC1091 source-not-followed) — none from the new code | this file |
| 2 | no-op run: every stage "unchanged, skipped", rc=0 | **PASS** (0.35 s) | `verify-2-noop-rerun.txt` |
| 3a | `kernel/board.config` → kernel only | **PASS** (kernel stale, kmod/vendor/rootfs/images fresh) | `verify-3b-flip-board-config.txt` |
| 3b | `kmods/yt6801.conf` → kmod only | **PASS** (kmod-yt6801 stale only) | `verify-3c-flip-kmod-conf.txt` |
| 3c | new file under `boards/<b>/rootfs/` → vendor only | **PASS** (vendor stale only) | `verify-3d-flip-rootfs-file.txt` |
| 3d | `tools/make-uki.sh` → images only | **PASS** (images stale only) | `verify-3e-flip-make-uki.txt` |
| 3e | `debian/recipes/variant.yaml` → stage 5 decides FULL debos | **PASS for the build decision**, but STAMPS_ONLY reports everything fresh (defect D1) | `verify-3f-flip-variant-yaml.txt` |
| 3f | kernel-stamp chaining proof + FORCE_ALL=1 | **PASS** (kernel stamp change flips kmod + rootfs-pkgs; FORCE_ALL flips all) | `verify-3h-kernel-chain.txt` |
| 3g | `VARIANT=console` (env only) | **PASS**, same D1 symptom | `verify-3g-variant-env.txt` |
| 4a | real incremental run, temp file added | **PASS** rc=0: kernel+kmod skipped, vendor rebuilt, rootfs incremental, images rebuilt, `./etc/sdk-stamp-test` in rootfs.tar | `verify-4b-incremental-run.txt` |
| 4b | temp file deleted, run again | **PASS** rc=0: vendor rebuilt, rootfs incremental, 0 occurrences of sdk-stamp-test in rootfs.tar (dpkg removed the now-obsolete file) | `verify-4d-incremental-run2.txt` |

Costs measured: no-op 0.35 s; incremental (vendor deb + 5 GiB rootfs repack + UKI +
efi.img + 8 GiB system.img) 2 m 42 s each.

## Raw lines

### 2 — no-op run (verify-2-noop-rerun.txt)
```
[+] 1/6 kernel deb (7.2.0-qcom-next-20260826-7quecpih1)
[+]      kernel unchanged, skipped
[+] 2/6 out-of-tree driver debs
[+]      yt6801 unchanged, skipped
[+] 3/6 vendor deb (quectel-pi-h1-vendor 2)
[+]      vendor unchanged, skipped
[+] 5/6 Debian rootfs (gnome)
    stamp    = 5d683b2f5c5c
[+]      rootfs packages unchanged, skipped (reusing .../out/quectel-pi-h1/rootfs.tar)
[+] 6/6 UKI and flash images
[+]      images unchanged, skipped
[+] all done
real 0m0.350s   rc=0
```
Note: the *first* no-op run of the session (`verify-1-noop.txt`) rebuilt stage 6 in
29 s. Cause is legitimate, not a bug: `boards/quectel-pi-h1/board.env` was edited at
13:48, i.e. after the previous images stamp was written at 13:46, and `board.env` is
an `images_hash` input. The second run was clean.

### 3 — flip matrix (stale marker per input)
```
baseline       kernel bb3b592a fresh | kmod e44a5d85 fresh | vendor 34d96a53 fresh | rootfs-pkgs e0b95dae fresh | images f34bc2cf fresh
board.config   kernel a2f31a6c stale | kmod fresh | vendor fresh | rootfs-pkgs fresh | images fresh
kmods/*.conf   kernel fresh          | kmod 0d88ed68 STALE | vendor fresh | rootfs-pkgs fresh | images fresh
rootfs/newfile kernel fresh          | kmod fresh | vendor a42febfe STALE | rootfs-pkgs fresh | images fresh
tools/make-uki kernel fresh          | kmod fresh | vendor fresh | rootfs-pkgs fresh | images 01412793 STALE
variant.yaml   kernel fresh          | kmod fresh | vendor fresh | rootfs-pkgs fresh | images fresh   (see D1)
kernel stamp   kernel stale          | kmod efa02a80 STALE | vendor fresh | rootfs-pkgs 1c093121 STALE | images fresh
FORCE_ALL=1    all five stale
```
Chaining is exactly as designed: a kernel *input* edit flips only `kernel`, because
`conf_var`-based `kmod_hash` reads `stamp_get kernel` (the recorded value), so the
drivers flip only when the kernel stamp is really rewritten by a successful kernel
build (proven by writing a fake kernel stamp: kmod + rootfs-pkgs both went stale,
vendor/images unaffected).

### 4 — real incremental run (verify-4b / verify-4d)
```
[+] 1/6 kernel deb ...        kernel unchanged, skipped
[+] 2/6 out-of-tree driver debs
                              yt6801 unchanged, skipped
[+] 3/6 vendor deb ...        building (inputs changed or the deb is missing)
                              + etc/sdk-stamp-test          <- new file enters the vendor deb
[+] 5/6 Debian rootfs (gnome) stamp = 5d683b2f5c5c
[+]      incremental = reusing .../rootfs.tar, installing the changed debs
[+]      done: .../rootfs.tar (5.1G), kernel 7.2.0-qcom-next-20260826-7quecpih1
[+] 6/6 UKI and flash images  building (rootfs or image inputs changed)
[+] all done                  rc=0
$ tar tf out/quectel-pi-h1/rootfs.tar | grep sdk-stamp-test
./etc/sdk-stamp-test                                          (count=1)
```
Second run (file deleted before the run):
```
[+] 3/6 vendor deb ...        building (inputs changed or the deb is missing)
[+] 5/6 ...                   incremental = reusing .../rootfs.tar, installing the changed debs
[+] 6/6 ...                   building (rootfs or image inputs changed)
rc=0 ; tar tf ... | grep -c sdk-stamp-test  ->  0
```
dpkg did remove the file: the previous tar contained `./etc/sdk-stamp-test`, the new
tar does not, and the tar is packed from the extracted tree, so the file was gone from
disk before packing (dpkg treats it as an obsolete file of the reinstalled package; apt
prints no explicit "Removing" line for that).

## Code review — defects found

| # | Severity | Location | Defect |
|---|---|---|---|
| D1 | minor (diagnostics lie) | `build-firmware.sh:110-113` (`rootfs_pkgs_hash`) vs `build-firmware.sh:229-247` | `STAMPS_ONLY=1` hashes the *recorded* `out/<board>/rootfs.stamp` file, not the stamp the recipe files would produce, so after a `debian/recipes/*.yaml` or `VARIANT` change it prints `rootfs-pkgs … fresh` although the real run takes the FULL debos path. Proven: computed `ROOTFS_STAMP=0897c0c1…` vs recorded `5d683b2f…` while STAMPS_ONLY says fresh (`verify-3f`, `verify-3g`). Fix: print the computed `ROOTFS_STAMP` and the full/incremental decision in the STAMPS_ONLY block. |
| D2 | minor (5 GiB litter) | `tools/update-rootfs.sh:81-88` | `cleanup()` removes `$WORK` but never `$TAR.new`; a failed pack (`tar -cf "$TAR.new"`, line 199) leaves `out/<board>/rootfs.tar.new` (~5 GiB) behind. No half tar is ever renamed (the `mv` at 200 is the only write to `rootfs.tar`), so the atomicity claim holds — only the cleanup is incomplete. |
| D3 | minor (doc vs code) | `build-firmware.sh:12-13` vs `:229-231` | Header says `FORCE_ALL=1  ignore every stamp and rebuild everything`, but stage 5 is gated on `ROOTFS_FULL` (FORCE_ROOTFS / missing tar / stamp mismatch), so FORCE_ALL=1 still takes the *incremental* rootfs path. Behaviour is defensible (same result, cheaper), the sentence is wrong. |
| D4 | minor (naming drift) | `tools/update-rootfs.sh:16,35` vs `tools/lib.sh:17` | The incremental rootfs container is selected by `ROOTFS_IMAGE` (default `debos-trixie:2`) while the rest of the SDK exports `DEBOS_IMAGE` (default `debos-trixie:3`, used by `make-uki.sh`). Setting `DEBOS_IMAGE=…` therefore silently does not apply to stage 5, and the two paths can run in different images. |
| D5 | minor (robustness) | `build-firmware.sh:105-108` | `images_hash` fingerprints `rootfs.tar` by `stat -c '%s %Y'`; equal size + same second would skip stage 6. Practically unreachable (the tar takes minutes to build), but a content hash of `./boot` + `./usr/lib/linux-image-$KVER` would be exact and cheap. |
| D6 | nit | `tools/update-rootfs.sh:18` | `set -e` without `pipefail`; `awk … \| sort -V \| tail -1` (line ~145) and `tar -tf \| grep` checks cannot fail on the left-hand side. |
| D7 | nit | `tools/lib.sh:96-108` | `inputs_hash` on a *directory* hashes every file under it, not the pattern the build consumes (`*.conf`, `*.patch`). A stray editor `.swp`/`.rej`/`README` in `boards/<b>/kernel/patches` or `kmods/` forces a spurious kernel/kmod rebuild (safe direction, never a missed rebuild). |
| D8 | nit | `build-firmware.sh:164-172` | The vendor deb path is reconstructed as `${VENDOR_PKG}_${VENDOR_VER}+${KDEBVER}_arm64.deb`, duplicating the version scheme in `tools/build-vendor-debs.sh`. If that scheme changes, the stage rebuilds every run (never silently skips), so it is cosmetic. |

No defect was found in the areas that matter most: the stamp is written only after a
successful build in all six stages, the incremental path never renames a partial tar,
the incremental path re-verifies the installed `linux-image-$KVER` version and refuses
to leave the local apt source or `/media/apt-local-repo` in the tar, and a kernel
rebuild does reach the drivers through the stamp chain.

## Not verified (stated as such)
- A *failing* build never writing a stamp: read from the code only (`stamp_write`
  is always after the stage), not exercised — triggering it needs a broken build.
- `FORCE_ROOTFS=1` / full debos path and `USE_NATIVE=1`: not run (long build, and
  the task says to read the code path only).
- Rollback of a partially written `rootfs.tar` under power loss: only the
  `mv`-atomicity was inspected.
