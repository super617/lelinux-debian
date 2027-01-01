# 29 — independent verification of ext4 rootfs exclusion and commit (task #31)

- Date: 2027-01-01 (UTC)
- Role: teammate `ext4verify` (task #31). Independent verification + commit; no
  full image build, no flash, no push.
- Verdict: **PASS** (offline vendor-deb and static checks only; full debos ext4
  rootfs build and on-board checks were not run).

## A. Static checks

Commands run from SDK root:

```text
$ bash -n tools/build-vendor-debs.sh build-firmware.sh
bash-n OK

$ git status --porcelain   (relevant entries)
 M boards/quectel-pi-h1/board.env
R  boards/quectel-pi-h1/rootfs/etc/default/snapctl -> boards/quectel-pi-h1/rootfs-btrfs/etc/default/snapctl
R  boards/quectel-pi-h1/rootfs/etc/initramfs-tools/hooks/snapctl -> boards/quectel-pi-h1/rootfs-btrfs/etc/initramfs-tools/hooks/snapctl
R  boards/quectel-pi-h1/rootfs/etc/initramfs-tools/scripts/local-top/snapctl -> boards/quectel-pi-h1/rootfs-btrfs/etc/initramfs-tools/scripts/local-top/snapctl
R  boards/quectel-pi-h1/rootfs/etc/systemd/system/multi-user.target.wants/quectel-pi-h1-snap-boot.service -> boards/quectel-pi-h1/rootfs-btrfs/etc/systemd/system/multi-user.target.wants/quectel-pi-h1-snap-boot.service
R  boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-pi-h1-snap-boot.service -> boards/quectel-pi-h1/rootfs-btrfs/etc/systemd/system/quectel-pi-h1-snap-boot.service
R  boards/quectel-pi-h1/rootfs/usr/lib/snapctl/initramfs-selector -> boards/quectel-pi-h1/rootfs-btrfs/usr/lib/snapctl/initramfs-selector
R  boards/quectel-pi-h1/rootfs/usr/sbin/snapctl -> boards/quectel-pi-h1/rootfs-btrfs/usr/sbin/snapctl
 M build-firmware.sh
 M skills/btrfs-snapctl/SKILL.md
 M skills/vendor-packaging/SKILL.md
 M tools/build-vendor-debs.sh
?? log/2026-12-29-quectel-ota-btrfs/28-ext4-clean.md
```

Unrelated pre-existing modifications (not staged, not committed):
`boards/quectel-pi-h1/rootfs/usr/sbin/quectel-wifi-country`, untracked logs,
`quectel_build/...`.

- `boards/quectel-pi-h1/board.env`: contains
  `BTRFS_ROOTFS_DIR="boards/quectel-pi-h1/rootfs-btrfs"` and `VENDOR_VER=25`.
- `boards/quectel-pi-h1/rootfs/`: `find` shows no `snapctl` / `snap-boot` files
  left; `usr/sbin/quectel-pi-h1-grow-rootfs`,
  `etc/systemd/system/quectel-pi-h1-grow-rootfs.service` and the wants symlink
  stay in `rootfs/`.
- `boards/quectel-pi-h1/rootfs-btrfs/`: holds the 8 moved entries at the same
  relative paths; the wants symlink still points to
  `../quectel-pi-h1-snap-boot.service`.
- `debian/recipes/rootfs.yaml` is unmodified: `btrfs-progs` and the initramfs
  `btrfs` module write are both inside `{{- if eq $rootfsfs "btrfs" }}`
  (lines ~421 and ~883).
- `git diff` for the two skills documents the `rootfs-btrfs/` split,
  `BTRFS_ROOTFS_DIR`, `ROOTFS_FS=btrfs` gating and the ext4 exclusion.
- `build-firmware.sh` `vendor_hash()` adds `rootfs_fs=$ROOTFS_FS`,
  `BTRFS_ROOTFS_DIR=...` and the overlay directory to `inputs_hash`;
  `tools/build-vendor-debs.sh` packs `BTRFS_ROOTFS_DIR` only when
  `ROOTFS_FS=btrfs` and dies if the directory is missing.

## B. Independent regeneration (temp OUT only)

```text
$ before=$(find out/quectel-pi-h1 -printf '%p %s %T@\n' | sort | sha256sum)
$ ROOTFS_FS=ext4  OUT=/tmp/ext4verify-ext4  tools/build-vendor-debs.sh quectel-pi-h1   # rc=0
$ ROOTFS_FS=btrfs OUT=/tmp/ext4verify-btrfs tools/build-vendor-debs.sh quectel-pi-h1   # rc=0
$ after=$(find out/quectel-pi-h1 -printf '%p %s %T@\n' | sort | sha256sum)
before = after = 4e2ec6b75c569a05bc9ecf59baafce7087e7f3727fc6319c75412026d93bc7fa
```

Built debs (both `Version: 25+7.2.0-qcom-next-20260826-26quecpih1`,
`Depends: linux-image-7.2.0-qcom-next-20260826 (= 7.2.0-qcom-next-20260826-26quecpih1)`):

- `/tmp/ext4verify-ext4/local-repo/quectel-pi-h1-vendor_25+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb`
  (86 entries)
- `/tmp/ext4verify-btrfs/local-repo/quectel-pi-h1-vendor_25+7.2.0-qcom-next-20260826-26quecpih1_arm64.deb`
  (99 entries)

`dpkg-deb -c` checks:

```text
ext4 grep -iE 'snapctl|snap-boot|btrfs|local-top'   -> NONE
ext4 grow-rootfs:
-rw-r--r-- root/root  332 ./etc/systemd/system/quectel-pi-h1-grow-rootfs.service
-rwxr-xr-x root/root  402 ./usr/sbin/quectel-pi-h1-grow-rootfs
lrwxrwxrwx root/root    0 ./etc/systemd/system/multi-user.target.wants/quectel-pi-h1-grow-rootfs.service -> ../quectel-pi-h1-grow-rootfs.service

btrfs required entries present:
-rw-r--r-- root/root   568 ./etc/default/snapctl
-rwxr-xr-x root/root   718 ./etc/initramfs-tools/hooks/snapctl
-rwxr-xr-x root/root   409 ./etc/initramfs-tools/scripts/local-top/snapctl
-rw-r--r-- root/root   243 ./etc/systemd/system/quectel-pi-h1-snap-boot.service
-rwxr-xr-x root/root  5380 ./usr/lib/snapctl/initramfs-selector
-rwxr-xr-x root/root 16107 ./usr/sbin/snapctl
lrwxrwxrwx root/root     0 ./etc/systemd/system/multi-user.target.wants/quectel-pi-h1-snap-boot.service -> ../quectel-pi-h1-snap-boot.service
btrfs grow-rootfs: same three entries as ext4 (present in both)
```

- Ownership: `awk 'NR>1 && $2!="root/root"'` on both `dpkg-deb -c` outputs
  prints nothing.
- Symlinks: the snap-boot wants link is relative
  (`../quectel-pi-h1-snap-boot.service`), as are the other wants links.
  Pre-existing absolute links (`colord.service -> /dev/null`,
  `wlan_mac.bin -> /var/persist/wlan_mac.bin`,
  `ifconfig -> /usr/sbin/ifconfig`) are unchanged from HEAD.
- `btrfs-progs` is not shipped in either vendor deb (`grep -i btrfs-progs` on
  both -> NONE); it is a recipe package gated on `rootfsfs=btrfs`.

`vendor_hash` differs by filesystem:

```text
$ ROOTFS_FS=ext4  STAMPS_ONLY=1 OUT=/tmp/ext4verify-stamps-ext4  ./build-firmware.sh quectel-pi-h1
    vendor  4ec05ad213f34b38951f74948d3cd933195df0175aae0cfc3448f1a9dc4d5dfe stale
$ ROOTFS_FS=btrfs STAMPS_ONLY=1 OUT=/tmp/ext4verify-stamps-btrfs ./build-firmware.sh quectel-pi-h1
    vendor  438b79419ab1eec2a7bf3ed59e7ee2298946f15f9f8e28c81bf8aedb84a20fbf stale
```

Post-verification `find out/quectel-pi-h1 ... | sha256sum` stayed
`4e2ec6b75c569a05bc9ecf59baafce7087e7f3727fc6319c75412026d93bc7fa`.

## C. Commit (no push)

Staged only the task files (deleted/moved btrfs-only paths, board.env,
build-firmware.sh, tools/build-vendor-debs.sh, the two skills, log 28 and 29).
Commit message: `debian-sdk: exclude btrfs-only rootfs files from ext4 builds`.

## Not verified

- Full debos ext4 rootfs build (`./build-firmware.sh` with `ROOTFS_FS=ext4`)
  and inspection of the resulting ext4 image were not run.
- No flash or on-board verification; `btrfs` behaviour on hardware was not
  re-run (covered by task #27 evidence, not this check).

## Post-commit record

`git show --stat --oneline HEAD` before amending this log into the commit:

```text
c552f63 debian-sdk: exclude btrfs-only rootfs files from ext4 builds
 boards/quectel-pi-h1/board.env                     |   2 +
 .../{rootfs => rootfs-btrfs}/etc/default/snapctl   |   0
 .../etc/initramfs-tools/hooks/snapctl              |   0
 .../etc/initramfs-tools/scripts/local-top/snapctl  |   0
 .../quectel-pi-h1-snap-boot.service                |   0
 .../systemd/system/quectel-pi-h1-snap-boot.service |   0
 .../usr/lib/snapctl/initramfs-selector             |   0
 .../{rootfs => rootfs-btrfs}/usr/sbin/snapctl      |   0
 build-firmware.sh                                  |  12 +-
 log/2026-12-29-quectel-ota-btrfs/28-ext4-clean.md  |  95 +++++++++++++++
 .../29-ext4-verify-commit.md                       | 127 +++++++++++++++++++++
 skills/btrfs-snapctl/SKILL.md                      |  10 +-
 skills/vendor-packaging/SKILL.md                   |   9 +-
 tools/build-vendor-debs.sh                         |  10 ++
 14 files changed, 256 insertions(+), 9 deletions(-)
```

`git status --porcelain` after that commit:

```text
 M boards/quectel-pi-h1/rootfs/usr/sbin/quectel-wifi-country
?? log/2026-12-28-atci-media-commands/
?? log/2026-12-28-atci-skill-commit/
?? log/2026-12-28-atcid-fan-h1/
?? log/2026-12-28-clear-page-abort/
?? log/2026-12-28-flash-atci-fan-test/
?? log/2026-12-28-gnome-shell-leak/
?? log/2026-12-28-mic-compare/
?? log/2026-12-28-model-routing-skill/
?? log/2026-12-28-open-source-workflow-skill/
?? log/2026-12-28-pi-develop-skill-repo/
?? log/2026-12-28-pi-skill-mac-test/
?? log/2026-12-28-readme-flowchart/
?? log/2026-12-28-stress-monitor-evidence/
?? log/2026-12-28-stress-run/
?? log/2026-12-28-vpu-4k-playback/
?? log/2026-12-29-adb-driver-errors/
?? log/2026-12-29-camx2v4l2-zerocopy/
?? log/2026-12-29-gis-skip-wifi/
?? log/2026-12-29-pi-develop-skill/
?? log/2026-12-29-quectel-ota-btrfs/27-skill-and-push.md
?? log/2026-12-29-regdmn-1.7-port/
?? log/2026-12-29-regdmn-1.7-search/
?? log/2026-12-29-regdmn-xx-spam/
?? log/2026-12-30-camx-v4l2-in-driver/
?? log/RayNeo-6490-XR.md
?? "log/\346\226\271\346\241\210.png"
?? "log/\351\235\236\346\240\207PCBA\350\207\252\344\270\273\345\274\200\345\217\221\350\260\203\350\257\225\345\271\263\345\217\260.html"
?? quectel_build/QSM565DWFPARL1A01_BP01.001_Linux6.6.38_V01/
```

These records were then amended into the same commit; the final commit hash
changes and is reported to the lead. The tracked dirty file
(`quectel-wifi-country`) and the untracked entries above remain untouched.
