# Ubuntu 26.04 arm64 rootfs implementation and build verification

Date: 2026-12-24. Workspace: `/home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK`.

## Files changed / added

- `ubuntu/build-rootfs.sh` (new, executable): host entry; pins and downloads
  `ubuntu-keyring_2023.11.28.1build1_all.deb` into Ubuntu OUT cache (sha256
  `c377ccf26964f4c206c05c0bc7adb708e031beb919bb9a0ff63af983d064cd66`), extracts
  keyring, checks kernel/headers/vendor debs in `UBUNTU_DEB_REPO`
  (default `out/<board>/local-repo`; clear failure if missing), runs inner builder
  in `debos-trixie:3` with SDK ro, OUT rw, local repo ro.
- `ubuntu/build-rootfs-inner.sh` (new, executable): privileged container step;
  `mmdebstrap --mode=root --architectures=arm64 --variant=minbase` for
  `resolute`, then Ubuntu sources for `resolute`, `resolute-updates`,
  `resolute-security` and all four components; installs base, GNOME/GIS,
  libcamera/PipeWire/GStreamer, and common tools plus exact SDK kernel/headers,
  vendor and kmod debs from a read-only bind mount; configures hostname/user
  debian + root/debian password, services, SSH, fstab, GIS tmpfiles/modprobe/
  sudoers/adduser config; cleans apt source/mount/cache; packs numeric-owner tar.
- `build-firmware-ubuntu.sh` (new, executable): forces
  `OUT=$SDK/out/<board>-ubuntu26.04`, takes lock, runs `ubuntu/build-rootfs.sh`,
  extracts `rootfs-x` UKI inputs from `rootfs.tar`, runs `tools/make-uki.sh` and
  `tools/make-flash-image.sh` with Ubuntu OUT and optional Debian firehose source.
- `quectel_build/compile/build.sh`: accepts `UBUNTU` alongside `DEBIAN` and
  legacy `LINUX`; `buildenv` label/out dir dynamic; `buildall` dispatches
  `UBUNTU` to `./build-firmware-ubuntu.sh`; `_q_kernel_release`,
  `buildpackage`, `flash` use `out/<board>-ubuntu26.04` and
  `quectel_build/<version>-ubuntu26.04` only for `UBUNTU`; DEBIAN paths unchanged.

Package set in `ubuntu/build-rootfs-inner.sh` includes the original minimal
console/SSH list plus GNOME/GIS (`gdm3`, `gnome-shell`, `gnome-initial-setup`,
`gnome-snapshot`, `loupe`, `papers`, `ptyxis`, `resources`, fonts, portals,
etc.), libcamera/PipeWire/GStreamer (`libcamera0.7`, `libcamera-tools`,
`libcamera-v4l2`, `libcamera-ipa`, `gstreamer1.0-libcamera`,
`libspa-0.2-libcamera`, `pipewire`, `wireplumber`, `v4l-utils`, `alsa-ucm-conf`,
etc.), and common CLI tools. `camx-camera` is intentionally excluded (Ubuntu
resolute lacks `libxml2` binary package and `libcamera0.4`).

## Build result

Command run: `./build-firmware-ubuntu.sh quectel-pi-h1`

Result: `RC=0`; full apt/build log saved at
`log/2026-12-24-ubuntu-rootfs-feasibility/ubuntu-build-expanded.log`.
`mmdebstrap resolute` succeeded under qemu binfmt; 1047 packages configured
during the expanded apt install; rootfs build finished with `rootfs.tar` 2.7 GiB,
then UKI and flash images succeeded.

Artifacts under `out/quectel-pi-h1-ubuntu26.04/` (observed `ls -lh`):
- `rootfs.tar` 2.7 GiB (numeric owner, xattrs/ACLs, no local apt repo debris)
- `linux-quectel-pi-h1.efi` 34 MiB
- `flash/efi.img` 512 MiB (contains `EFI/Linux/linux-qcm6490-idp.efi`)
- `flash/system-small.img` 8.0 GiB
- `flash/rawprogram0.xml`, `flash/patch0.xml`, `flash/prog_firehose_Qcm6490_ddr.elf`

