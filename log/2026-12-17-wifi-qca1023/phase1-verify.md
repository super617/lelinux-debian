# Phase 1 verification — driver, conf, firmware, DTS (host side only)

Everything below was re-run on 2026-12-17 ~17:27 from the tracked tree; nothing
was built into an image and nothing touched the board. The driver tree and the
descriptor were already in the working tree when this run started (file times
16:0x), so this is an independent re-verification, not a rewrite.

## 1. Trimmed source tree — size and diff summary

```
vendor drop + the 2 recipe patches   641 files, 103 dirs, 30,443,245 bytes
boards/quectel-pi-h1/kmods/src/qcacld 586 files,  99 dirs, 27,535,984 bytes
removed                               55 files (16 .c, 28 .h, 4 .orig,
                                      2 .ini, 1 .dat, 1 .txt, 1 .frms,
                                      1 .cmm, 1 dep-list)
7.2 port on the remaining files       51 files changed, +212 / -156 lines
0 files added, no .o/.ko/.cmd/.rej/.orig left behind
```

Reference tree for that diff (recipe patch order as in the 1.7 .bb):

```bash
cp -a <1.7 files>/WiFi /tmp/qca-ref/WiFi && cd /tmp/qca-ref
patch -p1 < <1.7 files>/0001_fc2x-driver-kernel-6.6.patch
patch -p1 < <1.7 files>/0001-add-support-shadow-dev-addr-feature.patch
diff -ruN /tmp/qca-ref/WiFi/cnss_host_LEA/chss_proc/host/AIO/drivers/qcacld-new \
     boards/quectel-pi-h1/kmods/src/qcacld
```

What the port does, measured as changed sites in that diff. The 51 modified
files carry -154 / +209 lines; the remaining deletions in the full diffstat
(212 insertions, 84,892 deletions over 106 entries) are the trimmed files:

| 7.2 change | Sites |
|---|---|
| `sched_setscheduler()` unexported -> `sched_set_fifo*()` | 5 |
| `from_timer` -> `timer_container_of` (16), `del_timer*` -> `timer_delete*` (6), `hrtimer_init` -> `hrtimer_setup` (1) | 23 |
| `strlcpy`/`nla_strlcpy` -> `strscpy`/`nla_strscpy` | 30 |
| cfg80211 ops take `struct wireless_dev *` (22 signatures), `cfg80211_new_sta/del_sta` -> `dev->ieee80211_ptr` | 31 |
| `cfg80211_mgmt_tx*` trailing `const u8 *rx_addr` (3), `IEEE80211_MIN_ACTION_SIZE(code)`, `txq_trans_update(dev,txq)`, `scan_req->notified` gone, `WIPHY_FLAG_SUPPORTS_5_10_MHZ` gone | 8 |
| headers moved: `<linux/stdarg.h>` (8), `<linux/ieee80211.h>` (3), `<linux/hex.h>`, `linux/` prefixes, `ipv6_defs.h` | 17 |
| WEXT not built: `wireless_send_event`/`iwe_stream_add_*` no-ops behind `#ifndef CONFIG_WEXT_CORE`, WEXT guards (3+4) | 12 |
| `const struct ctl_table *` in `proc_dointvec` -> local mutable copy (pktlog) | 6 |
| `MODULE_IMPORT_NS("...")` string, `CRYPTO_ALG_TYPE_MASK` (4), `EXTRA_CFLAGS` -> `ccflags-y` (4), sdio/devicetable headers | 12 |
| Kbuild: `all modules`, SDIO HIF only, `CONFIG_LINUX_QCMBR=y` | Makefile/Kbuild |

## 2. Build (real channel, `tools/build-kmods.sh quectel-pi-h1 qcacld`)

Log: `phase1-kmod-build.log` (17033 lines, full compile of 222 objects, 42 s
wall clock including the deb).

