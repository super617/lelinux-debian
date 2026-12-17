QCA9377 (QCA1023, FC900E) SDIO Wi-Fi -- driver, firmware, DTS
================================================================
Contract: PLAN.md in this directory.

STATUS 2026-12-17 18:47 (Phase 1 done, image built, Phase 2 flash pending)
-------------------------------------------------------------------------------
Phase 1 (tree, conf, firmware, DTS) is complete and was re-verified in this
session; hardware behaviour is in exp.txt (wbt's efi-only experiments). The
full image build (log build2.log) finished rc=0 at 18:46 and its artifacts were
checked without flashing the board:
  linux-image/headers ...-9quecpih1; DTB inside has mmc@7c4000 status="ok",
  rails always-on, sdc1 states with vendor bias/drive, wifi-pwrseq reset tlmm84
  UKI .dtb section (first 154,660 B) == kernel-deb DTB
  rootfs.tar: usr/lib/modules/*/updates/wlan.ko (135,325,016 B), etc/modprobe.d/
  qcacld.conf (blacklist ath10k_sdio), the 5 firmware .bin + wlan/qcom_cfg.ini;
  no modules-load.d/wlan.conf (KMOD_AUTOLOAD=no), udev modalias matches
  sdio:c*v0271d0701* (50 aliases)
  flash: efi.img 512M, system-small.img 8.0G, rawprogram0.xml (efi + system)
Phase 2 (EDL flash + on-board checks) waits for the lead's GO BUILD.

  trimmed source tree  587 files, 99 dirs, 27,543,143 bytes
  reference (1.7 drop + the 2 recipe patches)
                       641 files, 30,443,245 bytes
  55 files removed, 1 added (ADAPTATIONS.md), 51 modified
  port to 7.2 on the 51 modified files: +209 / -154 lines
  full diff incl. removals: +334 / -74,597 lines

  build (real channel) tools/build-kmods.sh quectel-pi-h1 qcacld, rc=0 18:39
    wlan.ko 7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64
    sha256 f0821484724e80b82e811b132494b8ce9c1445b76f68c4d40c1b54aed88799b3
    == the wlan.ko in the kmod deb
    deb  out/quectel-pi-h1/local-repo/
         quectel-pi-h1-kmod-wlan_7.2.0-qcom-next-20260826-9quecpih1_arm64.deb
    Depends: linux-image-7.2.0-qcom-next-20260826 (= 7.2.0-qcom-next-20260826-9quecpih1)
    modinfo aliases: sdio:c*v0271d0001* etc.; no in-tree module is named wlan
  kmods/qcacld.conf    KMOD_SRC/MAKE_ARGS/ENABLED=yes, KMOD_AUTOLOAD=no (udev
                       loads wlan on the SDIO modalias; autoload stalled
                       systemd-modules-load ~140 s with no device)
  modprobe blacklist   boards/<board>/rootfs/etc/modprobe.d/qcacld.conf
                       (blacklist ath10k_sdio, shipped in the vendor deb)
  firmware (vendor)    bdwlan30/qwlan30/utf30/otp30/eeprom_*.bin via
                       FIRMWARE_FILES + rootfs/usr/lib/firmware/wlan/qcom_cfg.ini
  DTS                  rails always-on, sdc1 bias/drive-strength, &sdhc_1
                       status = "ok" (the UEFI DT fixup rewrites "okay"),
                       mmc-pwrseq on tlmm84 -- see exp.txt B1c/B2
  on hardware (exp.txt) BT controller up (QCA SOC 0x23 ROM 0x0302, patch/nvm
                       loaded), SDIO 0271:0701, wlan0, iw scan 64 BSS
  NOT yet verified on the board: the built image has been only checked
                       statically; flash + boot checks are Phase 2.

Details of the port below; the earlier line "Nothing here was tested on
hardware yet" applied only to the first host-side pass.

1. sched_setscheduler -> 7.2 helpers
-----------------------------------
7.2 no longer exports sched_setscheduler(); the module failed at modpost with
  ERROR: modpost: "sched_setscheduler" [wlan.ko] undefined!
Only the sched_set_fifo* family is EXPORT_SYMBOL_GPL (verified in
out/quectel-pi-h1/kernel/obj/Module.symvers: sched_set_fifo, sched_set_fifo_low,
sched_set_normal). The driver is MODULE_LICENSE("Dual BSD/GPL"), so GPL-only
symbols are fine.

  wlan_hdd_main.c, vos_sched.c, hif.c (async task),
  hif_sdio_dev.c (rx completion)          already sched_set_fifo (previous run)
  hif.c hif_start_tx_completion_thread    sched_setscheduler(SCHED_FIFO, 99)
                                          -> sched_set_fifo      (was prio 99)
  hif_oob.c hif_oob_claim_irq             sched_setscheduler(SCHED_FIFO, 1)
                                          -> sched_set_fifo_low  (was prio 1)
hif_oob.c is not compiled in this configuration (see §2), the fix there is
moot but was kept correct so the file is not a trap if OOB is enabled later.

2. Trim of kmods/src/qcacld
---------------------------
Method: full `make modules` in out/quectel-pi-h1/kmod-build/qcacld, then the
needed set was taken from every .cmd dep file (source_ + deps_, relative and
absolute entries both resolved); the set was intersected with the tracked tree,
Kbuild/Makefile/Android.mk/Kconfig kept unconditionally, everything else
deleted. A full copy of the pre-trim tree is at /tmp/qcacld-full-backup
(30 MB, not reproducible after this session -- re-copy from
1.7-QuecPi-QCLinux-BL01/.../host/AIO/drivers/qcacld-new if ever needed).

  before  637 files, 103 dirs, 29,127,429 bytes
  after   586 files,  99 dirs, 27,535,984 bytes
  deleted  51 files (16 .c, 34 headers/docs, 3 firmware_bin blobs, 1 .cmm)
           1.58 MB of text

Deleted .c: wlan_hdd_ipa.c, wlan_hdd_main_module.c, wlan_hdd_tsf.c,
adf_os_mem_pvt.c, HIF/PCIe/* (5), HIF/USB/* (5), hif_oob.c,
wlan_qct_wma_legacy.c, vos_memory_prealloc.c.
Deleted firmware_bin/{WCNSS_cfg.dat,WCNSS_qcom_cfg.ini,WCNSS_qcom_cfg.usb.ini}:
nothing in Kbuild or in the compiled sources references them (the board's
qcom_cfg.ini comes from the vendor deb instead, see §3).
The trimmed tree was rebuilt from scratch (build dir removed first) and links.

Key point that cost one wrong trim: the `source_` dep records inside
.*.o.cmd are RELATIVE paths while the header deps are absolute. Parsing only
absolute entries deletes every .c and make then fails with
"No rule to make target 'CORE/.../foo.o'".

3. Build channel and artifacts
------------------------------
tools/build-kmods.sh quectel-pi-h1 qcacld   (real channel, unchanged)
  wlan.ko: 7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64
  artifact: out/quectel-pi-h1/local-repo/
            quectel-pi-h1-kmod-wlan_7.2.0-qcom-next-20260826-8quecpih1_arm64.deb
            24,419,604 bytes
  dpkg-deb -c: root/root, ./lib/modules/7.2.0-qcom-next-20260826/updates/wlan.ko
               and ./etc/modules-load.d/wlan.conf
  sha256 of the wlan.ko extracted from the deb == the build output (cmp clean).

vermagic carries no BOARD_KERNEL_REV on purpose: KVER is
LINUX_VERSION + KERNEL_LOCALVERSION (tools/lib.sh), BOARD_KERNEL_REV only goes
into the deb revision (KDEBVER). The deb Depends on linux-image-$KVER = $KDEBVER.

Caveat: a second `tools/build-kmods.sh quectel-pi-h1 qcacld` (not started from
this session, /tmp/kmodbuild2.log) ran concurrently at 16:27 on the same
$OUT/kmod-deb/quectel-pi-h1-kmod-wlan stage dir, which made dpkg-deb's tar
report "file changed as we read it" and fail. The deb was rebuilt afterwards
with nothing else running; the numbers above are from that clean run.

4. Firmware (vendor deb)
------------------------
Already in the tree when this session picked up; verified, not re-added:
  boards/quectel-pi-h1/firmware/{bdwlan30,otp30,qwlan30,utf30,eeprom_*.bin}
  boards/quectel-pi-h1/rootfs/usr/lib/firmware/wlan/qcom_cfg.ini
  board.env FIRMWARE_FILES lists all five blobs (they land flat in
  /usr/lib/firmware via tools/build-vendor-debs.sh)
  md5 of every blob == the 1.7 load_meta source:
    8e15536c230e19ce84b675dc734e3a89 bdwlan30.bin   (bdf/FC900EABMD/)
    18a2a06e87454f57815d23a931913b5f otp30.bin
    d9b7b88bc40d01b6cd93fdf7e28ec073 qwlan30.bin
    e23d5613bbeab8291f29ff150a209a19 utf30.bin
    f2d6bafcf1b52299bfc7a9d245817706 eeprom_qca9377_1p1_WB396_olpc.bin
    bb7c7f090ceed1baf7f3fe94ce6d9a2e qcom_cfg.ini
  tools/build-vendor-debs.sh quectel-pi-h1 -> dpkg-deb -c shows, root/root:
    ./usr/lib/firmware/{bdwlan30,otp30,qwlan30,utf30,eeprom_*.bin}
    ./usr/lib/firmware/wlan/qcom_cfg.ini
  qcom_cfg.ini cannot go through FIRMWARE_FILES (it flattens to the basename),
  hence boards/<board>/rootfs/usr/lib/firmware/wlan/ -- still inside the deb,
  no manual copy into the rootfs.

5. DTS
------
The wifi power hunk was already in boards/quectel-pi-h1/dts/
qcs6490-quectel-pi-h1.dts (previous run); it coexists with teammate
bt's wcn6750/uart7 hunk, nothing of theirs was touched. Verified by compiling
the DTS with cpp + dtc against out/quectel-pi-h1/kernel/src (warnings only,
no errors), then reading the blob back with fdtget:

  /wifi-pwrseq             compatible = mmc-pwrseq-simple
                           reset-gpios = <84 GPIO_ACTIVE_LOW>      (84 1)
  /wifi-3v3-vreg           regulator-name wifi_3v3_vreg, gpio 132
  /wifi-1v8-vreg           regulator-name wifi_1v8_vreg, gpio 130
  /soc@0/mmc@7c4000 (sdhc_1) status okay, bus-width 4, non-removable, no-sd,
                           no-mmc, cap-sdio-irq, keep-power-in-suspend,
                           vmmc = wifi-3v3-vreg, vqmmc = wifi-1v8-vreg,
                           mmc-pwrseq = wifi-pwrseq, supports-cqe deleted

Design notes kept from PLAN.md: `gpios` (plural) is the property 7.2's
regulator-fixed actually acquires (skills/display 0.1); no sdhci-msm change,
the vendor's gpio84 poke in probe (d997c87722) is deliberately not copied;
CHIP_EN is raised by mmc-pwrseq-simple at power-up.

Still unverified (needs the board): whether the driver probes, which SDIO
vendor/device id the module reports, whether ath10k_sdio grabs the device
first (blacklist through the kmod deb only if it does), firmware download,
wlan0, iw scan.