UKI check (`python3` PE header parse):
`PE machine = 0xaa64`; sections
`.text,.rodata,.data,.sbat,.sdmagic,.reloc,.osrel,.cmdline,.dtb,.uname,.linux,.initrd`;
`.dtb` present.

## Rootfs verification (commands run against built rootfs/tar)

- Installed packages: `1089` entries in `/var/lib/dpkg/status`; all checked
  package names returned `install ok installed`, no `MISSING` output, including
  `systemd`, `systemd-sysv`, `udev`, `kmod`, `initramfs-tools`, `linux-base`,
  `openssh-server`, `network-manager`, `gdm3` (`50.3-0ubuntu0.2`),
  `gnome-shell` (`50.1-0ubuntu1.5`), `gnome-initial-setup` (`50.0-0ubuntu7.2`),
  `gnome-snapshot`, `libcamera0.7`/`libcamera-tools` (`0.7.0-1ubuntu2`),
  `gstreamer1.0-libcamera`, `libspa-0.2-libcamera`, `pipewire`,
  `wireplumber`, `xdg-desktop-portal-gnome`, common tools, and exact SDK
  `linux-image-7.2.0-qcom-next-20260826`,
  `linux-headers-7.2.0-qcom-next-20260826`,
  `quectel-pi-h1-vendor` (`17+7.2.0-qcom-next-20260826-20quecpih1`) and all four
  `quectel-pi-h1-kmod-*` packages (`7.2.0-qcom-next-20260826-20quecpih1`).
- `dpkg-query` for `camx-camera`: `no packages found matching camx-camera`.
- `/usr/lib/os-release`: `PRETTY_NAME="Ubuntu 26.04.1 LTS"`, `ID=ubuntu`,
  `VERSION_ID="26.04"`, `VERSION_CODENAME=resolute`,
  `UBUNTU_CODENAME=resolute`.
- `/etc/hostname` = `ubuntu-pi-h1`; `/etc/hosts` has `127.0.0.1 localhost`,
  `127.0.1.1 ubuntu-pi-h1`, `::1 localhost ...`; `/etc/fstab` exists.
- `/boot/vmlinuz-7.2.0-qcom-next-20260826` (16 MiB),
  `/boot/initrd.img-7.2.0-qcom-next-20260826` (18 MiB),
  `/usr/lib/linux-image-7.2.0-qcom-next-20260826/qcom/qcs6490-quectel-pi-h1.dtb`
  (199654 bytes) all present in tar.
- `etc/passwd`: `root:x:0:0...` and `debian:x:1000:1000::/home/debian:/bin/bash`;
  `etc/shadow`: both root and debian have yescrypt hashes (`$y$...`), debian
  groups include `sudo`, `audio`, `video`, `render`; `/home/debian` exists.
- Enabled unit symlinks in rootfs:
  `multi-user.target.wants/NetworkManager.service`,
  `multi-user.target.wants/ssh.service`,
  `getty.target.wants/serial-getty@ttyMSM0.service`.
  `/etc/ssh/sshd_config.d/50-sdk-password-auth.conf` contains
  `PasswordAuthentication yes`; SSH host keys generated.
- Apt cleanup: `/etc/apt/sources.list.d/` contains only `ubuntu.sources`;
  no `/media/apt-local-repo`, no local source/list/cache files in tar; no
  `apt-local-repo`/`sdk-local` debris found by `tar -tf | grep`.
- GIS/first-boot config: `usr/lib/tmpfiles.d/gnome-initial-setup.conf`,
  `etc/modprobe.d/lt9611-uxd-only.conf`, `etc/sudoers.d/90-debos`,
  `etc/sudoers.d/disable-fqdn` and `adduser.conf` extra groups present.
- Flash rootfs `/etc/fstab` written by `tools/make-flash-image.sh` includes
  root ext4, ESP `nofail,noauto`, and `PARTLABEL=persist /var/persist`; both
  root and debian shadow entries present after image assembly.

## Buildconfig / isolation checks

- `bash -n build-firmware-ubuntu.sh ubuntu/build-rootfs.sh
  ubuntu/build-rootfs-inner.sh quectel_build/compile/build.sh` -> `SYNTAX_OK`.
- `buildconfig QSM565DWF v1.0.0 DEBIAN STD` prints
  `os = DEBIAN (Debian rootfs; LINUX is a legacy alias)` and
  `out dir = .../out/quectel-pi-h1`.
