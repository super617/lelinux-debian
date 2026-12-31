# 14. btrfs built into the kernel (CONFIG_BTRFS_FS=y)

Task: make btrfs a built-in kernel driver instead of a module, verify through a
real kernel build, and keep the initramfs path safe for both built-in and module
builds. No rootfs rebuild, no flash, no commit.

## Changed files

1. `boards/quectel-pi-h1/kernel/board.config`
   - added `CONFIG_BTRFS_FS=y` (with a one-line English comment).
   - `CONFIG_BTRFS_FS_POSIX_ACL` was already `=y` in
     `debian/qcom-deb-images/kernel-configs/{docker,incus}.config` and remains
     `=y` after the merge, so it is not repeated here.
2. `boards/quectel-pi-h1/board.env`
   - `BOARD_KERNEL_REV=25quecpih1` -> `BOARD_KERNEL_REV=26quecpih1`.
   - unrelated uncommitted changes kept untouched (`VENDOR_VER=22`,
     `SYSTEM_GIB=12`).
3. `boards/quectel-pi-h1/rootfs/etc/initramfs-tools/hooks/quectel-ota`
   - `manual_add_modules btrfs` is now guarded by a check for an actual
     `btrfs.ko*` file under `/lib/modules/${version}`.
   - `btrfs-progs` installation in `debian/recipes/rootfs.yaml` untouched.
   - the recipe line writing `btrfs` into `/etc/initramfs-tools/modules` kept
     (see initramfs analysis below).

## Initramfs safety analysis (from rootfs.tar sources)

Extracted from `out/quectel-pi-h1/rootfs.tar`:
`/usr/share/initramfs-tools/hook-functions`, `/usr/sbin/mkinitramfs`,
`/usr/share/initramfs-tools/scripts/functions`, `/usr/lib/dracut/dracut-install`.

Source facts:

- `/usr/share/initramfs-tools/hook-functions`:
  - `manual_add_modules()` only appends the name to `$__MODULES_TO_ADD`.
  - `apply_add_modules()` calls `_call_dracut_install`, which runs
    `/usr/lib/dracut/dracut-install ... -o -m "$@"` (`-o` = `--optional`).
  - `add_modules_from_file()` (used by `mkinitramfs` for
    `/etc/initramfs-tools/modules` via `force_load`) calls
    `manual_add_modules` and also writes the name to `${DESTDIR}/conf/modules`.
- `mkinitramfs` copies `modules.builtin`, `modules.builtin.bin`,
  `modules.builtin.modinfo`, `modules.order` before calling
  `add_modules_from_file` (mkinitramfs lines ~349-361), then runs hooks, then
  `apply_add_modules` again (line 449).
- Boot-time `load_modules()` uses `/sbin/modprobe` on each `/conf/modules` line.

Behavior measured by running the arm64 `dracut-install` and `kmod modprobe`
from rootfs.tar under `qemu-aarch64-static` against a synthetic modules tree:

| Test | Result |
|---|---|
| `dracut-install -o -m btrfs` with btrfs only in `modules.builtin` (no `.bin`) | exit 0, message `Failed to find module 'btrfs'` only with `-v` |
| same, after `depmod` generated `modules.builtin.bin` (real postinst state) | exit 0, no output even with `-v` |
| `dracut-install -o -m btrfs` with no btrfs at all | exit 0, no output (`-o` optional) |
| `dracut-install -m btrfs` with no btrfs (no `-o`) | exit 254, `Failed to find module 'btrfs'` |
| `modprobe -n btrfs` with btrfs in `modules.builtin(.bin)` | exit 0, no output |

Conclusion: a built-in btrfs name does not cause an error in
`manual_add_modules` / `add_modules_from_file` because initramfs-tools passes
`-o` to `dracut-install`, and `modprobe` of a built-in module exits 0. The
recipe modules line is therefore safe and kept (it also still covers a future
module build). The hook is additionally guarded to avoid requesting a module
file that does not exist in the built-in image (also avoids the stale
`modules.builtin.bin` verbose message path). Guard requires exported `version`
(set by `mkinitramfs`, line 319) and any `btrfs.ko*` (covers `.ko.zst/.ko.xz`).