```
wlan.ko: 7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64
artifact: out/quectel-pi-h1/local-repo/
          quectel-pi-h1-kmod-wlan_7.2.0-qcom-next-20260826-8quecpih1_arm64.deb
          24,419,604 bytes
sha256 wlan.ko in the build dir == wlan.ko extracted from the deb:
  f0821484724e80b82e811b132494b8ce9c1445b76f68c4d40c1b54aed88799b3
```

`dpkg-deb -I`: `Depends: linux-image-7.2.0-qcom-next-20260826
(= 7.2.0-qcom-next-20260826-8quecpih1)`.
`dpkg-deb -c`: `root/root` only,
`./lib/modules/7.2.0-qcom-next-20260826/updates/wlan.ko` (135,325,016 bytes,
unstripped so BTF matches) and `./etc/modules-load.d/wlan.conf`.

## 3. Module-name collision / device grab

No in-tree module is named `wlan` in 7.2 and nothing in the tree registers the
QCA9377 SDIO id except this driver, but `ath10k_sdio` claims `0271:0701` as
well, so the vendor deb ships `etc/modprobe.d/qcacld.conf` with
`blacklist ath10k_sdio` (through the deb, not by hand).

## 4. Firmware (vendor deb `quectel-pi-h1-vendor`, VENDOR_VER=2)

md5 of every blob equals the 1.7 `load_meta` source:

```
8e15536c230e19ce84b675dc734e3a89  bdwlan30.bin   (bdf/FC900EABMD/)
18a2a06e87454f57815d23a931913b5f  otp30.bin
d9b7b88bc40d01b6cd93fdf7e28ec073  qwlan30.bin
e23d5613bbeab8291f29ff150a209a19  utf30.bin
f2d6bafcf1b52299bfc7a9d245817706  eeprom_qca9377_1p1_WB396_olpc.bin
bb7c7f090ceed1baf7f3fe94ce6d9a2e  wlan/qcom_cfg.ini
```

`dpkg-deb -c` of the built vendor deb: `./usr/lib/firmware/{bdwlan30,qwlan30,
utf30,otp30,eeprom_qca9377_1p1_WB396_olpc}.bin` and
`./usr/lib/firmware/wlan/qcom_cfg.ini`, all `root/root`. The names match what
`ol_fw.c` requests (`qwlan30.bin` … for FW_3_0) and
`WLAN_INI_FILE = "wlan/qcom_cfg.ini"` for the non-MSM_PLATFORM build.
`qcom_cfg.ini` cannot go through `FIRMWARE_FILES` (that flattens to the base
name), hence `boards/quectel-pi-h1/rootfs/usr/lib/firmware/wlan/` — still
inside the deb.

## 5. DTS — checked as text only

Node addresses and GPIOs are taken from the 1.7 `qcs6490-idp-pi.dts`
(lines 1380-1420): 3V3 = tlmm132, 1V8 = tlmm130, CHIP_EN = tlmm84, rails via
`gpios` (the property 7.2's `regulator-fixed` actually acquires), CHIP_EN
released by `mmc-pwrseq-simple`. `&sdhc_1` is `okay`/4-bit/non-removable/
`no-sd`/`no-mmc`/`cap-sdio-irq`/`keep-power-in-suspend`,
`/delete-property/ supports-cqe`, and no `sdhci-msm` change exists.

Not verified here: the compiled DTB and anything at runtime. At the time of
writing the file also carries a later experiment (`regulator-always-on;
regulator-boot-on;` on both rails, "Exp A") added by another session at
17:27 — that is not part of this verification.

## 6. What is still unverified

- On hardware, by this run: n/a, nothing was flashed.
- Earlier boot evidence in this directory (`boot1-dmesg.txt`,
  `boot1-dt-status.txt`) shows the module loading (`wlan: loading driver
  v4.5.25.62`, `ath_hif_sdio: HIF (Atheros/multi-bss)`) and then
  `hdd_hif_register_driver: hif registration timedout`, with the running DT
  reporting `/soc@0/mmc@7c4000 status = "disabled"` while the shipped DTB says
  `okay`. So Phase 2 is blocked on why the running DT disables `sdhc_1`, not on
  the driver build.