- `buildconfig QSM565DWF v1.0.0 UBUNTU STD` prints
  `os = UBUNTU (Ubuntu 26.04 resolute arm64 rootfs)` and
  `out dir = .../out/quectel-pi-h1-ubuntu26.04`.
- Helper checks: UBUNTU -> `_q_out_dir` `out/quectel-pi-h1-ubuntu26.04`,
  `_q_pkg_dir` `quectel_build/v1.0.0-ubuntu26.04`, `_q_kernel_release`
  `7.2.0-qcom-next-20260826`; DEBIAN -> `out/quectel-pi-h1`,
  `quectel_build/v1.0.0`, same kernel release.
- Existing Debian artifacts untouched: `out/quectel-pi-h1/{rootfs.tar,
  linux-quectel-pi-h1.efi,flash/efi.img,flash/system-small.img}` mtimes remained
  2026-12-24 12:22-12:23 (from before this work).

## Additional verification (20:09 UTC)

- `bash -n build-firmware-ubuntu.sh ubuntu/build-rootfs.sh
  ubuntu/build-rootfs-inner.sh quectel_build/compile/build.sh` -> `SYNTAX_OK`.
- `buildconfig QSM565DWF v1.0.0 DEBIAN STD` printed `os = DEBIAN (Debian
  rootfs; LINUX is a legacy alias)` / `out dir = .../out/quectel-pi-h1`;
  `buildconfig ... UBUNTU STD` printed `os = UBUNTU (Ubuntu 26.04 resolute arm64
  rootfs)` / `out dir = .../out/quectel-pi-h1-ubuntu26.04`. Final runtime config
  left on `UBUNTU`.
- Helpers with UBUNTU config: `_q_out_dir quectel-pi-h1` ->
  `.../out/quectel-pi-h1-ubuntu26.04`; `_q_pkg_dir v1.0.0` ->
  `.../quectel_build/v1.0.0-ubuntu26.04`; `_q_kernel_release quectel-pi-h1` ->
  `7.2.0-qcom-next-20260826`.
- `buildpackage` with UBUNTU config -> `RC=0`, wrote
  `quectel_build/v1.0.0-ubuntu26.04/` with `efi.img`, `system-small.img`,
  `rawprogram0.xml`, `patch0.xml`, `prog_firehose_Qcm6490_ddr.elf`,
  `build-info.txt` (`kernel = 7.2.0-qcom-next-20260826`, `os = UBUNTU`).
- Repacked rootfs (`rootfs.tar` 20:07) and flash images (20:08) contain the GIS
  config files; `tar -tf | grep local-repo` returned none; flash
  `system-small.img` `/etc/fstab` has root/ESP/persist entries and root+debian
  shadow entries.
- Rootfs `dpkg` status count: 1089 packages; `camx-camera` absent (`dpkg-query:
  no packages found matching camx-camera`); kernel/headers/vendor/all four kmod
  packages at expected exact versions.

## Unverified / caveats

- The expanded build completed at 20:03; the final GIS/first-boot config block
  was added to `ubuntu/build-rootfs-inner.sh` at 20:07 and applied equivalently
  to the built rootfs tree, then `rootfs.tar` was repacked and
  `tools/make-flash-image.sh` rerun. A full end-to-end `build-firmware-ubuntu.sh`
  rerun after that script edit was not performed.
- A concurrent duplicate build was attempted at 19:37 and failed when the other
  build recreated the shared `out/quectel-pi-h1-ubuntu26.04/rootfs` during dpkg;
  the subsequent serialized build succeeded (`RC=0`).
- No board flash or hardware boot was performed (prohibited by task). Runtime
  boot, serial getty login, SSH login, GNOME/GIS first-boot session, libcamera/
  PipeWire camera/audio capture, NetworkManager WiFi, and actual `buildall`/
  `flash` hardware invocation were not exercised on hardware; `buildpackage`
  was exercised on host.

## Iteration 2 (task #32 follow-up, 2026-12-24 20:48 UTC)

Files changed: `ubuntu/build-rootfs-inner.sh` only (plus this log and saved
build log below). Full end-to-end rebuild after all script edits succeeded.

