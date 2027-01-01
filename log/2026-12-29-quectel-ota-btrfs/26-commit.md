# 26 — Commit (task #28)

- Date: 2027-01-01 (UTC)
- Commit: `89cb6137acffa5b6d788516fd71ef022487b024d`
- Branch: `main` (not pushed)

## `git show --stat HEAD`

```text
commit 89cb6137acffa5b6d788516fd71ef022487b024d
Author: Igni.Li <igni.li@quectel.com>
Date:   Fri Jan 1 08:52:58 2027 +0800

    debian-sdk: rename ota tooling to snapctl and switch on demand
    
    Replace the ota_* / quectel-ota naming with snapctl / snap layout:
    - usr/sbin/ota_run -> usr/sbin/snapctl, selector under usr/lib/snapctl,
      initramfs hook/local-top and /etc/default/snapctl renamed accordingly
    - state/meta paths become /var/lib/snapctl and snap-meta; top mount /mnt/snap-top
    - drop quectel-ota-init.service and first-boot auto conversion: the
      initramfs selector keeps the top-level root when snap-meta/current_vol is
      absent, and snapctl boot-confirm is a no-op on top-level
    - add quectel-pi-h1-snap-boot.service as the boot confirm unit
    - bump quectel-pi-h1-vendor VENDOR_VER to 24
    
    Verified on Quectel Pi H1: fresh flash boots the stock btrfs top-level with
    no auto conversion and stays idle past 60s; snapctl init creates @system and
    @backup, writes current_vol and reboots; backup, @vtest snapshot rollback,
    rollback @system and delete all pass. Evidence in
    log/2026-12-29-quectel-ota-btrfs/25-snapctl-board-verify.md and board-run3/.

 boards/quectel-pi-h1/board.env                     |    2 +-
 .../rootfs/etc/default/{quectel-ota => snapctl}    |   10 +-
 .../initramfs-tools/hooks/{quectel-ota => snapctl} |    8 +-
 .../scripts/local-top/{quectel-ota => snapctl}     |    4 +-
 .../quectel-ota-boot.service                       |    1 -
 .../quectel-ota-init.service                       |    1 -
 .../quectel-pi-h1-snap-boot.service                |    1 +
 .../etc/systemd/system/quectel-ota-boot.service    |   12 -
 .../etc/systemd/system/quectel-ota-init.service    |   13 -
 .../systemd/system/quectel-pi-h1-snap-boot.service |   12 +
 .../ota-initramfs => snapctl/initramfs-selector}   |   34 +-
 .../rootfs/usr/sbin/{ota_run => snapctl}           |   88 +-
 log/2026-12-29-quectel-ota-btrfs/23-commit.md      |   53 +
 .../24-snapctl-rename.md                           |  181 ++
 .../25-snapctl-board-verify.md                     |   63 +
 log/2026-12-29-quectel-ota-btrfs/board-run3/b0.txt |   56 +
 .../board-run3/b1-init-output.txt                  | 2050 +++++++++++++++++++
 .../board-run3/b1-verify.txt                       |   32 +
 .../board-run3/b2-rollback-system-setup.txt        |   13 +
 .../board-run3/b2-setup.txt                        |   30 +
 .../board-run3/b2-verify-system-cleanup.txt        |   29 +
 .../board-run3/b2-verify-vtest.txt                 |   27 +
 .../board-run3/git-before-commit.txt               |   77 +
 .../board-run3/preflash-state.txt                  |   28 +
 .../board-run3/qdl-flash.log                       |    6 +
 .../board-run3/serial-01-powercycle.log            | 1823 +++++++++++++++++
 .../board-run3/serial-02-preflash-session.log      |   42 +
 .../board-run3/serial-03-edl-command.log           |    6 +
 .../board-run3/serial-04-boot-b0.log               |  Bin 0 -> 140691 bytes
 .../board-run3/serial-05-b0-session.log            |   70 +
 .../board-run3/serial-06-b1-init-reboot.log        | 2054 +++++++++++++++++++
 .../board-run3/serial-07-b1-verify.log             |   46 +
 .../board-run3/serial-09-b2-setup.log              |   34 +
 .../board-run3/serial-10-b2-reboot-vtest.log       | 2051 +++++++++++++++++++
 .../board-run3/serial-11-b2-verify-vtest.log       |   41 +
 .../board-run3/serial-12-b2-rollback-system.log    |   17 +
 .../board-run3/serial-13-b2-reboot-system.log      | 2056 ++++++++++++++++++++
 .../board-run3/serial-14-b2-final.log              |   43 +
 .../board-run3/serial-preprobe.log                 |    2 +
 39 files changed, 11016 insertions(+), 100 deletions(-)
```

## `git status --porcelain` after commit

```text
 M boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts
 M boards/quectel-pi-h1/rootfs/usr/sbin/quectel-wifi-country
 M boards/quectel-pi-h1/sources/atcid/TODO.md
 M boards/quectel-pi-h1/sources/atcid/atcid.c
?? boards/quectel-pi-h1/rootfs/etc/systemd/system/multi-user.target.wants/quectel-led.service
?? boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-led.service
?? boards/quectel-pi-h1/rootfs/usr/sbin/quectel-led-init.sh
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
?? log/2026-12-29-quectel-ota-btrfs/26-commit.md
?? log/2026-12-29-regdmn-1.7-port/
?? log/2026-12-29-regdmn-1.7-search/
?? log/2026-12-29-regdmn-xx-spam/
?? log/2026-12-30-camx-v4l2-in-driver/
?? log/2026-12-30-led-boot-default/
?? log/2026-12-30-led-build/
?? log/RayNeo-6490-XR.md
?? "log/\346\226\271\346\241\210.png"
?? "log/\351\235\236\346\240\207PCBA\350\207\252\344\270\273\345\274\200\345\217\221\350\260\203\350\257\225\345\271\263\345\217\260.html"
?? quectel_build/QSM565DWFPARL1A01_BP01.001_Linux6.6.38_V01/
```

## Notes

- Staged selectively: only the snapctl rename files under `boards/quectel-pi-h1/rootfs/`, `boards/quectel-pi-h1/board.env` (VENDOR_VER 23->24), and the task logs (`23-commit.md`, `24-snapctl-rename.md`, `25-snapctl-board-verify.md`, `board-run3/` including serial/qdl logs added with `git add -f` to override `.gitignore` `*.log`).
- Excluded (left as-is in worktree): LED files, DTS, `quectel-wifi-country`, `sources/atcid/*`, other `log/` directories, `out/`, `quectel_build/`.
- This `26-commit.md` is written after the commit and therefore is an untracked log record (same convention as `23-commit.md` in the prior run).