Note: the experiment was not run through a full `mkinitramfs` in the future
rootfs; it ran Debian's actual `dracut-install` / `modprobe` binaries with
extracted initramfs-tools sources.

## CONFIG_ONLY verification

Command:

```sh
CONFIG_ONLY=1 tools/build-kernel-deb.sh quectel-pi-h1
```

Key output:

```
Value of CONFIG_BTRFS_FS is redefined by fragment .../boards/quectel-pi-h1/kernel/board.config:
Previous value: CONFIG_BTRFS_FS=m
New value: CONFIG_BTRFS_FS=y
  kernelrelease: 7.2.0-qcom-next-20260826
[+] CONFIG_ONLY=1: config ready, kernelrelease 7.2.0-qcom-next-20260826
```

Checks:

```
$ grep -n BTRFS out/quectel-pi-h1/kernel/obj/.config
8963:CONFIG_BTRFS_FS=y
8964:CONFIG_BTRFS_FS_POSIX_ACL=y
8965:# CONFIG_BTRFS_FS_RUN_SANITY_TESTS is not set
8966:# CONFIG_BTRFS_DEBUG is not set
8967:# CONFIG_BTRFS_ASSERT is not set
8968:# CONFIG_BTRFS_EXPERIMENTAL is not set
```

`out/quectel-pi-h1/kernel/dropped-fragments.txt` still lists the pre-existing
`qcom.config`, `docker.config`, `incus.config` etc. entries, including:

```
docker.config: CONFIG_BTRFS_FS=m
incus.config: CONFIG_BTRFS_FS=m
```

These are the earlier `=m` lines overridden by board.config's later `=y`
(expected override, not a board.config loss). No `board.config` entry is listed.

## Full kernel build

Command:

```sh
tools/build-kernel-deb.sh quectel-pi-h1
```

The existing `out/quectel-pi-h1/kernel/{src,obj}` tree was reused (incremental,
~2 minutes). Log excerpt:

```
Value of CONFIG_BTRFS_FS is redefined by fragment .../board.config:
Previous value: CONFIG_BTRFS_FS=m
New value: CONFIG_BTRFS_FS=y
...
  CC      fs/btrfs/super.o
  CC      fs/btrfs/ctree.o
  ...
dpkg-deb: building package 'linux-headers-7.2.0-qcom-next-20260826' in '...-26quecpih1_arm64.deb'.
dpkg-deb: building package 'linux-image-7.2.0-qcom-next-20260826' in '...-26quecpih1_arm64.deb'.
...
[+] 6/6 publishing to out/quectel-pi-h1/local-repo
[+] done: out/quectel-pi-h1/local-repo/linux-image-7.2.0-qcom-next-20260826_7.2.0-qcom-next-20260826-26quecpih1_arm64.deb

sanity check:
  board DTB qcom/qcs6490-quectel-pi-h1.dtb                1 hit(s)
  msm.ko vermagic                              7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64
  msm.ko dsi_bind symbols                      2
```

Artifacts:

```
out/quectel-pi-h1/kernel/linux-image-7.2.0-qcom-next-20260826_7.2.0-qcom-next-20260826-26quecpih1_arm64.deb   (32M, Dec 31 20:19)
out/quectel-pi-h1/kernel/linux-headers-7.2.0-qcom-next-20260826_7.2.0-qcom-next-20260826-26quecpih1_arm64.deb (9.7M, Dec 31 20:19)
out/quectel-pi-h1/kernel/linux-image-7.2.0-qcom-next-20260826-dbg_...-26quecpih1_arm64.deb (344M)
out/quectel-pi-h1/local-repo/linux-image-...-26quecpih1_arm64.deb
out/quectel-pi-h1/local-repo/linux-headers-...-26quecpih1_arm64.deb
```

