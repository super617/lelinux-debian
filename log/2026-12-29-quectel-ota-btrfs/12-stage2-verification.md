# 12 — Stage 2 independent verification (task #14)

- Date: 2026-12-31
- Verifier: teammate `stg2verify` (independent of `stg2impl`)
- Scope: Stage 2 implementation in `boards/quectel-pi-h1/rootfs/` and `board.env`,
  against Stage 2 of `03-integration-plan.md` and the claims in
  `11-stage2-implementation.md`.
- Method: read-only repo verification, read-only extraction of
  `out/quectel-pi-h1/rootfs.tar` to `/tmp`, and an independently written mock
  harness (temporary `/tmp/stg2verify-mock-*`, PATH shims). No source file was
  edited; no commit, no debos/rootfs rebuild, no image generation, no flash.
- Summary: **Stage 2 functional matrix PASS (157 assertions), with 2 minor
  FAIL findings**: (1) `ota-initramfs` has a 3-line comment block (limit is
  2 lines), (2) a failed `mv` during atomic metadata write leaves a `.tmp.<pid>`
  file behind (the old metadata itself is preserved). No blocking functional
  defect was found in the mock/static checks.

## A. Static / packaging shape

| Check | Result | Evidence |
|---|---|---|
| `sh -n`, `bash -n`, `busybox sh -n`, `dash -n` on all 4 shell files | **PASS** | All four scripts (`ota_run`, `ota-initramfs`, `hooks/quectel-ota`, `scripts/local-top/quectel-ota`) returned rc=0 under every available shell (`sh=ok bash=ok busybox=ok dash=ok`). |
| Script executable permissions `0755` | **PASS** | `stat -c '%a %U:%G %n'` → all four scripts `755`; `etc/default/quectel-ota` and the two unit files are `664` (`-rw-rw-r--`). Note: 11-stage2-implementation.md lists 0644 for config/unit files; actual worktree mode is 0664. Packaging ownership/mode in a vendor deb was not built/verified here. |
| Wants symlinks relative and target correct | **PASS** | `readlink` → `../quectel-ota-init.service`, `../quectel-ota-boot.service`; `readlink -f` resolves to the two existing unit files under `etc/systemd/system/`. |
| `VENDOR_VER=22` | **PASS** | `grep -n '^VENDOR_VER=' boards/quectel-pi-h1/board.env` → `38:VENDOR_VER=22`. |
| Only expected files changed; no shared script/config.env change | **PASS (Stage 2 scope; dirty-worktree caveat)** | New Stage 2 files timestamps 19:46–19:49; pre-existing dirty shared files (`build-firmware.sh`, `tools/lib.sh`, `tools/make-flash-image.sh`, `tools/update-rootfs.sh`, `debian/recipes/rootfs.yaml`, untracked `config.env`) are timestamped 09:49–09:59. `git diff` on those shared files contains btrfs-rootfs changes but no Stage 2 OTA names/commands (`quectel-ota`, `ota_run`, `boot-confirm`). `git diff -- board.env` shows `VENDOR_VER 19→22` plus pre-existing `SYSTEM_GIB 8→12`; Stage 2 doc attributes only 21→22. Global `git status` is not clean because earlier work is uncommitted. |
| Comments English, ≤ 2 lines | **FAIL (minor)** | `boards/quectel-pi-h1/rootfs/usr/lib/quectel-ota/ota-initramfs:2-4` is a 3-line English comment block. Other new files pass: `ota_run:2-3` (2 lines), hook:2 (1 line), local-top:2-3 (2 lines), config:1-2 (2 lines). Inline shellcheck comments are 1 line. |
| No board name written into shared scripts | **PASS for Stage 2 / NOTE pre-existing** | No board name was added by Stage 2; all new Stage 2 files live under `boards/quectel-pi-h1/rootfs/`. A repo-wide grep still finds pre-existing board paths in tracked-clean `tools/get-bootaa64.sh:6,16,63,67` (`debian/quectel-pi-h1/hw/bootaa64.efi`); that file is not modified by Stage 2. |

## B. initramfs-tools mechanism check