Changes:
- Added firmware package list: `linux-firmware-qualcomm-graphics`,
  `linux-firmware-qualcomm-misc`, `linux-firmware-qualcomm-wireless`,
  `firmware-qcom-dsp`, `ezurio-qca-firmware`,
  `hexagon-dsp-binaries-thundercomm-rb3gen2`; apt install runs with
  `-o Dpkg::Options::=--force-overwrite` for the misc/dsp `.jsn` overlap.
- Locale: uncommented `en_US.UTF-8 UTF-8` in `/etc/locale.gen`, ran `locale-gen`,
  wrote `/etc/default/locale` with `LANG=en_US.UTF-8`; chroot `locale -a` shows
  `en_US.utf8`.
- qbootctl: `systemctl disable qbootctl.service || true` and
  `systemctl mask qbootctl.service || true`, removed wants symlink and enforced
  `/etc/systemd/system/qbootctl.service -> /dev/null`; `systemctl is-enabled`
  returns `masked`; package `qbootctl 0.2.2-1build1` remains installed.
- Time sync: added `systemd-timesyncd`; enabled symlink
  `/etc/systemd/system/sysinit.target.wants/systemd-timesyncd.service ->
  /usr/lib/systemd/system/systemd-timesyncd.service`; `systemctl is-enabled`
  returns `enabled`; `/etc/systemd/timesyncd.conf` exists.

Verification:
- Build command `./build-firmware-ubuntu.sh quectel-pi-h1` -> `RC=0`; log saved
  at `log/2026-12-24-ubuntu-rootfs-feasibility/ubuntu-build-task32.log`.
  Dpkg logged overwrite warnings for `qcom/*/*.jsn` between
  `linux-firmware-qualcomm-misc` and `firmware-qcom-dsp`; force-overwrite made
  the install complete successfully.
- Rootfs package count `1096`; all firmware/systemd-timesyncd listed packages
  `install ok installed`:
  `linux-firmware-qualcomm-graphics 20260319.git217ca6e4-0ubuntu1.1`,
  `linux-firmware-qualcomm-misc 20260319.git217ca6e4-0ubuntu2.1`,
  `linux-firmware-qualcomm-wireless 20260319.git217ca6e4-0ubuntu1.2`,
  `firmware-qcom-dsp 0~20251021-1`, `ezurio-qca-firmware
  0.0~git20230404.bad01ca-2`, `hexagon-dsp-binaries-thundercomm-rb3gen2
  0~20251021-1`, `systemd-timesyncd 259.9-0ubuntu0.1`.
- Firmware paths present in rootfs and tar, symlinks resolve:
  `usr/lib/firmware/qcom/qcs6490/adsp.mbn` -> `../qcm6490/adsp.mbn`
  (12693084 bytes), `cdsp.mbn` -> `../qcm6490/cdsp.mbn` (3637248 bytes),
  `a660_zap.mbn.zst` -> `../qcm6490/a660_zap.mbn.zst` (2453 bytes),
  `qupv3fw.elf.zst` -> `../qcm6490/qupv3fw.elf.zst` (15435 bytes),
  `wpss.mbn.zst` -> `../../ath11k/WCN6750/hw1.0/qcm6490/wpss.mbn.zst`
  (3347313 bytes); `qcom/a660_sqe.fw.zst` (18343 bytes) and
  `qcom/a660_gmu.bin.zst` (35517 bytes) present; no missing/broken firmware
  links.
- libcamera/GIS/common packages still `install ok installed` (gdm3, gnome-shell,
  gnome-initial-setup, gnome-snapshot, libcamera0.7, libcamera-tools,
  libcamera-v4l2, libcamera-ipa, gstreamer1.0-libcamera, libspa-0.2-libcamera,
  pipewire, wireplumber); `camx-camera` still absent.
- Artifacts rebuilt: `rootfs.tar` 3.2 GiB, `linux-quectel-pi-h1.efi` 34 MiB,
  `flash/efi.img` 512 MiB, `flash/system-small.img` 8.0 GiB, `rawprogram0.xml`,
  `patch0.xml`, firehose present. UKI PE machine `0xaa64`, `.dtb` section
  present. Existing Debian `out/quectel-pi-h1` artifact mtimes unchanged.

