# 11 — Stage 2 implementation: btrfs subvolume boot/rollback loop

- Date: 2026-12-31
- Role: teammate `stg2impl` (task #13), implementing Stage 2 of
  `03-integration-plan.md` only (no Stage 3 upgrade payload).
- State: source edits + offline mock verification only. **No commit, no debos
  build, no image generation, no flash, no on-board test.**
- All new files live under `boards/quectel-pi-h1/rootfs/` (shipped through the
  vendor deb); no shared script or recipe was touched.

## 1. Files added / changed

| Path (under repo root) | Mode | Purpose |
|---|---|---|
| `boards/quectel-pi-h1/rootfs/etc/default/quectel-ota` | 0644 | Board defaults (`SYS_PARTLABEL=system`, `ESP_PARTLABEL=efi`, `ESP_MOUNT=/boot/efi`, `ESP_UKI_NAME=linux-qcm6490-idp.efi`, `OTA_META_DIR=ota-meta`, `TOP_MOUNT=/mnt/ota-top`, `INIT_SUBVOL=@system`, `BACKUP_SUBVOL=@backup`, `BOOT_FAIL_THRESHOLD=3`, `STATE_DIR=/var/lib/quectel-ota`); `${VAR:-default}` style so env overrides work |
| `boards/quectel-pi-h1/rootfs/usr/sbin/ota_run` | 0755 | Control tool: `current`, `list`, `init [--force]`, `backup`, `restore`, `rollback <vol>`, `delete <vol>`, `boot-confirm`, `upgrade` (placeholder, exits 1) |
| `boards/quectel-pi-h1/rootfs/usr/lib/quectel-ota/ota-initramfs` | 0755 | Subvolume selection algorithm run inside initramfs |
| `boards/quectel-pi-h1/rootfs/etc/initramfs-tools/hooks/quectel-ota` | 0755 | `manual_add_modules btrfs`, copies selector to `/usr/lib/quectel-ota/ota-initramfs` and config to `/etc/default/quectel-ota` |
| `boards/quectel-pi-h1/rootfs/etc/initramfs-tools/scripts/local-top/quectel-ota` | 0755 | local-top entry point (`prereqs` prints empty), invokes selector |
| `boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-ota-init.service` | 0644 | First-boot conversion (oneshot, `After=local-fs.target`, `Before=multi-user.target`, `ConditionPathExists=!/ota-meta/init_failed`, `ExecStart=/usr/sbin/ota_run init`, `RemainAfterExit=yes`) |
| `boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-ota-boot.service` | 0644 | Boot confirmation / backup restore (oneshot, `After=local-fs.target quectel-ota-init.service`, `Before=multi-user.target`, `ExecStart=/usr/sbin/ota_run boot-confirm`, `RemainAfterExit=yes`; no `fct_done_flag` condition) |
| `boards/quectel-pi-h1/rootfs/etc/systemd/system/multi-user.target.wants/quectel-ota-init.service` | symlink | `-> ../quectel-ota-init.service` |
| `boards/quectel-pi-h1/rootfs/etc/systemd/system/multi-user.target.wants/quectel-ota-boot.service` | symlink | `-> ../quectel-ota-boot.service` |
| `boards/quectel-pi-h1/board.env` | edit | `VENDOR_VER=21` -> `VENDOR_VER=22` only (left `SYSTEM_GIB=12` and other dirty files untouched) |
| `log/2026-12-29-quectel-ota-btrfs/11-stage2-implementation.md` | new | this document |

## 2. Initramfs mechanism — evidence from `out/quectel-pi-h1/rootfs.tar`

Read directly from the built Debian trixie rootfs tar (no debos run):

- `./usr/share/initramfs-tools/init`: sources `. /scripts/local` then calls
  `mount_top` -> `mountroot`; `root=` is parsed into `ROOT`, cmdline
  `rootflags=` into `ROOTFLAGS="-o ..."`, `ROOTFSTYPE` starts empty.
- `./usr/share/initramfs-tools/scripts/local`: `mount_top()` -> `local_top()` ->
  `run_scripts /scripts/local-top`. `local_mount_root()` calls `local_top`
  first, then resolves `ROOT`, detects `FSTYPE` via `get_fstype`, and mounts:
  `mount ${roflag} ${FSTYPE:+-t "${FSTYPE}"} ${ROOTFLAGS} "${ROOT}" "${rootmnt}"`.
- `./usr/share/initramfs-tools/hook-functions` `cache_run_scripts()`: each
  `/scripts/<dir>` gets an `ORDER` file containing one line per script
  (`/scripts/local-top/<name> "$@"`, executed as a subprocess) followed by
  `[ -e /conf/param.conf ] && . /conf/param.conf`.
  Consequences: variables assigned inside a local-top script do **not** leak
  back to the init shell; the supported channel is writing `/conf/param.conf`,
  which is sourced into the init shell right after the script returns.
- `./usr/sbin/mkinitramfs`: copies all files under
  `/etc/initramfs-tools/scripts/` into `/scripts/...` (so
  `scripts/local-top/quectel-ota` is included automatically), then runs hooks
  (`/etc/initramfs-tools/hooks/*`); `zz-busybox` copies `/usr/bin/busybox` and
  symlinks every applet into `/bin` (`MODULES=most`, `BUSYBOX=auto`,
  `COMPRESS=zstd` in the tar's `initramfs.conf`).
- Chosen hand-off: the selector writes
  `ROOTFLAGS="-o subvol=<target>"` and `ROOTFSTYPE=btrfs` to
  `/conf/param.conf` (atomic-ish temp + sync + mv; `/conf` is rootfs ramfs and
  writable). Stock `local_mount_root` then mounts the chosen subvolume. The
  selector unmounts its temporary top-level mount (at `TOP_MOUNT`) before
  returning; UKI cmdline is unchanged (`root=/dev/disk/by-partlabel/system`).
- Required initramfs commands: only `sh`, `mount`, `umount`, `mkdir`, `cat`,
  `tr`, `sleep`, `rm`, `mv`, `sync` (all busybox applets). No `btrfs` binary is
  needed at boot (only the kernel `btrfs` module, added by the hook).

## 3. Algorithm implemented

### 3.1 `ota-initramfs` (local-top)

1. Source `/etc/default/quectel-ota` if present (env vars still win).
2. Wait up to `OTA_WAIT_SECS` (default 20 s) for
   `/dev/disk/by-partlabel/$SYS_PARTLABEL`.
3. Mount top-level (`subvolid=5`) at `TOP_MOUNT` (temporary).
4. Read and trim `ota-meta/current_vol`; validate `^@[A-Za-z0-9._-]+$`.
   - Missing/empty -> first boot/flat top-level: log, exit 0, set no
     `param.conf` (stock local mounts top-level).
5. Decision:
   - invalid name or target subvolume directory missing -> fallback chain:
     `@backup` -> `@system` -> top-level (no `ROOTFLAGS`), log reason.
   - `restore_flag` exists in `$TOP/$vol/restore_flag` OR
     `ota-meta/boot_fail_vol == vol` -> recovery subvolume (`@backup` first).
   - `attempts + 1 >= threshold` -> write `boot_fail_vol=vol`,
     `boot_attempts=0` -> recovery subvolume.
   - otherwise write `boot_attempts=attempts+1` -> target `vol`.
   - Recovery/fallback never selects the excluded failed `vol` again.
6. If a target subvolume was selected, write `/conf/param.conf` atomically;
   otherwise leave top-level for stock mount.
7. Unmount the temporary top-level mount via `trap ... EXIT INT TERM HUP`.
8. Logging goes to `/dev/kmsg` (or stdout if unavailable / disabled in tests).

### 3.2 `ota_run`

- Config sourced from `${OTA_CONFIG:-/etc/default/quectel-ota}`; env overrides
  supported for testability: `OTA_SYS_DEV`, `OTA_ESP_DEV`, `OTA_PROC_MOUNTS`,
  `OTA_ROOT_DIR`, `OTA_REBOOT_CMD`, `OTA_NO_REBOOT`, plus all config vars
  (`TOP_MOUNT`, `ESP_MOUNT`, `STATE_DIR`, ...).
- Top-level mount helper: `mount -t btrfs -o subvolid=5 $OTA_SYS_DEV $TOP_MOUNT`,
  unmounted on exit trap. No resize anywhere.
- Atomic metadata writes: `printf > file.tmp.$$; sync; mv -f; sync`.
- Subvolume name check `^@[A-Za-z0-9._-]+$`; `@backup` rejected for
  `rollback`; `delete` refuses current subvolume, `@system` and `@backup`.
- `init`:
  - idempotent: valid `current_vol` -> exit 0 (message mentions reboot if
    still running top-level);
  - refuses if running from a subvolume while `current_vol` is missing;
  - failure marker `ota-meta/init_failed`: automatic re-run prints warning and
    exits 0 (no reboot loop); `init --force` removes the marker;
  - removes stale `@system`/`@backup` (pointer was never written);
  - tries `btrfs subvolume snapshot <top-level> @system`; on failure (expected
    if btrfs forbids snapshotting subvolid 5) creates `@system` and copies the
    top-level with `tar -C <top> --one-file-system` excluding `./@system`,
    `./@backup`, `./ota-meta`, and the `TOP_MOUNT` relative path (prevents
    recursing into the secondary top-level mount); verifies `etc/os-release` /
    systemd presence;
  - removes `ota-meta` from `@system`;
  - requires and copies ESP UKI into `@system/var/lib/quectel-ota/current.efi`
    + `.md5` (mounts `vfat PARTLABEL=efi` at `/boot/efi` if not mounted);
  - snapshots `@system` -> `@backup`; clears `boot_attempts`/`boot_fail_vol`;
    atomically writes `current_vol=@system`; sync; reboots (unless
    `OTA_NO_REBOOT=1`);
  - any failure before pointer write calls `init_mark_failed` (writes
    `ota-meta/init_failed`, exit 1) so the service condition blocks retries.
- `backup`: requires valid `current_vol` non-`@backup`; ensures the current
  subvolume has `STATE_DIR/current.efi`; deletes old `@backup`; snapshots
  current -> `@backup`; strips `restore_flag`; sync.
- `restore` / `restore_from_backup` (also used by `boot-confirm`): reads
  `current_vol` target (must be valid, non-`@backup`); deletes target if
  present; snapshots `@backup` -> target; removes `restore_flag` in target;
  restores ESP UKI from `@backup/STATE_DIR/current.efi` via temp + md5 check +
  sync + atomic `mv` + re-check; clears `boot_attempts`/`boot_fail_vol`;
  rewrites `current_vol`; sync.
- `rollback <vol>`: verifies target exists and has `STATE_DIR/current.efi`;
  writes UKI to ESP atomically; clears target `restore_flag` and boot counters;
  writes `current_vol=vol`; prints "reboot to switch" (does not auto-reboot).
- `delete <vol>`: guarded deletion (inode 256 -> `btrfs subvolume delete`,
  otherwise `rm -rf` for plain directories/mocks).
- `boot-confirm`:
  - running from top-level -> no-op (init service handles first boot);
  - running from `@backup` -> `restore_from_backup`, sync, reboot;
  - normal subvolume -> clears `boot_attempts`, `boot_fail_vol`,
    `/restore_flag`; best-effort ensures `STATE_DIR/current.efi`; logs.
- `upgrade`: exits 1 with "not implemented yet (Stage 3 payload support
  pending)".
- `current` prints `/@<subvol>` from `/proc/mounts` (`subvol=` option on `/`),
  or `/` for top-level; `list` lists `@*` dirs on top-level with
  current/backup markers and boot metadata.
- All helper functions use `local` so dash/busybox global-variable collisions
  cannot clobber caller variables (a real bug caught by mock tests).

## 4. Verification executed (offline, mock only)

Syntax:

- `sh -n`, `dash -n`, and `busybox sh -n` all rc=0 for `ota_run`,
  `ota-initramfs`, hook, and local-top script.

Mock harness (temporary `/tmp/ota-mock-*`, PATH shims for `mount`, `umount`,
`sync`, `reboot`, `btrfs`):

- `ota-initramfs` matrix (all expectations met, rc=0, param.conf shown):
  - no `current_vol` -> no param.conf (stock top-level);
  - `@system`, no attempts -> writes `attempts=1`, param
    `ROOTFLAGS="-o subvol=@system"` + `ROOTFSTYPE=btrfs`;
  - attempts=2 threshold=3 -> `boot_fail_vol=@system`, `attempts=0`,
    param `subvol=@backup`;
  - `restore_flag` in `@v2` -> param `@backup`;
  - `boot_fail_vol=@v2` with `current_vol=@v2` -> param `@backup`;
  - missing `@v9` -> fallback `@backup`, then `@system` when backup absent,
    then top-level (no param) when both absent;
  - invalid `../evil` -> fallback `@backup`;
  - normal `@v3` -> attempts=1, param `@v3`;
  - failed `@system` without `@backup` -> top-level (does not re-select
    excluded `@system`);
  - missing device -> no param.
- `ota_run` matrix (mock top-level dirs + btrfs shim; dash and sh):
  - `init` with top-level snapshot refused -> tar-copy fallback creates
    `@system` without `ota-meta`, copies UKI to
    `@system/var/lib/quectel-ota/current.efi` (+md5), creates `@backup`
    snapshot, writes `current_vol=@system`, calls reboot shim; second `init`
    is idempotent (no reboot);
  - `init` with top-level snapshot allowed -> same end state via snapshot;
  - `init` with missing ESP UKI -> rc=1, no `current_vol`, writes
    `ota-meta/init_failed`; second run returns 0 without reboot; `--force`
    retries and fails again;
  - `list` / `current` (`/` top-level, `/@system`, `/@v3` from
    `/proc/mounts` field 4 `subvol=`);
  - `backup` refreshes `@backup` with current UKI; `rollback @v5` writes UKI
    to ESP and pointer; rejects `@backup`, missing subvolume, invalid name;
  - `delete` deletes non-current `@v3`; refuses current `@v2`, `@system`, and
    missing volume;
  - `restore` rebuilds corrupt `@v4` from `@backup` and restores ESP UKI;
  - `boot-confirm` on normal `@system` clears `boot_attempts`,
    `boot_fail_vol`, `/restore_flag`; on `@backup` recreates target from
    backup, restores UKI, clears flags, writes pointer, calls reboot; on
    top-level is a no-op;
  - `upgrade` rc=1 placeholder; unknown command rc=2 usage.
- Note: the mock btrfs shim emulates snapshot/create/delete as directory
  copies; real btrfs semantics and top-level snapshot behavior remain
  unverified.

## 5. Not verified / risks (must be checked on a real build and board)

- **No debos/rootfs rebuild:** hook execution in `update-initramfs`, actual
  initramfs contents (`btrfs.ko`, `/scripts/local-top/quectel-ota`,
  `/usr/lib/quectel-ota/ota-initramfs`, `/etc/default/quectel-ota`) and vendor
  deb packaging (`dpkg-deb -c`, root/root ownership, relative symlinks,
  0755 modes) were not built here.
- **Initramfs runtime:** `/conf/param.conf` writability and the ORDER sourcing
  timing were derived from trixie initramfs-tools source in the rootfs tar,
  not observed on hardware. udev `/dev/disk/by-partlabel/system` timing is
  handled by a bounded 20 s wait but unverified.
- **btrfs semantics:** whether `btrfs subvolume snapshot` of the top-level
  (subvolid 5) is allowed on this kernel/btrfs-progs; the tar-copy fallback
  runs on a live root and can race with changing files (risk documented in
  03). `btrfs subvolume delete`/snapshot behavior after power loss unverified.
- **ESP:** `/boot/efi` is `noauto` in the image; `ota_run` mounts it on demand
  with `-t vfat PARTLABEL=efi`. Mount success, writability, free space and
  atomic UKI replace on the real ESP unverified.
- **Boot-confirm timing:** `After=local-fs.target` counts as success before
  graphics/network health checks; `ConditionPathExists=!/ota-meta/init_failed`
  only works while the top-level root exposes `/ota-meta` as its own directory
  (true on first-boot top-level; after conversion `ota-meta` is removed from
  `@system`, condition passes and `ota_run init` no-ops on existing pointer).
- **Systemd behavior:** ordering `quectel-ota-init` before `quectel-ota-boot`
  and reboot from inside a oneshot unit (plus `Before=multi-user.target`) were
  not observed on hardware; no restart loop was tested under real systemd.
- **btrfs-progs presence:** `ota_run` requires `btrfs` from the future rootfs
  build (`02` rootfs.tar currently lacks `btrfs-progs`; Stage 1 recipe change
  is expected to add it).
- **On-board end-to-end:** first boot conversion, second boot selecting
  `@system`, restart counter reaching threshold, `restore_flag` rollback,
  `rollback @system` and ESP UKI md5 comparison were **not** run on hardware.
  No image was built or flashed in this task.

## 6. Rollback

```bash
cd /home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK
rm -rf boards/quectel-pi-h1/rootfs/etc/default/quectel-ota \
       boards/quectel-pi-h1/rootfs/etc/initramfs-tools/hooks/quectel-ota \
       boards/quectel-pi-h1/rootfs/etc/initramfs-tools/scripts/local-top/quectel-ota \
       boards/quectel-pi-h1/rootfs/usr/lib/quectel-ota \
       boards/quectel-pi-h1/rootfs/usr/sbin/ota_run \
       boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-ota-init.service \
       boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-ota-boot.service \
       boards/quectel-pi-h1/rootfs/etc/systemd/system/multi-user.target.wants/quectel-ota-init.service \
       boards/quectel-pi-h1/rootfs/etc/systemd/system/multi-user.target.wants/quectel-ota-boot.service
# revert only VENDOR_VER 22 -> 21 (keep SYSTEM_GIB=12 and other dirty edits)
```

`board.env`: set line `VENDOR_VER=22` back to `21` (do not `git checkout` the
whole file; HEAD has 19 and the tree carries other uncommitted changes).
