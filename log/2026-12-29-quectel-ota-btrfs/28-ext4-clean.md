# 28 — ext4 rootfs excludes btrfs-only files (task #30)

- Date: 2027-01-01 (UTC)
- Role: teammate `ext4clean` (task #30). No full rootfs build, no flash, no commit/push.

## Changes

1. `git mv` 8 btrfs-only paths from `boards/quectel-pi-h1/rootfs/` to
   `boards/quectel-pi-h1/rootfs-btrfs/` (same relative layout, symlink target
   unchanged; `usr/sbin/quectel-pi-h1-grow-rootfs` stays in `rootfs/`):
   - `usr/sbin/snapctl`
   - `etc/default/snapctl`
   - `usr/lib/snapctl/initramfs-selector`
   - `etc/initramfs-tools/hooks/snapctl`
   - `etc/initramfs-tools/scripts/local-top/snapctl`
   - `etc/systemd/system/quectel-pi-h1-snap-boot.service`
   - `etc/systemd/system/multi-user.target.wants/quectel-pi-h1-snap-boot.service`
     (symlink -> `../quectel-pi-h1-snap-boot.service`)
   - Empty dirs removed from `rootfs/`; `rootfs/` has no `snapctl`/`snap-boot` refs.
2. `boards/quectel-pi-h1/board.env`: added
   `BTRFS_ROOTFS_DIR="boards/quectel-pi-h1/rootfs-btrfs"` with a 1-line comment.
   `VENDOR_VER` was already `25` at HEAD (`a31658b`, LED commit), so no edit was
   made; the change to `rootfs-btrfs/` needs a new `VENDOR_VER` only if a fixed
   version string is required for OTA (vendor_hash already changed).
3. `tools/build-vendor-debs.sh`: header documents `BTRFS_ROOTFS_DIR`; after the
   unconditional `rootfs/` copy, packs `BTRFS_ROOTFS_DIR` only when
   `ROOTFS_FS=btrfs` and the variable is non-empty (dies if the dir is missing);
   ext4 skips it entirely. Shared `chmod -R go-w` and `cp -a` apply.
4. `build-firmware.sh` `vendor_hash()`: includes `rootfs_fs=$ROOTFS_FS`, the
   `BTRFS_ROOTFS_DIR` value and its contents (when non-empty).
5. Docs updated: `skills/vendor-packaging/SKILL.md`,
   `skills/btrfs-snapctl/SKILL.md`.

## Offline verification (measured)

```text
$ bash -n tools/build-vendor-debs.sh build-firmware.sh
bash -n OK

$ ROOTFS_FS=ext4 OUT=/tmp/ext4clean-ext4 tools/build-vendor-debs.sh quectel-pi-h1
$ ROOTFS_FS=btrfs OUT=/tmp/ext4clean-btrfs tools/build-vendor-debs.sh quectel-pi-h1
ext4 rc=0, btrfs rc=0
  /tmp/ext4clean-ext4/local-repo/quectel-pi-h1-vendor_25+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb
  /tmp/ext4clean-btrfs/local-repo/quectel-pi-h1-vendor_25+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb

$ dpkg-deb -c ext4-vendor.deb | grep -E 'snapctl|snap-boot|btrfs'
NONE
$ dpkg-deb -c ext4-vendor.deb | grep grow-rootfs
-rw-r--r-- root/root 332  ./etc/systemd/system/quectel-pi-h1-grow-rootfs.service
-rwxr-xr-x root/root 402  ./usr/sbin/quectel-pi-h1-grow-rootfs
lrwxrwxrwx root/root 0 -> ../quectel-pi-h1-grow-rootfs.service
$ dpkg-deb -c btrfs-vendor.deb | grep -E 'snapctl|snap-boot'
-rw-r--r-- root/root 568   ./etc/default/snapctl
-rwxr-xr-x root/root 718   ./etc/initramfs-tools/hooks/snapctl
-rwxr-xr-x root/root 409   ./etc/initramfs-tools/scripts/local-top/snapctl
-rw-r--r-- root/root 243   ./etc/systemd/system/quectel-pi-h1-snap-boot.service
drwxr-xr-x root/root 0     ./usr/lib/snapctl/
-rwxr-xr-x root/root 5380  ./usr/lib/snapctl/initramfs-selector
-rwxr-xr-x root/root 16107 ./usr/sbin/snapctl
lrwxrwxrwx root/root 0 -> ../quectel-pi-h1-snap-boot.service
$ dpkg-deb -c <deb> | grep -v root/root   (both debs)
NONE
$ file counts: ext4=49, btrfs=56
```

- `out/quectel-pi-h1/` untouched: before/after `find ... -printf '%p %s %T@' | sha256sum` matched; `git status --short` unchanged apart from this task's files.
- vendor_hash differs by FS: ext4 `4ec05ad2...`, btrfs `438b7941...` (`STAMPS_ONLY=1 OUT=/tmp/ext4clean-stamps-*`).
- Recipe static check `debian/recipes/rootfs.yaml`: `btrfs-progs` (line 421–424)
  and the initramfs `btrfs` module write (line 883–893) are both wrapped in
  `{{- if eq $rootfsfs "btrfs" }}`; ext4 path installs none of them.

## Not verified

- Full debos ext4 rootfs build (`./build-firmware.sh` / `FORCE_ROOTFS=1` with
  `ROOTFS_FS=ext4`) not run; no on-board flash/verification. The generated ext4
  rootfs image itself was not inspected for `snapctl`/`btrfs-progs`.
- Real `VENDOR_VER` bump for an OTA upgrade was not made (already 25 at HEAD).

## Rollback

```bash
# undo moves
for p in usr/sbin/snapctl etc/default/snapctl usr/lib/snapctl/initramfs-selector \
         etc/initramfs-tools/hooks/snapctl \
         etc/initramfs-tools/scripts/local-top/snapctl \
         etc/systemd/system/quectel-pi-h1-snap-boot.service \
         etc/systemd/system/multi-user.target.wants/quectel-pi-h1-snap-boot.service; do
  mkdir -p "boards/quectel-pi-h1/rootfs/$(dirname "$p")"
  git mv "boards/quectel-pi-h1/rootfs-btrfs/$p" "boards/quectel-pi-h1/rootfs/$p"
done
rm -rf boards/quectel-pi-h1/rootfs-btrfs
git checkout -- boards/quectel-pi-h1/board.env build-firmware.sh \
  tools/build-vendor-debs.sh skills/vendor-packaging/SKILL.md \
  skills/btrfs-snapctl/SKILL.md
```