Unverified:
- No board flash or boot was performed in this iteration; runtime
  `systemctl --failed`, locale warning absence on SSH, and timesyncd syncing
  need board confirmation after a future flash. The firmware/driver behavior
  (GPU/GMU, ADSP/CDSP, WiFi, camera) was not hardware-reverified here.
- This iteration's end-to-end build ran after the final script edit, so the
  earlier iteration-1 caveat about a post-build GIS edit is superseded for
  iteration 2 artifacts.

## Iteration 3 (task #33 follow-up, 2026-12-25)

Files changed: `ubuntu/build-rootfs-inner.sh` (plus this log and saved build
log `ubuntu-build-task33.log`). No Debian files or `out/quectel-pi-h1`
artifacts were touched.

Changes:
- Display probe ordering: created `/etc/modules-load.d/00-msm.conf` containing
  `msm`; explicitly enabled `systemd-modules-load.service` via
  `/etc/systemd/system/sysinit.target.wants/systemd-modules-load.service ->
  /usr/lib/systemd/system/systemd-modules-load.service` (system unit already
  statically wanted; explicit symlink added and asserted). `00-msm.conf` sorts
  before `hdmi_codec_alias.conf`, `lt9611.conf`, `yt6801.conf`, so
  `systemd-modules-load` loads `msm` before the LT9611 bridge drivers.
- Removed the test `debian` account/host setup from the Ubuntu path: no
  regular-user creation, no `/home/debian`, no `chpasswd`; `/etc/adduser.conf`
  keeps `EXTRA_GROUPS="adm audio kvm render sudo video"` and
  `ADD_EXTRA_GROUPS=1` (docker/fastrpc are appended only when those groups
  exist; they do not in this image). SSH server remains installed with
  `PasswordAuthentication yes`; GNOME/GIS packages and GIS tmpfiles/modprobe/
  sudoers config remain. The `gnome-initial-setup` system user is created
  explicitly (Ubuntu package only provides its group): `gnome-initial-setup`
  uid 999, gid 981, home `/run/gnome-initial-setup`, shell `/usr/sbin/nologin`.
  Root remains; all other accounts are package system accounts.
- Script now asserts: `00-msm.conf` content `msm` and first in sorted
  `modules-load.d`, `systemd-modules-load.service` wanted by
  `sysinit.target`, root and `gnome-initial-setup` passwd entries, no `debian`
  entries in `/etc/passwd`, `/etc/shadow`, `/etc/group`, no `/home/debian`,
  and no regular UID 1000-65533 account.

Build and verification:
- `./build-firmware-ubuntu.sh quectel-pi-h1` -> `RC=0`; log at
  `log/2026-12-24-ubuntu-rootfs-feasibility/ubuntu-build-task33.log`.
- Rootfs and `rootfs.tar` contain `/etc/modules-load.d/00-msm.conf` with `msm`;
  sorted list: `00-msm.conf`, `hdmi_codec_alias.conf`, `lt9611.conf`,
  `yt6801.conf`. `systemd-modules-load.service` symlink present in both
  `/etc/systemd/system/sysinit.target.wants/` and unit `/usr/lib` wants.
- Initramfs review: `lsinitramfs rootfs/boot/initrd.img-7.2.0-qcom-next-20260826`
  lists `kernel/drivers/gpu/drm/msm/msm.ko` and
  `kernel/drivers/gpu/drm/bridge/lontium-lt9611uxd.ko` (810 entries), but the
  initramfs has no modules-load.d config; loading happens after switch-root via
  rootfs `systemd-modules-load.service`, ordered before the LT9611 configs and
  before sysinit.target. Board test (external) proved this early-`msm` boot works;
  no initramfs modification was needed for this fix.
- No `debian` user/home in rootfs or tar: `grep '^debian:'` over tar
  `etc/passwd`, `etc/shadow`, `etc/group` all empty; no `./home/debian` entry;
  `/home` is empty; root entry present; no UID 1000-65533 user;
  `gnome-initial-setup:x:999:981:GNOME Initial Setup:/run/gnome-initial-setup:/usr/sbin/nologin`
  present in passwd and group 981 present.
