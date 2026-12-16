---
name: flash
description: >-
  Flash built firmware onto a Qualcomm QCS/QRB board with qdl over EDL, verify it
  booted, and roll back. Covers entering EDL (adb reboot, or the USB_BOOT button
  when the system cannot boot), what is and is not written (only efi/system; never
  GPT or the signed boot chain), serial bring-up, iteration cost, factory
  recovery, and a symptom-to-cause table. Use when asked to "flash the board",
  "put the image on the board", "the board does not boot", "recover the board",
  or "how do I get into EDL".
---

# flash: flashing a Qualcomm board from a Linux host

How to get the Debian firmware onto a Qualcomm QCS/QRB board over EDL/Firehose
with `qdl`, verify it booted, and roll back if it did not.

Partition names, sector offsets and the firehose programmer below are
**validated on Quectel Quectel Pi H1 (QCS6490)**; for another board, re-derive
them from its GPT and vendor partition XML (see README "Adding a board").

Verified on 2026-12-14 against real hardware.

---

## 1. Which partitions we touch, and which we never touch

The vendor boot chain (`xbl`, `uefi`, `tz`, `hyp`, `devcfg`, `aop`, `cdt`,
`dtb_a`) is **signed and vendor-specific**. We do not own it and must not
reflash it during normal development.

| Partition | Sector start (4096B) | Content | We write it? |
|---|---|---|---|
| `efi` | 6 | FAT32: our UKI at `EFI/Linux/linux-qcm6490-idp.efi` | **yes** |
| `persist` | 131078 | ext4: factory data incl. `mac_addr` | no (read by yt6801) |
| `system` | 138758 | ext4: our Debian rootfs | **yes** |
| `xbl*` / `uefi` / `tz` / `hyp` / `devcfg` / `aop` / `cdt` / `dtb_*` | — | signed vendor boot chain | **no** |
| GPT (primary/backup) | — | partition table | **no** |

Because `efi`/`system` start sectors match the vendor image exactly, we only swap
contents — **no `patch*.xml`, no GPT rewrite**. This is deliberate: the vendor
`patch0.xml` rewrites both GPT headers via `gpt_main0.bin`/`gpt_backup0.bin`,
which is an unnecessary risk.

---

## 2. Flash asset directory

`tools/make-flash-image.sh` produces:

```
out/<board>/flash/
  efi.img                512 MiB FAT32  (UKI + bootaa64.efi + loader.conf)
  system-small.img       ext4           (Debian rootfs, default 8 GiB)
  rawprogram0.xml        describes the two writes above
  prog_firehose_Qcm6490_ddr.elf
```

The XML is intentionally minimal:

```xml
<program start_sector="6" ... filename="efi.img" label="efi"/>
<program start_sector="138758" ... filename="system-small.img" label="system"/>
```

---

## 3. Enter EDL (9008)

Two ways, in order of preference.

### 3.1 From a running system (fastest)

```bash
adb shell sudo -n /sbin/reboot edl
# if /sbin/reboot is a broken 0-byte file on an old image, use the button below
```

Note: `adb shell reboot edl` may be rejected with `Too many arguments.` — invoke
`/sbin/reboot edl` through `sh -c` instead.

### 3.2 Hardware button (works when the system cannot boot)

The board has a **USB_BOOT** button (schematic net `FORCE_USB_BOOT`, `R0224`):

1. Power off.
2. Hold **USB_BOOT**.
3. Power on (or plug the USB-C data cable while holding).
4. Confirm enumeration:

```bash
lsusb | grep 05c6:9008
# 05c6:9008 Qualcomm, Inc. Gobi Wireless Modem (QDL mode)
```

`05c6:902d` (product string `quectelpi`) means the board is in **adb/device**
mode, not EDL. `05c6:9008` is the only one `qdl` accepts.

---

## 4. Flash

`qdl` is not in most distro repos and the SDK does not vendor it. Build the
pinned version once (idempotent; `FORCE=1` to rebuild, `QDL_PREFIX=~/.local` to
install without root):

```bash
./tools/get-qdl.sh      # -> qdl version v2.7-44-ga00d81b
```

The pin matters: the reported version string is upstream's `git describe`, so
`qdl --version` containing `g` + the pinned short hash is what proves you are on
the tested build. A different build usually still works (the firehose XML we emit
is minimal, `>= 2.1` suffices), but that is untested here.

```bash
cd out/<board>/flash
qdl -s ufs -i . prog_firehose_Qcm6490_ddr.elf rawprogram0.xml
```

Expected output (about 20 s for efi + 8 GiB system):

```
Flashing device (PID 0x9008, serial: 44AFA12F)
Sahara: sending prog_firehose_Qcm6490_ddr.elf (1040384 bytes)
waiting for Firehose programmer...
flashed "efi" successfully at 174762kB/s
flashed "system" successfully at 166440kB/s
```

Flags:

| Flag | Meaning |
|---|---|
| `-s ufs` | storage type (board uses UFS) |
| `-i .` | directory to resolve `filename=` entries from |

