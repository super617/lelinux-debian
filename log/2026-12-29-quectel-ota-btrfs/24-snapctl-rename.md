# 24 — Rename OTA tooling to snapctl/snap, drop first-boot auto-conversion, rebuild (task #27)

- Date: 2027-01-01 (UTC)
- Role: teammate `snapimpl2` (task #27): implementation + one `buildall` run.
- Scope: rename the OTA-named pieces to snapctl/snap, remove the first-boot
  auto-conversion service, update references, rebuild the image, verify the
  artifacts offline. **No flash, no commit.**
- Note: on entry the working tree already carried an intermediate state from an
  earlier pass (`ota_run` -> `ota-ctl` in the index/worktree,
  `quectel-ota-init.service` and its wants link deleted, `quectel-ota-boot`
  service switched to `ota-ctl`). This task completed the rename from that
  state to the final `snapctl/snap` naming.

## 1. Naming mapping applied

| Before | After |
|---|---|
| `rootfs/usr/sbin/ota_run` (intermediate `ota-ctl`) | `rootfs/usr/sbin/snapctl` (0755) |
| `rootfs/usr/lib/quectel-ota/ota-initramfs` | `rootfs/usr/lib/snapctl/initramfs-selector` (0755) |
| `rootfs/etc/initramfs-tools/hooks/quectel-ota` | `rootfs/etc/initramfs-tools/hooks/snapctl` (0755) |
| `rootfs/etc/initramfs-tools/scripts/local-top/quectel-ota` | `rootfs/etc/initramfs-tools/scripts/local-top/snapctl` (0755) |
| `rootfs/etc/default/quectel-ota` | `rootfs/etc/default/snapctl` (0644) |
| `rootfs/etc/systemd/system/quectel-ota-boot.service` | `rootfs/etc/systemd/system/quectel-pi-h1-snap-boot.service` (0644) |
| `rootfs/etc/systemd/system/quectel-ota-init.service` (+ wants link) | removed |
| `multi-user.target.wants/quectel-ota-boot.service` | `multi-user.target.wants/quectel-pi-h1-snap-boot.service -> ../quectel-pi-h1-snap-boot.service` |
| `OTA_META_DIR` (default `ota-meta`) | `META_DIR` (default `snap-meta`) |
| `STATE_DIR` default `/var/lib/quectel-ota` | `/var/lib/snapctl` |
| `OTA_CONFIG` | `SNAPCTL_CONFIG` (`/etc/default/snapctl`) |
| `OTA_SYS_DEV` / `OTA_ESP_DEV` / `OTA_PROC_MOUNTS` / `OTA_ROOT_DIR` / `OTA_REBOOT_CMD` / `OTA_NO_REBOOT` / `OTA_WAIT_SECS` / `OTA_INITRAMFS_IMPL` | `SNAPCTL_*` equivalents |
| `OTA_TOP` / `OTA_PARAM_CONF` / `OTA_KMSG_DISABLE` (selector) | `SNAPCTL_TOP` / `SNAPCTL_PARAM_CONF` / `SNAPCTL_KMSG_DISABLE` |
| `TOP_MOUNT` default `/mnt/ota-top` | `/mnt/snap-top` |
| selector log prefix `quectel-ota:` | `snapctl:` |
| script info/die prefix `ota_run:` / `ota-ctl:` | `snapctl:` |
| `boards/quectel-pi-h1/board.env` `VENDOR_VER=23` | `VENDOR_VER=24` |

`quectel-pi-h1-snap-boot.service`: `After=local-fs.target`,
`Before=multi-user.target`, `ExecStart=/usr/sbin/snapctl boot-confirm`,
`RemainAfterExit=yes`. First boot no longer auto-converts: the initramfs
selector leaves the stock btrfs top-level mount when `snap-meta/current_vol` is
absent, and `snapctl boot-confirm` is a no-op on top-level.

## 2. Files changed (all under `boards/quectel-pi-h1/`)

- Renamed (git mv): `rootfs/usr/sbin/ota_run` -> `snapctl`,
  `rootfs/usr/lib/quectel-ota/ota-initramfs` ->
  `rootfs/usr/lib/snapctl/initramfs-selector`, hook, local-top script,
  `etc/default/quectel-ota` -> `snapctl`,
  `etc/systemd/system/quectel-ota-boot.service` ->
  `quectel-pi-h1-snap-boot.service`.
- Deleted: `etc/systemd/system/quectel-ota-init.service` and
  `multi-user.target.wants/quectel-ota-init.service`.
- New relative symlink:
  `etc/systemd/system/multi-user.target.wants/quectel-pi-h1-snap-boot.service`
  -> `../quectel-pi-h1-snap-boot.service`.
- Content edits: all renamed scripts/config/unit updated as in §1.
- `board.env`: `VENDOR_VER=23` -> `24` only.
- Repo-wide source grep (`boards`, `tools`, `debian`, `quectel_build`,
  `skills`, `config.env`, `build-firmware.sh`, excluding `log/`, `out/`,
  `le2.1/`): no remaining real code reference to `ota_run`, `ota-ctl`,
  `quectel-ota`, `ota-meta`, `ota-top`, `OTA_*`, `ota-initramfs`. Only
  historical `log/2026-12-29-quectel-ota-btrfs/...` paths in
  `boards/quectel-pi-h1/debs/README.md` remain (doc references to history).
  Rootfs tree grep returns no matches (rc=1).

## 3. Offline verification (before build)

- `sh -n`, `dash -n`, `bash -n` pass on `snapctl`, `initramfs-selector`, hook,
  local-top script, and `etc/default/snapctl`.
- Modes: `snapctl`/selector/hook/local-top 0755; config and unit 0644; wants
  link relative (`-> ../quectel-pi-h1-snap-boot.service`).
- Mock harness (`/tmp/snapimpl2-mock`, PATH shims for `mount`/`umount`/`sync`/
  `reboot`/`btrfs`, `SNAPCTL_*` env overrides):
  - `snapctl --help` prints `Usage: snapctl <command>`.
  - `snapctl current`: `/` on top-level, `/@system` when `/proc/mounts` has
    `subvol=/@system`.
  - `snapctl list` lists `@backup (backup)` / `@system (current)` and
    `current_vol: @system` from `snap-meta`.
  - `snapctl boot-confirm` on top-level: rc=0, `root is btrfs top-level; no-op`.
  - `snapctl init` with failing ESP mount: rc=1, `snap-meta/init_failed`
    written, no `current_vol`, no `@system`/`@backup` left.
  - `snapctl init` success (mock btrfs/ESP): rc=0 (no reboot with
    `SNAPCTL_NO_REBOOT=1`), `snap-meta/current_vol=@system`, UKI backup under
    `@system/var/lib/snapctl/current.efi` (+`.md5`).
  - `snapctl boot-confirm` on `@system`: rc=0, `boot confirmed for @system`.
  - selector: no `current_vol` -> rc=0, no `/conf/param.conf`; `@system` ->
    `snap-meta/boot_attempts=1`, `param.conf` has
    `ROOTFLAGS="-o subvol=@system"` and `ROOTFSTYPE=btrfs`.
  - local-top script `prereqs` prints empty line, rc=0.

## 4. Build (`buildall`, one run)

Command (repo root, background, log `/tmp/snapimpl2.log`):

```bash
. quectel_build/compile/build.sh; buildall
```

Result: exit 0, `[INFO] buildall: done, artifacts in .../out/quectel-pi-h1/`.
Key log lines:

```text
Setting up quectel-pi-h1-vendor (24+7.2.0-qcom-next-20260826-26quecpih1) ...
update-initramfs: Generating /boot/initrd.img-7.2.0-qcom-next-20260826
[+] done: .../out/quectel-pi-h1/rootfs.tar (6.3G), kernel 7.2.0-qcom-next-20260826-26quecpih1
[+] 7/7 UKI and flash images
[*] building system.img (12GiB, btrfs)
[+] rootfs part done
[+] building efi.img (512MiB FAT32 with the DTB-carrying UKI)
[+] all done
```

## 5. Artifact acceptance evidence

### rootfs.tar (`out/quectel-pi-h1/rootfs.tar`)

```text
-rwxr-xr-x 0/0   718 ./etc/initramfs-tools/hooks/snapctl
-rwxr-xr-x 0/0   409 ./etc/initramfs-tools/scripts/local-top/snapctl
lrwxrwxrwx 0/0     0 ./etc/systemd/system/multi-user.target.wants/quectel-pi-h1-snap-boot.service -> ../quectel-pi-h1-snap-boot.service
-rw-r--r-- 0/0   568 ./etc/default/snapctl
-rwxr-xr-x 0/0 16107 ./usr/sbin/snapctl
-rwxr-xr-x 0/0  5380 ./usr/lib/snapctl/initramfs-selector
```

- `tar tf rootfs.tar | grep -E 'ota_run|ota-ctl|quectel-ota|ota-initramfs|ota-meta'`:
  none.
- No old `quectel-ota-init.service` / `quectel-ota-boot.service` or wants links.
- `/var/lib/dpkg/status`:
  - `linux-image-7.2.0-qcom-next-20260826` version
    `7.2.0-qcom-next-20260826-26quecpih1` (kernel 26);
  - `quectel-pi-h1-vendor` version
    `24+7.2.0-qcom-next-20260826-26quecpih1` (vendor 24).
- `/usr/lib/modules/7.2.0-qcom-next-20260826/modules.builtin` contains
  `kernel/fs/btrfs/btrfs.ko`; no `btrfs.ko` file anywhere in `rootfs.tar`.

### initrd (`boot/initrd.img-7.2.0-qcom-next-20260826`, zstd)

```text
entries: etc/default/snapctl
         scripts/local-top/snapctl
         usr/lib/snapctl/initramfs-selector
         scripts/local-premount/btrfs, usr/bin/btrfs
old-name grep (quectel-ota|ota_run|ota-ctl|ota-initramfs): none
conf/modules: contains "btrfs"
no btrfs.ko in cpio list
etc/default/snapctl inside initrd: META_DIR=snap-meta, TOP_MOUNT=/mnt/snap-top,
  STATE_DIR=/var/lib/snapctl
```

Note: `modules.builtin` is the rootfs copy
(`/usr/lib/modules/7.2.0-qcom-next-20260826/modules.builtin`) as in the
previous build; the initrd itself has no `modules.builtin` entry (same as the
pre-rename image).

### flash assets and local repo

```text
out/quectel-pi-h1/flash/efi.img: 536870912 bytes; BPB bytes_per_sector=4096
  (offset 0x0b = 0x0010 little-endian; sectors-per-cluster byte 0x20 = 2)
out/quectel-pi-h1/flash/system-small.img: 12884901888 bytes (12 GiB);
  blkid: TYPE=btrfs, LABEL=system
out/.../flash/rawprogram0.xml identical to boards/quectel-pi-h1/flash/rawprogram0.xml
  (efi and system, SECTOR_SIZE_IN_BYTES=4096)
out/quectel-pi-h1/local-repo/:
  linux-image-7.2.0-qcom-next-20260826_7.2.0-qcom-next-20260826-26quecpih1_arm64.deb
  quectel-pi-h1-vendor_24+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb
```

## 6. Not verified / handoff notes

- **Not flashed and not booted on the board.** First boot with no
  `current_vol` (stock top-level, selector silent, `snapctl boot-confirm`
  no-op), on-demand `snapctl init`, and rollback were exercised only by the
  offline mock; on-hardware btrfs/UFS behavior and systemd unit ordering are
  unverified.
- No commit was made. Current working tree keeps the rename as staged/unstaged
  changes; the new wants symlink
  `multi-user.target.wants/quectel-pi-h1-snap-boot.service` is untracked until
  `git add` by the committer.
- Unrelated pre-existing dirty files (`quectel-wifi-country`, LED files, DTS,
  `atcid/*`, other logs) were left untouched.