- `openssh-server` `1:10.2p1-2ubuntu3.8` installed; PasswordAuthentication yes
  config and SSH host keys present. GNOME/GIS/libcamera/firmware packages all
  `install ok installed`; `camx-camera` absent; `qbootctl.service` still masked;
  locale remains `en_US.UTF-8`; firmware files/links present.
- Artifacts rebuilt under `out/quectel-pi-h1-ubuntu26.04/`: `rootfs.tar` 3.2 GiB,
  `linux-quectel-pi-h1.efi` 34 MiB (PE `0xaa64`, `.dtb` present),
  `flash/efi.img` 512 MiB, `flash/system-small.img` 8.0 GiB,
  `rawprogram0.xml`, `patch0.xml`, firehose. Debian `out/quectel-pi-h1`
  artifact mtimes remain 2026-12-24 12:22-12:23 (untouched).

Unverified:
- No flash or board boot was performed in this iteration. Expected on-board
  effects (`/dev/dri/card0` + `renderD128`, HDMI bridge probe, clean
  `systemctl --failed`, GDM/GNOME Initial Setup first-user creation) are not
  re-measured here; they require flashing the new image. The no-`debian`-user
  change means SSH login with `debian` is intentionally gone until GIS creates
  a first user.
- The 10:04-10:31 full `build-firmware-ubuntu.sh` build included the early-msm
  and no-`debian` changes; the `gnome-initial-setup` system-user creation was
  then added to `ubuntu/build-rootfs-inner.sh` and applied equivalently to the
  built rootfs via chroot `useradd`, after which `rootfs.tar` was repacked and
  `tools/make-flash-image.sh` rerun (10:34). A full end-to-end rebuild after
  that final small edit was not rerun; UKI was unchanged by it.

## Iteration 4 (task #34 GIS first-login mask, 2026-12-25)

Files changed: `ubuntu/build-rootfs-inner.sh` (plus this log and saved build
log `ubuntu-build-task34.log`). Full `./build-firmware-ubuntu.sh quectel-pi-h1`
rebuild was run after the final script edits; `RC=0`.

Changes:
- In the rootfs chroot configuration, created `/etc/systemd/user` masks:
  `gnome-initial-setup-first-login.service -> /dev/null` and
  `gnome-initial-setup-upgrade-login.service -> /dev/null`. This disables the
  first-login and post-upgrade GIS user services that triggered the repeated
  Ubuntu Insights/whoopsie polkit auth dialogs, while leaving
  `gnome-initial-setup.service` and
  `gnome-initial-setup-copy-worker.service` intact so GDM system GIS still
  creates the first user and copy-worker still runs.
- Added script assertions for both `/dev/null` masks, presence of
  `/usr/lib/systemd/user/gnome-initial-setup.service` and
  `gnome-initial-setup-copy-worker.service`, and presence of
  `/usr/lib/systemd/system/gdm.service`.

Verification:
- Full build command `./build-firmware-ubuntu.sh quectel-pi-h1` -> `RC=0`;
  log at `log/2026-12-24-ubuntu-rootfs-feasibility/ubuntu-build-task34.log`.
- `rootfs.tar` contains both masks:
  `./etc/systemd/user/gnome-initial-setup-first-login.service -> /dev/null`
  and `./etc/systemd/user/gnome-initial-setup-upgrade-login.service -> /dev/null`.
- Untouched units present in tar: `/usr/lib/systemd/user/gnome-initial-setup.service`
  (315 B), `/usr/lib/systemd/user/gnome-initial-setup-copy-worker.service`
  (483 B), `/usr/lib/systemd/system/gdm.service` (1185 B); package user
  wants links remain in `/usr/lib/systemd/user/gnome-session.target.wants/`.
- Prior task #33 behavior remains: `/etc/modules-load.d/00-msm.conf` = `msm`;
  root/`gnome-initial-setup` system user only; no `debian` in passwd/shadow/
  group and no `/home/debian`.
- Artifacts rebuilt: `rootfs.tar` 3.2 GiB, `linux-quectel-pi-h1.efi` 34 MiB
  (PE `0xaa64`, `.dtb` present), `flash/efi.img` 512 MiB,
  `flash/system-small.img` 8.0 GiB, `rawprogram0.xml`, `patch0.xml`, firehose.
  Debian `out/quectel-pi-h1` artifact mtimes remain 2026-12-24 12:22-12:23
  (untouched).