Evidence extracted read-only from `out/quectel-pi-h1/rootfs.tar` (initramfs-tools
`0.148.4` from its dpkg status; tar mtime `Dec 31 07:30`, before Stage 2 files):

| Check | Result | Evidence |
|---|---|---|
| local-top runs in subprocess, variables do not leak | **PASS** | `./usr/share/initramfs-tools/hook-functions:1018-1031` (`cache_run_scripts`) writes each line as `/scripts/local-top/<name> "$@"`, followed by `[ -e /conf/param.conf ] && . /conf/param.conf`. At runtime `./usr/share/initramfs-tools/scripts/functions:119-125` (`run_scripts`) sources `ORDER` (`. "${initdir}/ORDER"`); the script path line executes as an external process, so shell variables assigned inside the selector do not propagate. |
| `/conf/param.conf` sourced after local-top | **PASS** | Same `ORDER` template lines 1029-1030: the param file is sourced in the init shell immediately after each boot script returns. |
| `ROOTFLAGS` / `ROOTFSTYPE` take effect | **PASS** | `./usr/share/initramfs-tools/init:55-58` exports `ROOTFLAGS` and `ROOTFSTYPE`; `:100-108` parses cmdline values; `./usr/share/initramfs-tools/scripts/local:155-159` sets `FSTYPE=${ROOTFSTYPE}` when non-empty/non-auto, and `:173` mounts with `mount ${roflag} -t "${FSTYPE}" ${ROOTFLAGS} "${ROOT}" "${rootmnt}"`. `init:311-312` unsets them after switch. |
| Hook and `scripts/local-top` included by mkinitramfs | **PASS (source mechanism)** | `./usr/sbin/mkinitramfs:393-407` copies both `/usr/share/initramfs-tools/scripts/*` and `/etc/initramfs-tools/scripts/*` into `$DESTDIR/scripts`; `:441-442` runs hooks from `/usr/share/initramfs-tools/hooks` and `/etc/initramfs-tools/hooks`; `:445-447` calls `cache_run_scripts` for each script dir. Actual rebuilt initrd was not available (see D). |
| Hook adds btrfs module and selector/config; no missing commands | **PASS** | Hook:19 calls `manual_add_modules btrfs`; btrfs.ko exists in tar at `./usr/lib/modules/7.2.0-qcom-next-20260826/kernel/fs/btrfs/btrfs.ko`. Current `/etc/initramfs-tools/modules` has only comments, so explicit addition is required. Hook copies config via `copy_file` and selector via `copy_exec` (functions exist in rootfs `hook-functions:97-102,179-260`). `initramfs.conf` has `MODULES=most`, `BUSYBOX=auto`, `COMPRESS=zstd`; `hooks/zz-busybox` copies `/usr/bin/busybox` and links every `--list-long` applet. Target arm64 busybox is `BusyBox v1.37.0 (Debian 1:1.37.0-6+b9)`; running it under `qemu-aarch64-static` gave 271 applets, including `sh`, `mount`, `umount`, `mkdir`, `tr`, `sleep`, `rm`, `mv`, `sync`, `cat`, `printf`, `echo`, `test`. Busybox `sh` also executed `local`/`read` (`1:ok`). All commands used by the selector are available or shell builtins. |
| `scripts/local-top/quectel-ota` `prereqs` return value | **PASS** | `scripts/local-top/quectel-ota:4-8` prints an empty prerequisite list and exits 0 for `prereqs`; hook:5-11 does the same. `hook-functions:get_prereq_pairs` tolerates empty prereq output; `get_prereq_pairs | tsort` therefore produces no extra ordering dependency. |

Note: `scripts/local-top/quectel-ota` is a wrapper that always ends with
`exit 0`; if the selector binary is absent or fails, it falls back to stock
top-level mounting. This matches the safe-fallback intent, but actual failure
behaviour in a real initrd was not observed.

## C. Independent mock tests

