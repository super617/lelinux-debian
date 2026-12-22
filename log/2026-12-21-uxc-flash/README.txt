UXC carrier flash and boot check, 2026-12-21

Scope
-----
User connected a UXC board in 9008 EDL. The only QDL-visible device was
05c6:9008 with QUSB_BULK serial EBAF82C6. The unrelated Rockchip RK3399 adb
device (220101000289 / MushiPad_Pro) was not used as a QDL target. No other
board was touched; the image artifacts are the existing out/quectel-pi-h1
build from 2026-12-21 10:09 (kernel 17quecpih1 / vendor 11).

Flash sequence
--------------
1. Dry run with qdl 2.7-44-ga00d81b (`qdl -n -s ufs -S EBAF82C6 ...`) passed.
2. First real flash was interrupted by the host/session after `efi` wrote;
   `system` did not complete. A retry against the stale Firehose session
   returned `failed to detect firehose programmer` (flash-retry.log).
   The board was power-cycled into fresh 9008 EDL as required by the flash
   skill; no blind retry against the stale session was repeated.
3. Clean flash with:
   `qdl -s ufs -S EBAF82C6 -i . prog_firehose_Qcm6490_ddr.elf rawprogram0.xml`
   wrote efi and system successfully; FLASH_CLEAN_RC=0. Only efi and system
   were written; GPT and the signed vendor boot chain were untouched.
   Logs: flash.log, flash-retry.log, flash-clean.log.

Board result (after reset, adb serial ebaf82c6)
----------------------------------------------
- Board: Quectel Pi H1, kernel 7.2.0-qcom-next-20260826 #17quecpih1.
- Installed: linux-image ...-17quecpih1, quectel-pi-h1-vendor
  11+7.2.0-qcom-next-20260826-17quecpih1.
- Boot ID: 78c5d16d-a081-4070-a814-f02975c0cfe6.
- I2C: 0-002b is lt9611uxc and is bound to the lt9611uxc driver; 0-0041 is
  lt9611uxd with no bound driver. Thus this is the UXC carrier.
- DRM: card0-HDMI-A-1 is connected, card0-DP-1 disconnected. Existing UXC
  display works; there is no UXC-specific display regression observed.
- Sound: `/proc/asound/cards` reports `--- no soundcards ---`; aplay says no
  soundcards. `/sys/kernel/debug/devices_deferred` contains:
  `sound snd-sc8280xp: HDMI Playback: codec dai not found`.
  dmesg ends with the same deferred-probe message.
- This is the expected failure from the current uncommitted/old DTS:
  hdmi-playback-dai-link resolves `lt9611_uxd_codec` (@41), while this board
  has UXC bound at @2b. The result is not an adaptive solution; it confirms
  that the candidate image blocks the whole local sound card on UXC. No claim
  about WCD/DMIC/HDMI audio playback is possible because no card exists.
- Raw evidence: board-state.txt, board-facts.txt.

Next
----
The UXC boot-select/adaptive HDMI DAI design has only been tested as an
isolated synthetic state-machine KUnit. It is not integrated in this flashed
image. Next implementation must make the UXC carrier bind the real UXC
hdmi-codec node (or equivalent stable mechanism) without breaking UXD/panel
and WCD/DMIC; then rebuild and retest.