Unverified:
- No flash or board boot was performed in this iteration. The expected board
  effect (no `gnome-initial-setup --existing-user`, no repeated whoopsie/polkit
  dialogs for 60s+, clean `systemctl --failed`) needs a future board test after
  flashing.

## Iteration 5 (task #36 Ubuntu camx-camera integration, 2026-12-25)

Files changed: `ubuntu/build-rootfs.sh`, `ubuntu/build-rootfs-inner.sh`, added
`ubuntu/debs/README.md`, plus this log and build log
`log/2026-12-24-ubuntu-rootfs-feasibility/ubuntu-build-task36.log`.

Changes:
- Host builder `ubuntu/build-rootfs.sh` now requires exactly one
  `ubuntu/debs/camx-camera_*+ubuntu26.04_arm64.deb`, derives
  `CAMX_UBUNTU_VERSION` with `dpkg-deb -f`, and stages an isolated apt repo at
  `out/<board>-ubuntu26.04/apt-repo` containing copies of all `*.deb` from
  `UBUNTU_DEB_REPO` except `camx-camera_*.deb` plus the Ubuntu camx deb, with
  regenerated `Packages`/`Packages.gz` (`dpkg-scanpackages`). The repo is bind
  mounted read-only as `/repo` in the container; `CAMX_UBUNTU_VERSION` is passed
  to the inner script. Debian `out/<board>/local-repo` is not modified.
- Inner builder adds `ocl-icd-libopencl1` and
  `camx-camera=${CAMX_UBUNTU_VERSION}` to `PKGS`, mounts `/repo` at
  `/media/apt-local-repo`, replaces the old "must not be installed" check with
  an exact installed-version check and a `/repo/Packages` version check, and
  asserts the required camx binaries, service, kernel modules and bundled
  compatibility libraries. Existing fixes remain (no pre-created user,
  `00-msm.conf`, firmware, locale, timesyncd, qbootctl mask); GIS masks were not
  added (absent in the built rootfs).
- `ubuntu/debs/README.md` records the Ubuntu deb origin, SHA256
  (`f22181e45582fa4748af8cdafe6e47d1e04d663c6ee403da4af9bd3eded2a544`) and
  rebuild instructions.

Verification:
- `./build-firmware-ubuntu.sh quectel-pi-h1` -> `RC=0`; log at
  `log/2026-12-24-ubuntu-rootfs-feasibility/ubuntu-build-task36.log`.
- Rootfs `dpkg` status and `rootfs.tar` both show
  `camx-camera install ok installed
  1.7.0+1.0.13+7.2.0-qcom-next-20260826-20quecpih1+ubuntu26.04` and
  `ocl-icd-libopencl1 2.3.4-1`; no Debian camx-camera version is in
  `apt-repo/Packages` or installed in the rootfs.
- Present in rootfs/tar: `/usr/bin/qmmf-cam`, `/usr/bin/cam-server`,
  `/usr/bin/camx-v4l2-bridge`, `/etc/systemd/system/cam-server.service`,
  `/usr/lib/modules/7.2.0-qcom-next-20260826/updates/camera/camera_qcm6490.ko`,
  `/usr/lib/modules/7.2.0-qcom-next-20260826/extra/v4l2loopback.ko` (visible as
  `/lib/modules/...` via usrmerge symlink `/lib -> usr/lib`),
  `/usr/lib/aarch64-linux-gnu/libxml2.so.2`, `libcamera.so.0.4`,
  `libcamera-base.so.0.4`, `libcdsprpc.so.1`.
- `apt-repo` contains 8 entries (7 shared debs minus Debian camx + Ubuntu camx);
  `rootfs.tar` has no `media/apt-local-repo`, `sdk-local.list`, or
  `policy-rc.d` leftovers. `00-msm.conf` = `msm`, locale `en_US.UTF-8`,
  `qbootctl.service -> /dev/null`, no `/etc/systemd/user/gnome-initial-*`
  masks, root/`gnome-initial-setup` accounts only.