Harness authored here, not the implementer's tests: temporary
`/tmp/stg2verify-harness.sh`, fresh temp trees per case, PATH shims for
`mount`, `umount`, `sync`, `reboot`, `btrfs`, `stat`, `mv`, logging to a temp
log. `btrfs` shim emulates snapshot/create/delete (snapshot is a tar copy;
stat shim returns inode 256 for `@*` paths to exercise the subvolume-delete
branch). The scripts under test are the actual repo files, loaded with the
repo `etc/default/quectel-ota`. Both host `sh` (bash on this host) and `dash`
were run; both produced the same result:

```text
SUMMARY: PASS=157 FAIL=1   (bash/sh run)
SUMMARY: PASS=157 FAIL=1   (dash run)
```

### C1. `ota-initramfs` selector

| Case | Result | Key observed evidence |
|---|---|---|
| No `current_vol` → no intervention | **PASS** | rc=0; no `param.conf`; no metadata writes; top mounted `subvolid=5` then `umount` logged. |
| Normal `@system`: attempts 1→2→3 threshold | **PASS** | Run1 `boot_attempts=1`, param `ROOTFLAGS="-o subvol=@system"`; run2 attempts=2; run3 attempts=0, `boot_fail_vol=@system`, param `subvol=@backup`; top unmounted after every run; no temp files left. |
| `restore_flag` in subvolume root `@v2` | **PASS** | param `subvol=@backup`; existing `boot_attempts=1` unchanged; top unmounted. |
| Missing `current_vol` target `@v9` fallback chain | **PASS** | With `@backup` → `@backup`; without `@backup` but with `@system` → `@system`; with neither → no `param.conf`, rc=0, logs top-level fallback, top unmounted. |
| Invalid `current_vol` (`../evil`) | **PASS** | Falls back to `@backup`, no temp leftovers. |
| `boot_fail_vol == current_vol` (`@v2`) | **PASS** | param `subvol=@backup`; attempts unchanged. |
| Missing device | **PASS** | rc=0; no param, no mount/umount calls, output reports device not found. |
| Atomic metadata write + temp top unmount | **FAIL (minor) / atomic preservation PASS** | Injecting `mv` failure for `ota-meta/boot_attempts`: old `boot_attempts=1` preserved, warning logged, `param.conf` still written for `@system`; however `ota-meta/boot_attempts.tmp.<pid>` was left behind. Normal paths leave no `.tmp*`. Every mounted top-level path logged `umount "$TOP"` via exit trap. |

### C2. `ota_run`

| Case | Result | Key observed evidence |
|---|---|---|
| `init` snapshot success path | **PASS** | rc=0; `@system`/`@backup` created; top-level content copied; `ota-meta` removed from `@system`; `current_vol=@system`; UKI copied to `@system/var/lib/quectel-ota/current.efi` with matching `.md5`; reboot shim called once; top unmounted; no `.tmp*` leftovers. |
| `init` snapshot refused → tar-copy fallback | **PASS** | Forced `btrfs subvolume snapshot $TOP ...` failure: logged fallback, created `@system` via `btrfs subvolume create` + tar copy (content marker copied), `ota-meta` absent from `@system`, UKI+md5, `@backup`, `current_vol=@system`, reboot once, no temp leftovers. |
| `init` failure path | **PASS** | Missing ESP UKI → rc=1, no `current_vol`, `ota-meta/init_failed` written, no reboot, top+ESP unmounted. Plain rerun → rc=0 skip, no reboot, `current_vol` still absent. `init --force` retries and fails again with no pointer/reboot. |
| Repeated `init` idempotent | **PASS** | Second run rc=0, reports already initialized, no additional reboot, `current_vol` unchanged. |
| `boot-confirm` normal subvolume | **PASS** | Fake `/proc/mounts` `subvol=/@system`: clears `boot_attempts`, `boot_fail_vol`, root `/restore_flag`; leaves `current_vol`; no reboot; top unmounted. |
| `boot-confirm` from `@backup` | **PASS** | Fake `/proc/mounts` `subvol=/@backup`: corrupt `@v4` removed and rebuilt from `@backup`; `@v4/restore_flag` removed; ESP UKI replaced with backup UKI (cmp match); `current_vol=@v4`; boot markers cleared; reboot shim called once; `@backup` intact; no ESP temp leftovers. |
| `boot-confirm` from top-level | **PASS** | rc=0; metadata unchanged; no reboot; log had zero mount calls (no-op). |
| `rollback` rejects bad targets | **PASS** | `@backup`, `../evil`, `@missing` all rc!=0; `current_vol` and ESP UKI unchanged; no reboot. |
| `rollback @v5` valid path | **PASS** | rc=0; `current_vol=@v5`; ESP UKI replaced with `@v5` backup; target `restore_flag` removed; boot markers cleared; no auto-reboot. |
| `delete` guards and valid delete | **PASS** | Rejects current `@v2`, `@system`, `@backup`, `../evil`, `@missing`; all existing dirs kept. `delete @v3` rc=0, `@v3` removed via `btrfs subvolume delete` (shimmed inode 256 path); no reboot. |
| `current` / `list` parsing of `/proc/mounts` | **PASS** | Synthetic mounts: top-level `rw` → `/`; `subvol=/@system` → `/@system`; `rw,noatime,subvol=/@v3` → `/@v3`. `list` printed `current_vol: @system`, `@system (current)`, `@backup (backup)`, `@v3`, `boot_attempts: 2`, `init_failed: yes`; top unmounted. |
| `upgrade` placeholder | **PASS** | rc!=0 with "not implemented" message (expected Stage 2 placeholder). |