**Do not** add `arch_*_WIPE_PARTITIONS.xml` / `*_BLANK_GPT.xml` from the vendor
package — they erase GPT and `persist`.

If it fails mid-way: power-cycle the board and re-enter EDL before retrying.
Do not retry `qdl` against a hung Firehose session.

---

## 5. Watch the boot

Serial is the only reliable channel during bring-up (HDMI may be dark until the
board's display nodes are correct).

```bash
stty -F /dev/ttyUSB0 115200 raw -echo
picocom -b 115200 /dev/ttyUSB0
```

`stty` first is mandatory — the port defaults to 9600 and you will read garbage.
115200 8N1, no flow control.

Expected healthy sequence:

```
Linux version 7.2.0-qcom-next-20260826 ...
EXT4-fs (sda3): mounted filesystem ... r/w
[  OK  ] Reached target graphical.target     (gnome)  /  multi-user (console)
Debian GNU/Linux 13 debian ttyMSM0
debian login:
```

Credentials baked into our images: `root` / `debian` / `debian`.

---

## 6. Verify

```bash
adb devices                     # expect the serial
adb shell 'uname -r'            # 7.2.0-qcom-next-20260826
adb shell 'cat /etc/os-release' # Debian GNU/Linux 13 (trixie)
adb shell 'df -h /'             # should have grown to ~114G (grow-rootfs)
adb shell 'systemctl --failed'

# NIC (if yt6801 was integrated)
adb shell 'lspci -nn | grep 1f0a'   # 1f0a:6801 Motorcomm YT6801
adb shell 'ip -br addr show eth0'
adb shell 'ethtool eth0 | grep -E "Speed|Link detected"'
```

Acceptance for a usable image:

| Check | Expected |
|---|---|
| serial reaches `login:` | yes (proves initramfs + rootfs + systemd) |
| `df -h /` | ~114 GB (grow-rootfs ran) |
| `systemctl --failed` | only `qbootctl` / `tee-supplicant` |
| MAC on `eth0` | factory value `dc:2e:97:af:4e:a2`, not `02:xx` |

---

## 7. Iteration cost (why the image layout matters)

| What changed | Reflash | Time |
|---|---|---|
| DTB (inside UKI) | `efi` only | ~3 s write |
| rootfs / modules | `system` | ~60 s write for 8 GiB |
| boot chain | never (vendor signed) | — |

To reflash only the ESP:

```bash
cd out/<board>/flash
qdl -s ufs -i . prog_firehose_Qcm6490_ddr.elf efi-only.xml
# where efi-only.xml contains just the single <program ... label="efi"/> line
```

---

## 8. Rollback

### 8.1 Nothing on the board was destroyed by us

`backup/` holds dumps of `xbl_a`, `xbl_config_a`, `uefi_a`, `tz_a`, `devcfg_a`,
`aop_a`, `hyp_a`, `dtb_a`, `cdt`, `persist` plus `esp-backup.tgz`
(23 MB, the factory ESP). These were taken before the first modification.

`rollback-boot.sh` restores boot partitions + ESP over adb. It requires a
bootable system, so it does not help when the board reset-loops.

### 8.2 Full recovery from EDL

Use the vendor recovery package (contains the signed boot chain):

```bash
cd /path/to/jenkins-fw/extracted/<vendor-pkg>
qdl -s ufs -i . prog_firehose_Qcm6490_ddr.elf \
    partition_ufs/rawprogram{0,1,2,3,4,5}.xml \
    partition_ufs/patch{0,1,2,3,4,5}.xml
```

This writes all six LUNs with the vendor `patch*.xml` (**including** the GPT
patches) and restores the factory state. Verified working: 78 patches applied,
board booted the vendor 6.6 system afterwards.

Because `persist` is excluded from the wipe XMLs, factory MAC and calibration
data survive both our flashing and the vendor recovery.

---

## 9. Symptom → cause table

| Symptom | Cause |
|---|---|
| Serial shows only PBL/UEFI, no kernel line, board reset-loops | UKI built with the **x86** PE stub (`0x8664`) — see `build-SKILL.md` §5 pitfall 2 |
| Kernel panics ~12 s in with `SError`, `lpassaudiocc`/`coresight` in trace | vendor 6.6 DTB fed to a 7.2 kernel — embed a 7.2 DTB in the UKI |
| Boots to emergency mode, many `mount` failures, `systemd-remount-fs` failed | image assembled without `fakeroot` → everything owned by uid 1000 |
| Serial prints kernel logs, typing does nothing, `Cannot open access to console` | `console=` order — serial must be **last** |
| `lspci` empty, no `eth0` | `pcie0` still `disabled` in the DTB |
| `lspci` shows `1f0a:6801` but no `eth0` | `/var/persist` missing/unmounted → driver returns `-EPROBE_DEFER` forever |
| `eth0` exists but MAC is `02:xx…` | probe ran before `persist` mounted; `quectel-pi-h1-restore-mac.service` fixes it post-mount |
| `qdl` cannot see the device | board is `05c6:902d` (device mode), not `05c6:9008` (EDL) |