- Artifacts rebuilt under `out/quectel-pi-h1-ubuntu26.04/`: `rootfs.tar` 3.7 GiB,
  `linux-quectel-pi-h1.efi` 34 MiB (PE `0xaa64`, `.dtb` present),
  `flash/efi.img` 512 MiB, `flash/system-small.img` 8.0 GiB. Debian
  `out/quectel-pi-h1` artifacts and `local-repo` mtimes/content remain
  2026-12-24 (untouched).

Unverified:
- No flash or board boot was performed. On-board camera functionality
  (`camera_qcm6490` module load, cam-server/v4l2loopback behavior, qmmf-cam)
  requires a future flash/boot test.

## Iteration 6 (task #37 Bluetooth startup wait, 2026-12-25)

Files changed: added `ubuntu/files/quectel-bt-mac-wait` (0755) and
`ubuntu/files/quectel-bt-mac-wait.conf` (0644); edited
`ubuntu/build-rootfs-inner.sh` (plus this log and build log
`ubuntu-build-task37.log`). Debian files and `out/quectel-pi-h1` untouched.

Changes:
- New wrapper `/usr/libexec/quectel-bt-mac-wait`: polls up to 30x1s for
  `bluetoothctl show` to print a `Controller ` line, sleeps 1s, then execs
  `/usr/libexec/quectel-bt-mac "$dev"`; exits 75 if no controller appears.
- New drop-in `quectel-bt-mac@.service.d/10-wait.conf`:
  `[Unit] After=bluetooth.service`, `Wants=bluetooth.service`;
  `[Service] TimeoutStartSec=90`, `ExecStart=`, and
  `ExecStart=/usr/libexec/quectel-bt-mac-wait %i`.
- Inner builder installs both files from the mounted `$SDK/ubuntu/files`
  (`install -D`, root-owned, 0755/0644) and asserts: wrapper executable,
  drop-in has `After=bluetooth.service` and wrapper `ExecStart`, vendor unit
  and `90-quectel-bt-mac.rules` present, `bluetooth.service` enabled, and
  `quectel-bt-mac@hci0.service`/`quectel-bt-mac@.service` not masked.

Verification:
- `bash -n ubuntu/build-rootfs-inner.sh ubuntu/build-rootfs.sh
  build-firmware-ubuntu.sh` and `bash -n ubuntu/files/quectel-bt-mac-wait` ->
  `SYNTAX_OK`.
- `./build-firmware-ubuntu.sh quectel-pi-h1` -> `RC=0`; log at
  `log/2026-12-24-ubuntu-rootfs-feasibility/ubuntu-build-task37.log`.
- Rootfs and `rootfs.tar` contain `./usr/libexec/quectel-bt-mac-wait`
  (`-rwxr-xr-x 0/0`), `./etc/systemd/system/quectel-bt-mac@.service.d/10-wait.conf`
  (`-rw-r--r-- 0/0`) with the expected `After=bluetooth.service` and
  `ExecStart=/usr/libexec/quectel-bt-mac-wait %i` content, vendor
  `quectel-bt-mac@.service` and `90-quectel-bt-mac.rules`, and the
  `bluetooth.target.wants/bluetooth.service` symlink. No
  `quectel-bt-mac@*` mask in rootfs.
- Prior fixes verified in rootfs/tar: `camx-camera
  1.7.0+1.0.13+7.2.0-qcom-next-20260826-20quecpih1+ubuntu26.04` and
  `ocl-icd-libopencl1 2.3.4-1` installed; `00-msm.conf` = `msm`; no `debian`
  user or `/home/debian`; no `/etc/systemd/user` GIS masks; root and
  `gnome-initial-setup` accounts only.
- Artifacts rebuilt under `out/quectel-pi-h1-ubuntu26.04/`: `rootfs.tar`
  3.7 GiB, `linux-quectel-pi-h1.efi` 34 MiB, `flash/efi.img` 512 MiB,
  `flash/system-small.img` 8.0 GiB. Debian `out/quectel-pi-h1` artifact mtimes
  remain 2026-12-24 12:22-12:23 (untouched).

Unverified:
- No flash or board boot was performed. The runtime effect (no QCA init race,
  no `Opcode 0x0c03 failed -110`, no `quectel-bt-mac@hci0` exit-75 loop, factory
  MAC applied to a UP controller) requires a future board test.