### C3. Safety / destructive-path review

- All user-supplied subvolume names are validated by `valid_name`/`valid_vol_name`
  and appear quoted in `rm`/`cp`/`mv`/`btrfs` commands; path traversal
  (`../evil`) was rejected in both selector and `ota_run` tests.
- Shellcheck (`-s sh`) results: mainly `SC3043` (`local` is non-POSIX; it works
  in both `dash` and busybox ash, and both runtime paths were exercised),
  `SC2115` on `rm -rf "$TOP_MOUNT/$INIT_SUBVOL/$OTA_META_DIR"` (values are
  defaulted non-empty, but `${var:?}` hardening would be safer), and `SC2015`
  informational on `init_mark_failed`'s `&& ... || true` chain. No unquoted
  user path was found in a destructive command.
- Observations, not observed failures:
  - `$OTA_REBOOT_CMD` is intentionally unquoted in `ota_run` (default
    `reboot`); a path containing whitespace would be split.
  - `copy_top_level_content` returns the pipeline status of the second `tar`;
    a failure of the first (source read) `tar` may not be captured.
  - `meta_write` has the same "temp file left on failed `mv`" pattern as
    `ota-initramfs` `write_meta`; only the selector case was injected.

## D. Not verified / limitations

- **Not built:** no debos/rootfs rebuild, no `update-initramfs` execution, no
  actual initrd inspection. `out/quectel-pi-h1/rootfs.tar` is stale
  (`Dec 31 07:30`, before Stage 2 files at 19:46) and contains none of the
  Stage 2 files; its dpkg status also does not show `btrfs-progs`.
- **Not booted:** no on-board initramfs selection, no `/conf/param.conf`
  runtime observation, no udev `/dev/disk/by-partlabel/system` timing test, no
  systemd ordering/reboot test.
- **Not real btrfs:** mock only. Real top-level snapshot (`subvolid=5`) support,
  real snapshot/delete semantics, real inode 256 check, live-root tar copy
  consistency, and power-loss atomicity remain unverified.
- **Not real ESP/UKI:** ESP mount/write/free-space, atomic UKI replacement on
  real vfat, UKI boot selection, and full restore-to-backup end-to-end were not
  tested.
- **Not tested here:** grow-rootfs/btrfs resize, real `/proc/mounts` format on
  the board, full Stage 3 payload/upgrade path (placeholder only), and
  packaging ownership/permissions inside the built vendor deb.

## Final conclusion

Stage 2 logic covered by the plan passed the independent mock matrix and the
initramfs-tools source-mechanism audit. Two minor findings should be fixed
before considering the stage clean: trim the 3-line comment in
`ota-initramfs` to ≤2 lines, and remove the temp metadata file when `mv` fails
(or accept/document the leftover as harmless). No blocking functional defect
was demonstrated; the remaining risk is the unexecuted real build/boot/btrfs/ESP
integration, which must be verified on hardware in the next stage.
