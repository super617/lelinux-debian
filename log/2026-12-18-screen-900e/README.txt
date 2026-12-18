# 900e ramdump analysis, board 44AFA12F (task #36)

Read-only offline analysis of `out/ramdump-44afa12f-2026-12-18/` after an
efi+system flash and failed boot. No device access, reset, flash or build was
performed.

## Capture inventory (complete)

- `qdl.rc` = 0; `qdl.log` reports 46/46 segments dumped successfully.
- `segments/` has exactly those 46 files (1:1, no missing/extra), 8.01 GiB total.
- DDR is complete: 4 x 2 GiB (`DDRCS0_0`, `DDRCS0_1`, `DDRCS1_0`, `DDRCS1_1`)
  mapped by `load.cmm` to physical 0x80000000, 0x100000000, 0x180000000,
  0x200000000 = full 8 GiB RAM. Small register/internal segments are present,
  including `load.cmm` itself.

## Actual fault found (UEFI DXE, before Linux)

A failed-boot SBL1+UEFI log is preserved in `DDRCS0_0.BIN`:
- base offset `0x884008` (phys 0x80884008), `Format: Log Type` start; panic line
  offset `0x8885ad` (phys 0x808885ad).
- SBL1 build `16:23:03 Nov 17 2026`; its reset line is `PM: Reset by PSHOLD` /
  `PM: Reset Type: Hard Reset` (same as normal reboot/qdl reset in the 2026-12-17
  captures).
- It reaches `UEFI Start`, `DisplayDxe: Resolution 1080x2408 (1 intf)`,
  `POST Time [3962] OS Loader`, loads the OS image, then logs:
  - `data fault: @ 4FDBEFD PC at 0x9ECCF22C, FAR 0x1D3E02000, iss 0x7`
  - `ESR 0x96000007: ec 0x25, il 0x2000000, iss 0x7` (data abort same EL,
    translation fault level 3, read)
  - `MMU Fault, Table walk for : 0x1D3E02000`, TTBR0 `0xA002C000`
  - L3 table walk address physical `0x9CAB3000` contains DTB property strings
    (`delay`, `vddaon-supply`, `vddasd-supply`, `vddpmu-supply`,
    `vddrfa0p8-supply`), part of an FDT at physical `0x9CA8D000` (total 156421,
    model `Quectel Pi H1`).
  - `Thread UEFI DXE @ 0x8360A718 on Core 0`
  - `panic (caller 0x9fb02c40): die`

The next boot is the 900e dump-capture boot, logged at `DDRCS0_0.BIN` offset
`0x723e40` (phys 0x80723e40): PON history shows three
`PM: Reset by PSHOLD` / `Warm Reset` entries (counts 0x3/0x2/0x1), then
`TCSR reg value 0x10` (offset 0x72563b), RamDump image load, `boot_dload_entry`
(offset 0x725739), USB `SUPER , 0x900e`, Sahara Hello, and
`PIMEM dump complete, size , 0x18000`. This is the capture boot, not a Linux
boot.
- A second copy of the failed-boot log at offset `0x200d0008` (phys
  0xa00d0008) contains only the SBL1 prefix (9,527 bytes through the RAM map),
  no UEFI/fault lines.
- Raw register blobs: `RST_STAT.BIN` bytes `02 02 00 00`,
  `PMIC_PON.BIN` bytes `85 10 40 10 80 00 40 00`, `PMON_HIS.BIN` all zero
  (recorded raw, not decoded).

## Boot-phase hypothesis

High confidence: the board failed in **UEFI DXE / OS Loader while processing
the loaded UKI image**, before kernel entry (no `Start EBS`/`Exit EBS`/`Booting
Linux` in the failed boot log).

Evidence: a current UKI PE image is mapped at physical base `0x1D1F80000`
(`linux-quectel-pi-h1.efi`, md5 `6672b1cd050f645a69074a4b2ccdb593`):
`.sbat` at `0x1D1F99000`, `.osrel` at `0x1D1F9C000`, `.cmdline` at
`0x1D1F9D000`, `.dtb` at `0x1D1F9E000` (md5
`1f2057428d9bf69dd2a8ab26641ed50e`, matches the built board DTB), `.linux`
0x1D1FC5000..0x1D2F1B200, `.initrd` 0x1D2F1C000..0x1D3EF95A9.
The faulting FAR `0x1D3E02000` lies inside that `.initrd` mapping (offset
0xEE6000 into initrd). X14/X15 hold ASCII bytes `debian.o`/`rg/suppo` matching
the UKI `.osrel` text. The page-table L3 page at 0x9CAB3000 being overwritten by
DTB string data points to UEFI page-table/memory corruption during UKI/DTB/
initrd handling. The exact module/function at PC `0x9ECCF22C` is not resolved
(it is outside the 4.2 MiB `uefi_a.img` image loaded at 0x9FB00000; vendor
symbols are absent). Confidence: high for UEFI OS-loader data abort/panic,
medium for the exact sub-step inside UKI/initrd loading.

Important baseline: `DtPlatformLoadDtbBlob qclinux_fit.img Loading Failed
status=0xE`, `Bad main_symbols in ufdt_overlay_do_fixups`, `Failed to apply
devie tree`, `ERROR: DisableDisplay disabling,Status=0` and display init lines
also appear in earlier successful boots (`log/2026-12-17-flash-crashdump/
serial-1..4.txt`). They are baseline noise, not the crash-specific cause. The
dump gives no evidence tying the failure to the attached screen.

## Linux panic / stale vs current evidence

- No Linux kernel boot or panic evidence in any segment: no `Linux version`,
  `Kernel panic`, `Unable to handle`, `Oops`, `Internal error`, `Call trace`,
  `systemd[1]`, `Reached target`, `Freeing unused kernel` strings.
- `Debian GNU/Linux` and `EFI stub` strings are contents of the currently loaded
  UKI sections (`DDRCS1_0.BIN` physical 0x1D1F80000+, .sbat/.osrel/.linux) and
  image/DTB/initrd copies around physical 0x9CA8..., not Linux boot logs or
  panic evidence.
- OCIMEM contains a normal TZ log (`TZ.XF.5.29.1-00146-KODIAKAAAAANAAZT-1`,
  `qcom.tz.uefisecapp` entries) with no fault/panic/reset markers; AOP/DATARAM/
  CODERAM strings are image version data. `SError`/`WATCHDOG`/`ASSERT` hits in
  PIMEM/CD_BTDDR are static firmware exception/watchdog strings, not runtime
  events. DCC_SRAM is undecoded binary trace with no ASCII fault strings.

## Still unverified

- Exact UEFI DXE module/function for PC 0x9ECCF22C needs vendor XBL/UEFI symbols
  or debug build not present in this tree.
- Whether the UEFI fault is deterministic or allocation/layout-dependent, and
  whether screen attachment or the new UKI size/DTB triggered the overlap, was
  not tested (offline read-only analysis only).
