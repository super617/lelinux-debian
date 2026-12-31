# 17 — camx-camera 26quecpih1 rebuild + full official build (PASS)

- Date: 2026-12-31
- Role: teammate `camxbuild` (task #19): rebuild camx-camera prebuilt deb for
  `26quecpih1`, run the official `buildall` once, verify all artifacts.
  No kernel/Stage 2 source edits, no commit, no flash.
- Verdict: **PASS** — camx deb rebuilt and verified; `buildall` completed all
  7 stages with rc=0; every listed artifact check passed.
- Context: `log/2026-12-29-quectel-ota-btrfs/16-full-build.md` (first buildall
  failed at stage 3/7 because the prebuilt camx deb pinned `25quecpih1`).

## 1. camx-camera deb rebuild (26quecpih1)

Command (H1-QCS6490-CAMX unchanged; inputs: 1.7 rootfs `R` + SDK `out` trees):

```sh
cd /home/igni/Downloads/H1-QCS6490-CAMX
nohup env \
  SDK=/home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK \
  R=/home/igni/Downloads/debian/1.7-QuecPi-QCLinux-BL01/build-qcom-wayland/tmp-glibc/work/qcm6490_idp-qcom-linux/quecpi-image/1.0/rootfs \
  ./build-debs.sh > /tmp/camxbuild-camx.log 2>&1 &
```

Log (`/tmp/camxbuild-camx.log`) key lines:

```
[H1-CAMX] board: quectel-pi-h1, kernel: 7.2.0-qcom-next-20260826, Debian kernel version: 7.2.0-qcom-next-20260826-26quecpih1
[H1-CAMX] base rootfs: ignoring 862 camx-camera-owned paths in .../out/quectel-pi-h1/flash/rootfs
[H1-CAMX] building QLI 2.1 camx-dkms 1.0.13 (camera_qcm6490) for 7.2.0-qcom-next-20260826
[H1-CAMX] driver module: /tmp/camx-standalone-build/camx-1.0.13/camera_qcm6490.ko (vermagic 7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64)
[H1-CAMX] closure: 145 real libs, 133 symlinks, 0 unresolved
[H1-CAMX] verifying payload: Debian / Ubuntu 26.04
[H1-CAMX] done: 2 debs in /home/igni/Downloads/H1-QCS6490-CAMX/debs
```

Result: rc=0, ~3 min, one successful build (no retries).

Verification of the Debian artifact (before copying into the SDK):

```
$ stat -c '%s %n' camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb
92738820 camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb
$ sha256sum camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb
d517b4df8054abdc224f6c749671a4ada87d76d75c4854812408e958d79d202a  camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb
$ dpkg-deb -f ... Package Version Architecture Depends
Package: camx-camera
Version: 1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1
Architecture: arm64
Depends: linux-image-7.2.0-qcom-next-20260826 (= 7.2.0-qcom-next-20260826-26quecpih1), libc6, libgcc-s1, libstdc++6, libglib2.0-0t64, libxml2, libcamera0.4
$ modinfo -F vermagic  .../camera_qcm6490.ko
7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64
$ modinfo -F srcversion .../camera_qcm6490.ko
CB82F67930E138A19CCEC40
$ modinfo -F version .../camera_qcm6490.ko
1.0.13
$ sha256sum .../camera_qcm6490.ko
d129d299d5556f1ef94ec166a80c01941901c907b733ef0cb43e675bbedf9c91
bad_owner=[none]   # dpkg-deb -c non-root owner scan empty
```

SDK prebuilt directory changes (`boards/quectel-pi-h1/debs/`):

- copied `camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb`
  (92738820 bytes, sha256
  `d517b4df8054abdc224f6c749671a4ada87d76d75c4854812408e958d79d202a`);
- deleted only the old `camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-25quecpih1_arm64.deb`;
- `boards/quectel-pi-h1/debs/README.md`: added top “Current 26quecpih1
  revision” section (rebuild only, unchanged CamX 1.0.13, artifact path/size/
  sha256/Depends), renamed the 25 section to “Previous 25quecpih1 revision
  (superseded)”, kept historical 24/23 sections;
- `boards/quectel-pi-h1/sources/atcid/build.sh`: fallback default and comment
  `1.0.0+25quecpih1` -> `1.0.0+26quecpih1` (KDEBVER/PKG_VERSION override logic
  unchanged).

## 2. Full official build

Command (repo root, background, full log `/tmp/camxbuild.log`):

```sh
setsid bash -c '. quectel_build/compile/build.sh; buildall' > /tmp/camxbuild.log 2>&1 &
```

- Start: `2026-12-31 20:40:40 +0800` (12:40:40Z)
- End: `2026-12-31 21:23:41 +0800` (log mtime 13:23:41Z)
- Elapsed: **43 min 01 s**, rc=0
- Errors scan: `grep -cE '^\[ERROR\]|BUILD_RC=1'` = 0
- Stage 3/7 excerpt:

```
[+] 3/7 vendor deb (quectel-pi-h1-vendor 22)
     Depends: linux-image-7.2.0-qcom-next-20260826 (= 7.2.0-qcom-next-20260826-26quecpih1)
[+] publishing prebuilt debs from boards/quectel-pi-h1/debs
[+] prebuilt artifact: .../out/quectel-pi-h1/local-repo/camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb
[+] 7/7 UKI and flash images
[+] rootfs part done
[+] building efi.img (512MiB FAT32 with the DTB-carrying UKI)
[+] all done
[INFO] buildall: done, artifacts in .../out/quectel-pi-h1/
```

Stage 6 debos did a full run (`rootfsfs:btrfs`, `variant:gnome`,
`aptlocalrepo:out/quectel-pi-h1/local-repo`), installing from local repo:

```
apt | Get:1 file:/media/apt-local-repo linux-image-7.2.0-qcom-next-20260826 7.2.0-qcom-next-20260826-26quecpih1 [32.9 MB]
apt | Get:11 file:/media/apt-local-repo quectel-pi-h1-vendor 22+7.2.0-qcom-next-20260826-26quecpih1 [556 kB]
```

## 3. Artifact verification

All commands run from repo root; `KVER=7.2.0-qcom-next-20260826`.

### 3.1 rootfs.tar — PASS

`out/quectel-pi-h1/rootfs.tar`: 6707558400 bytes, mtime 2026-12-31 21:22:31.

Stage 2 files (all present; script/hook 0755, config 0644, wants links relative):

```
./etc/initramfs-tools/hooks/quectel-ota            -rwxr-xr-x root/root  727
./etc/initramfs-tools/scripts/local-top/quectel-ota -rwxr-xr-x root/root 396
./etc/systemd/system/quectel-ota-boot.service      -rw-r--r-- root/root  272
./etc/systemd/system/quectel-ota-init.service      -rw-r--r-- root/root  278
./etc/systemd/system/multi-user.target.wants/quectel-ota-boot.service -> ../quectel-ota-boot.service
./etc/systemd/system/multi-user.target.wants/quectel-ota-init.service -> ../quectel-ota-init.service
./etc/default/quectel-ota                          -rw-r--r-- root/root  582
./usr/sbin/ota_run                                 -rwxr-xr-x root/root 14849
./usr/lib/quectel-ota/ota-initramfs                -rwxr-xr-x root/root  5369
```

btrfs-progs present: `./usr/bin/btrfs`, `./usr/sbin/mkfs.btrfs`; dpkg status
shows `btrfs-progs 6.14-1`.

dpkg status versions (`tar xf ... -O ./var/lib/dpkg/status`):

```
camx-camera                         1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1
linux-image-7.2.0-qcom-next-20260826 7.2.0-qcom-next-20260826-26quecpih1
quectel-pi-h1-vendor               22+7.2.0-qcom-next-20260826-26quecpih1
quectel-pi-h1-atci                 1.0.0+26quecpih1
```

Modules:

```
tar tf rootfs.tar | grep -i 'btrfs.*\.ko'            -> (no entries)
./usr/lib/modules/$KVER/modules.builtin: kernel/fs/btrfs/btrfs.ko
./etc/initramfs-tools/modules: contains line `btrfs`
```

Note: `./etc/fstab` inside `rootfs.tar` is the debos placeholder
(`# UNCONFIGURED FSTAB FOR BASE SYSTEM`); the final root-line rewrite is
applied by the flash-image stage into `out/quectel-pi-h1/flash/rootfs/etc/fstab`
(verified below).

### 3.2 initrd — PASS

Extracted `./boot/initrd.img-$KVER` (16271036 bytes) from rootfs.tar to
`/tmp/camxbuild-initrd/boot/` and unpacked with `unmkinitramfs`:

- `scripts/local-top/quectel-ota` (0755, 396 bytes) present
- `usr/lib/quectel-ota/ota-initramfs` (0755, 5369 bytes) present
- `etc/default/quectel-ota` (0644, 582 bytes) present
- `lib/modules/$KVER/modules.builtin` contains `kernel/fs/btrfs/btrfs.ko`
- `conf/modules` contains `btrfs`
- no `btrfs*.ko` module file in the initrd (only userspace `/usr/bin/btrfs`,
  udev rules and `scripts/local-premount/btrfs`)

(`etc/initramfs-tools/hooks/quectel-ota` is a build-time hook, not shipped in
the initrd, as expected; `ota_run` is not in the initrd either.)

### 3.3 Flash assets — PASS

```
$ stat -c '%s' out/quectel-pi-h1/flash/system-small.img
12884901888
$ blkid -p -o value -s TYPE  out/quectel-pi-h1/flash/system-small.img
btrfs
$ blkid -p -o value -s LABEL out/quectel-pi-h1/flash/system-small.img
system
$ grep -v '^#' out/quectel-pi-h1/flash/rootfs/etc/fstab
/dev/disk/by-partlabel/system  /  btrfs  rw,noatime  0  0
PARTLABEL=efi /boot/efi vfat umask=0077,... 0 0
PARTLABEL=persist /var/persist ext4 defaults,nofail 0 2
$ diff -u boards/quectel-pi-h1/flash/rawprogram0.xml out/quectel-pi-h1/flash/rawprogram0.xml
IDENTICAL
```

EFI/UKI freshly built:

```
2026-12-31 21:22:36  33549312  out/quectel-pi-h1/linux-quectel-pi-h1.efi
  sha256 bc2a93f5041c2f5de6aac661dd98cbf7b574c0080ca8968d54e5ed48f932d033
2026-12-31 21:23:41  536870912 out/quectel-pi-h1/flash/efi.img
  sha256 83ef8cbd3c8d6d6c66ce2c1f31373384635831689fa68cb86d41598157aae4fe
2026-12-31 21:23:40 12884901888 out/quectel-pi-h1/flash/system-small.img
```

Build log shows btrfs integrity check passed (`[*] checking btrfs image
integrity`, all 7 checks, `rootfs part done`). The btrfs `Devices` line printed
`SIZE 9.64GiB` (filesystem size before the final image resize); the image file
itself is 12884901888 bytes with blkid TYPE=btrfs LABEL=system.

`out/quectel-pi-h1/flash/rootfs` checks: `/usr/bin/btrfs` present,
`/usr/sbin/ota_run` present, `etc/initramfs-tools/modules` contains `btrfs`.

### 3.4 local-repo packages — PASS

`out/quectel-pi-h1/local-repo/` contains:
- `camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb`
  (92738820 bytes)
- `linux-image-...-26quecpih1_arm64.deb` (32916720),
  `linux-headers-...-26quecpih1_arm64.deb` (10082208)
- four kmods at 26 (`wlan`, `yt6801`, `goodix-ts`, `hdmi-codec-alias`)
- `quectel-pi-h1-vendor_22+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb`
  (556102 bytes)
- `quectel-pi-h1-atci_1.0.0+26quecpih1_arm64.deb` (33296 bytes)

Vendor deb 22 verification:

```
Package: quectel-pi-h1-vendor
Version: 22+7.2.0-qcom-next-20260826-26quecpih1
Depends: linux-image-7.2.0-qcom-next-20260826 (= 7.2.0-qcom-next-20260826-26quecpih1)
-rw-r--r-- root/root   582 ./etc/default/quectel-ota
-rwxr-xr-x root/root   727 ./etc/initramfs-tools/hooks/quectel-ota
-rwxr-xr-x root/root   396 ./etc/initramfs-tools/scripts/local-top/quectel-ota
-rw-r--r-- root/root   272 ./etc/systemd/system/quectel-ota-boot.service
-rw-r--r-- root/root   278 ./etc/systemd/system/quectel-ota-init.service
-rwxr-xr-x root/root  5369 ./usr/lib/quectel-ota/ota-initramfs
-rwxr-xr-x root/root 14849 ./usr/sbin/ota_run
lrwxrwxrwx root/root     0 ./etc/systemd/system/multi-user.target.wants/quectel-ota-boot.service -> ../quectel-ota-boot.service
lrwxrwxrwx root/root     0 ./etc/systemd/system/multi-user.target.wants/quectel-ota-init.service -> ../quectel-ota-init.service
bad_owner=[none]
```

Kernel deb 26 verification:

```
Package: linux-image-7.2.0-qcom-next-20260826
Version: 7.2.0-qcom-next-20260826-26quecpih1
btrfs .ko files in kernel deb: 0
lib/modules/$KVER/modules.builtin contains: kernel/fs/btrfs/btrfs.ko
```

`local-repo/Packages` (6948 bytes, indexed 20:41) contains:

```
camx-camera                         1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1
linux-image-7.2.0-qcom-next-20260826 7.2.0-qcom-next-20260826-26quecpih1
quectel-pi-h1-atci                 1.0.0+26quecpih1
quectel-pi-h1-kmod-goodix-ts        7.2.0-qcom-next-20260826-26quecpih1
quectel-pi-h1-kmod-hdmi-codec-alias 7.2.0-qcom-next-20260826-26quecpih1
quectel-pi-h1-kmod-wlan             7.2.0-qcom-next-20260826-26quecpih1
quectel-pi-h1-kmod-yt6801           7.2.0-qcom-next-20260826-26quecpih1
quectel-pi-h1-vendor                22+7.2.0-qcom-next-20260826-26quecpih1
```

## 4. Summary table

| Check | Result |
|---|---|
| camx deb rebuilt for 26quecpih1, exact kernel Depends, vermagic/srcversion | PASS |
| old 25 deb deleted, README updated, atcid fallback 26 | PASS |
| official `buildall` rc=0 (1 run, 43 min 01 s) | PASS |
| rootfs.tar Stage 2 files + symlinks + modes | PASS |
| rootfs.tar btrfs-progs, dpkg versions (kernel/camx 26, vendor 22, atci 26) | PASS |
| rootfs no btrfs.ko, modules.builtin has btrfs, initramfs-tools/modules has btrfs | PASS |
| initrd has ota selector/script/config, modules.builtin btrfs, btrfs in conf/modules, no btrfs.ko | PASS |
| system-small.img 12 GiB, blkid btrfs LABEL=system | PASS |
| flash/rootfs/etc/fstab btrfs rw,noatime 0 0 | PASS |
| rawprogram0.xml identical to board file | PASS |
| efi.img / UKI regenerated | PASS |
| vendor 22 deb payload root/root, 0755 scripts, relative symlinks | PASS |
| kernel deb 26 without btrfs.ko | PASS |
| local-repo Packages index has camx/vendor 22/kernel 26 | PASS |

## 5. Unverified

- Flashing the new images onto the board and booting are NOT verified here
  (not authorized in this task).
- On-board first-boot `ota_run init`, btrfs subvolume layout, rollback and
  Stage 2 runtime behavior are NOT verified.
- Camera function with the rebuilt `camera_qcm6490.ko` on board was not tested;
  only module metadata (vermagic/srcversion/version) was verified.

## 6. Git working tree

Source files changed by this task:

```
 M boards/quectel-pi-h1/debs/README.md
 D boards/quectel-pi-h1/debs/camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-25quecpih1_arm64.deb
?? boards/quectel-pi-h1/debs/camx-camera_1.7.0+1.0.13+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb
 M boards/quectel-pi-h1/sources/atcid/build.sh
?? log/2026-12-29-quectel-ota-btrfs/17-camx26-full-build.md
```

Other pre-existing modified/untracked files (board.env, dts, Stage 2 rootfs
files, recipe, build scripts, earlier logs) are untouched by this task.
Build products go to `out/quectel-pi-h1/` (generated, not committed).
No commit was made.