Local repo now only holds the 26 revision (older revisions dropped by
`repo_put`).

## Built-in evidence

- `dpkg-deb -c` new (26) image deb:

```
$ dpkg-deb -c .../linux-image-...-26quecpih1_arm64.deb | grep -i btrfs
(no output)
$ dpkg-deb -c .../linux-image-...-26quecpih1_arm64.deb | grep -i "fs/btrfs"
(no output)
```

- old (25) image deb for comparison:

```
$ dpkg-deb -c .../linux-image-...-25quecpih1_arm64.deb | grep -i btrfs
-rw-r--r-- root/root 3204512 ... ./lib/modules/7.2.0-qcom-next-20260826/kernel/fs/btrfs/btrfs.ko
```

- `modules.builtin` inside the new image deb:

```
$ grep -n btrfs .../lib/modules/7.2.0-qcom-next-20260826/modules.builtin
29:kernel/fs/btrfs/btrfs.ko
```

- `out/quectel-pi-h1/kernel/obj/.config`: `CONFIG_BTRFS_FS=y`.
- `out/quectel-pi-h1/kernel/obj/modules.builtin` line 29:
  `kernel/fs/btrfs/btrfs.ko`.
- `out/quectel-pi-h1/kernel/obj/System.map`: 3128 btrfs symbol lines, e.g.

```
ffff80008074bb48 t btrfs_init_fs_context
ffff8000807c8e28 T btrfs_read_sys_array
```

- `out/quectel-pi-h1/kernel/obj/arch/arm64/boot/Image` (dated Dec 31 20:19)
  contains btrfs strings/symbols (`strings Image | grep btrfs` -> `btrfs_unfreeze`,
  `btrfs_fill_super`), `vmlinux` is 474M built Dec 31 20:19.
- New image deb contains `./boot/vmlinuz-7.2.0-qcom-next-20260826` (16978432
  bytes) and `modules.builtin`.

Note: `out/quectel-pi-h1/kernel/obj/fs/btrfs/btrfs.ko` is a stale leftover file
from the previous module build (mtime Dec 30 23:26); Kbuild rebuilt into
`built-in.a` (Dec 31 20:18) and did not install that `.ko` into the deb. The
deb has no `kernel/fs/btrfs/` directory and `modules.builtin` lists it as
built-in.

Headers deb metadata:

```
Package: linux-headers-7.2.0-qcom-next-20260826
Version: 7.2.0-qcom-next-20260826-26quecpih1
```

## Rollback

- `boards/quectel-pi-h1/kernel/board.config`: remove the two added lines
  (`# Built-in btrfs...` and `CONFIG_BTRFS_FS=y`).
- `boards/quectel-pi-h1/board.env`: change `BOARD_KERNEL_REV=26quecpih1` back
  to `25quecpih1` (keep `VENDOR_VER=22`, `SYSTEM_GIB=12`).
- `boards/quectel-pi-h1/rootfs/etc/initramfs-tools/hooks/quectel-ota`: restore
  unconditional `manual_add_modules btrfs`.
- Backups from this run: `/tmp/board.config.bak`, `/tmp/board.env.bak`,
  `/tmp/quectel-ota.hook.bak`.
- Kernel can be reverted by rebuilding with the old config; the 25-revision debs
  remain in `out/quectel-pi-h1/kernel/` (but `local-repo/` now holds 26).

## Unverified / not done

- Rootfs (debos) was not rebuilt, so `out/quectel-pi-h1/rootfs.tar` still has
  the 25-revision kernel modules directory (with `btrfs.ko`) and no btrfs line
  in `/etc/initramfs-tools/modules`.
- The guarded hook was not executed inside a real `update-initramfs`/`mkinitramfs`
  run; only source review and the `dracut-install`/`modprobe` experiments above.
- No flashing, no boot test: mount/root-on-btrfs from a built-in btrfs driver is
  not yet verified on the board.
- No commit made.
