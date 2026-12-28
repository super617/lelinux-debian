---
name: ramdump-parse
description: >-
  Collect and parse Qualcomm QCS6490 crash ramdumps on Quectel Pi H1: qdl
  ramdump from the 05c6:900e QUSB_BULK crash device (do not power cycle), the
  linux-ramdump-parser-v2 wrapper, KASLR kimage_voffset banner failures,
  dmesg parser exceptions, and SBL1/PMIC reset reasons (OCP, LDO17, PSHOLD,
  Warm Reset). Use when asked to "collect ramdump", "qdl ramdump", "parse
  ramdump", "kernel panic dump", "ramparse.sh", "Could not get the Linux
  version", "OCP Occured", "LDO: 17", or "SBL1 reset log". Not for flashing
  images or entering EDL (see flash).
---

# ramdump-parse: Qualcomm QCS6490 crash dumps

This skill covers collecting a crash dump from a QCS6490 board in crash mode
with `qdl`, extracting panic/dmesg and task state with
`tools/linux-ramdump-parser-v2`, and reading SBL1/PMIC reset evidence from DDR.
It does not cover flashing (`skills/flash/SKILL.md`).

## 1. Collect the dump: do not power cycle first

After a panic/watchdog reset the board enumerates as Qualcomm crash dump:

- USB ID `05c6:900e`, QUSB_BULK (crash dump mode), not EDL `05c6:9008`.
- `qdl list` detects the device, e.g. serial `<serial>` with PID `0x900e`.
- **Do not power cycle, reset, or unplug the board before running `qdl
  ramdump`.** The dump lives in RAM until collected; a reset loses it.
- Lesson (2026-12-28): a `900e` dump was lost because the board was power
  cycled before collection. The loss is confirmed; the contents were never
  parsed (unverified).

```bash
qdl list
# expect: 05c6:900e (QUSB_BULK), serial <serial>, PID 0x900e

mkdir -p /tmp/ramdump_$(date +%Y%m%d)
qdl ramdump -o /tmp/ramdump_$(date +%Y%m%d)
# log: Collecting crash dump from device (PID 0x900e, serial: <serial>)
#      DDRCS0_0.BIN dumped successfully ...
```

`qdl ramdump` accepts an optional comma-separated segment filter:

```bash
# Fast PMIC/PON check: skip the multi-GB DDR segments.
qdl ramdump -o /tmp/ramdump_pmic PMIC_PON.BIN,RST_STAT.BIN,sbl_pmic_dump.bin

# Need the SBL1/PMIC log that is resident in DDR: include DDRCS0_0.BIN.
qdl ramdump -o /tmp/ramdump_ddr0 DDRCS0_0.BIN

# Full parse needs all four DDR segments (DDRCS0_0/0_1/1_0/1_1) plus metadata.
qdl ramdump -o /tmp/ramdump_full
```

`qdl ramdump` writes one file per offered segment. A complete dump directory
(46 segments, ~8.0 GiB for 8 GiB DDR) contains at least:

| Segment | Contents / use |
|---|---|
| `DDRCS0_0.BIN`, `DDRCS0_1.BIN`, `DDRCS1_0.BIN`, `DDRCS1_1.BIN` | 2 GiB each; physical base from `dump_info.txt` / `load.cmm` (0x80000000, 0x100000000, 0x180000000, 0x200000000) |
| `load.cmm` | Trace32 address map for the DDR segments |
| `OCIMEM.BIN`, `PIMEM.BIN`, `CODERAM.BIN`, `DATARAM.BIN`, `MSGRAM*.BIN` | internal RAM, TZ/AOP/modem logs and firmware data |
| `PMIC_PON.BIN` | raw PON status (8 bytes; 0x80791000) |
| `RST_STAT.BIN` | raw reset status (4 bytes; 0x80791198) |
| `PMON_HIS.BIN` | raw PON history (400 bytes in one capture, all zero) |
| `sbl_pmic_dump.bin` | SBL1 PMIC dump (512 KiB opaque structure; no parser in this SDK) |
| `dump_info.txt` | segment address map used by the parser |
| `qdl.log` | one `dumped successfully` line per segment |

The segment filter names are glob patterns matched against segment names;
verify the file list after a filtered collection before assuming a segment is
present. (Filtered runs were not re-tested on hardware while writing this
skill; the syntax above comes from `qdl ramdump --help`.)

## 2. Check prerequisites

```bash
python3 -c 'import elftools, func_timeout'   # install: pip3 install --user pyelftools func_timeout
gdb-multiarch -batch -ex 'set architecture aarch64' >/dev/null && echo OK
command -v aarch64-linux-gnu-nm aarch64-linux-gnu-objdump
ls out/<board>/kernel/obj/vmlinux            # unstripped, with debug symbols
```

- The `vmlinux` must come from the exact kernel build that produced the dump;
  a version mismatch gives unsymbolized stacks and banner errors.
- QCS6490 board definition is in
  `tools/linux-ramdump-parser-v2/extensions/board_def.py` (socid 475,
  `--force-hardware 6490`). Without it the parser fails with
  `bogus hardware id: 6490`.
- Host `gdb` supporting only x86 misreports `sizeof(void*) = 4`; use
  `gdb-multiarch`. `ramdump.py` has an arm64 `sizeof()` fallback, but
  `gdb-multiarch` is the reliable setup.

## 3. Parse with the wrapper

```bash
tools/ramparse.sh <dump-dir> [vmlinux]
# vmlinux defaults to <dump-dir>/vmlinux, then out/*/kernel/obj/vmlinux
```

The wrapper probes gdb/nm/objdump, regenerates
`tools/linux-ramdump-parser-v2/local_settings.py`, and runs
`ramparse.py --auto-dump <dump> --vmlinux <vmlinux> --64-bit
--force-hardware 6490 --outdir <dump>/parsed_output`. Manual invocation is
also possible with `--gdb-path`, `--nm-path`, and `--objdump-path`.

Outputs in `<dump-dir>/parsed_output/`:

| File | Contents |
|---|---|
| `dmesg_TZ.txt` | Kernel dmesg at panic when the dmesg parser succeeds |
| `tasks.txt`, `tasks_highlight.txt` | Task stacks with symbols |
| `taskdump.txt` | Task dump |
| `watchdog*`, `runqueue*`, `irqstate*` | Watchdog, runqueue, IRQ state |
| `pstore*`, `vmstats.txt`, `kconfig.txt` | Pstore, memory stats, config |

Use one output directory; do not leave `parsed_test1`, `parsed_test2`, and
`parsed_output` siblings when retrying.

## 4. KASLR pitfall: `--kimage-voffset`

Symptom on QPST/Trace32 whole-DDR dumps with KASLR enabled:

```
!!! Could not get the Linux version!
!!! Your vmlinux is probably wrong for these dumps
```

The vmlinux can still be correct; the kernel image was relocated in DDR and
automatic detection fails. Derive `kimage_voffset` manually:

```bash
# 1. linux_banner virtual address from the matching vmlinux
aarch64-linux-gnu-nm vmlinux | grep -E ' D linux_banner$'
# e.g. ffffffc0814f1f38 D linux_banner

# 2. Physical address of "Linux version" in the DDR segment:
#    segment physical base (dump_info.txt / file naming) + file offset
grep -abo 'Linux version' DDRCS1_1.BIN
# e.g. offset 0x7c2f1f38, segment base 0x200000000 -> 0x27c2f1f38

# 3. kimage_voffset = VA - phys
python3 -c 'print(hex(0xffffffc0814f1f38 - 0x27c2f1f38))'
# 0xffffffbe05200000

# 4. Rerun with the environment variable
KIMAGE_VOFFSET=0xffffffbe05200000 tools/ramparse.sh <dump-dir> <vmlinux>
```

Verification: `grep -E 'Linux (Banner|banner)' parsed_output/dmesg_TZ.txt`
must show three matching banners (vmlinux, dump, initial). If any is empty
or differs, the offset is wrong. A wrong `--kaslr-offset` or forced
`--phys-offset` fails the same banner check.

## 5. When the dmesg parser fails

Symptom in `dmesg_TZ.txt`:

```
!!! Exception while running Dmesg
  ... dmesglib.py ... extract_lockless_dmesg
TypeError: unsupported operand type(s) for >>: 'NoneType' and 'int'
```

Then `CheckForPanic` reporting "No kernel panic detected" is **not
trustworthy**: the dmesg extraction failed, not the kernel. Check whether
`begin Dmesg` ends normally or is followed by `!!! Exception while running
Dmesg`. Recover the panic block directly from DDR:

```bash
for f in DDRCS0_0 DDRCS0_1 DDRCS1_0 DDRCS1_1; do
  echo "--- $f ---"
  grep -aboE 'Kernel panic - not syncing|Oops:|Internal error:|Call trace:|pstate: |pc : |LR : |Unable to handle' \
    "$DUMP/$f.BIN" 2>/dev/null | head -10
done

# Extract +/-32 KiB around the panic offset and keep printable lines
OFF=<offset of "Kernel panic - not syncing">
dd if="$DUMP/DDRCS0_0.BIN" bs=1 skip=$((OFF - 32768)) count=65536 2>/dev/null \
  | strings -n 5 > /tmp/oops_ctx.txt
```

A real panic block has `Kernel panic - not syncing:` plus `Oops:`/register
dump (`CPU: N PID: ... Comm: ...`, `Hardware name:`, `pstate:`, `pc :`,
`LR :`, `xN:`) and a symbolized `Call trace:`. Isolated `Oops:`/`BUG:`/
`Internal error` strings inside libgcrypt/Qt/user-space text with no
registers or call trace are false positives.

## 6. SBL1/PMIC reset evidence: OCP vs PSHOLD

Reset/watchdog symptoms in the kernel (watchdog bite, scandump, stuck
swapper) are often secondary. The root cause is frequently in the PBL/SBL1
log left in `DDRCS0_0.BIN`. Search it for:

```bash
grep -aboE 'SBL1, Start|Format: Log Type|PM: Reset by|OCP Occured|OCP Occurred|LDO:' \
  "$DUMP/DDRCS0_0.BIN" | head
```

Or use the bounded helper:

```bash
python3 tools/ramdump_pmic_check.py <dump-dir>   # scans DDRCS*.BIN, read-only
python3 tools/ramdump_pmic_check.py DDRCS0_0.BIN --max-unique 8
```

Key lines and meaning:

| Log line | Meaning |
|---|---|
| `PM: Reset by AMBERJACK OCP` | Hardware reset caused by PMIC over-current protection |
| `PM: OCP Occured: PMIC: 1; LDO: 17` | Main PMIC, LDO17 rail over-current (root cause) |
| `PM: OCP-ed_PMIC: 0xN` | Which PMIC hit OCP |
| `PM: Reset by PSHOLD` | Software warm reset request; **not OCP by itself** |
| `PM: Reset Type: Warm Reset` | Warm reset; read with the warm reset count |
| `PM: Warm reset count:0xN` | Read from small to large; `0x1` is the first reset |
| `PM: Reset by <PON reason>` | Power-on reset reason |

Decision rule: only `Reset by ... OCP` plus `OCP Occured: PMIC: X; LDO: Y`
identifies a PMIC/LDO over-current root cause. `PM: Reset by PSHOLD` and
`Warm Reset` are not OCP; if those are the only lines present, the reset
cause is not established by SBL1. When LDO17 is confirmed, look up what
LDO17 supplies in the board DTS/schematic and check that load for a short.

On the QCS6490 Quectel Pi H1, PM7325 `LDO17` is `vreg_l17b_1p7` (1.7 V);
the DTS loads are WCD9370 `vdd-buck` and the LT9611 1.2 V rail. The 1.7 SDK
five-dump OCP evidence records `RST_STAT=0x42`, `PMIC_PON=0x10400185`,
and the three SBL1 lines above; that association is from the 1.7 SDK logs,
not re-observed in this SDK's dumps.

Measured state of existing local dumps (read-only scans):

- `/tmp/ramdump_20261225/DDRCS0_0.BIN`: SBL1 log present (`SBL1, Start`,
  `Format: Log Type`), reset lines are only `PM: Reset by PSHOLD`,
  `PM: Reset Type: Warm Reset`, and warm reset counts 0x1..0x3. No
  `OCP Occured` / `LDO: 17` matches.
- `out/ramdump-<serial>-2026-12-18/segments/`: the same PSHOLD/Warm Reset result was
  observed during the earlier scan; no OCP/LDO17 strings were found. Raw
  `RST_STAT.BIN` = `02 02 00 00`, `PMIC_PON.BIN` = `85 10 40 10 80 00 40 00`,
  `PMON_HIS.BIN` all zero; these byte formats are recorded but not decoded
  (unverified).
- The 2026-12-28 `900e` dump was lost to a power cycle before collection, so
  no LDO17/OCP claim can be made from it.

Unverified in this SDK: CLIs that decode `PMIC_PON.BIN`, `RST_STAT.BIN`,
`PMON_HIS.BIN` or `sbl_pmic_dump.bin` into named fields, and an OCP/LDO17
reproduction on the current Debian image.

## 7. Pitfalls

| Symptom | Cause and fix |
|---|---|
| `bogus hardware id: 6490` | `extensions/board_def.py` not loaded; check it exists and imports `boards` |
| `The SMEM didn't match anything` | Pass `--force-hardware 6490` (wrapper default) |
| `Could not get the Linux version` | KASLR dump; set `KIMAGE_VOFFSET` as in section 4 |
| `TypeError: ... 'NoneType' and 'int'` in dmesg | Host gdb lacks aarch64 (`sizeof(void*)==4`), or fallback bug; install `gdb-multiarch` and use section 5 to read DDR directly |
| `No module named 'elftools'` / `local_settings` | Install `pyelftools func_timeout`; run `tools/ramparse.sh` once to generate `local_settings.py` |
| workqueue parser `TypeError: 'NoneType' object is not iterable` | Upstream parser bug; other parsers still complete |
| Stack shows raw hex addresses | `vmlinux` does not match the dump kernel |

## Acceptance checks

| Command | Expected |
|---|---|
| `qdl list` while in crash mode | `05c6:900e`, `PID 0x900e`, serial shown |
| `tools/ramparse.sh <dump> <vmlinux>` | `parsed_output/` populated; `dmesg_TZ.txt` has `begin Dmesg` and matching banners |
| `python3 tools/ramdump_pmic_check.py <dump>` | Prints SBL1/reset/OCP/LDO matches and `PMIC OCP evidence: FOUND/NOT FOUND` |
| `grep -abo 'Kernel panic - not syncing' DDRCS*.BIN` | Offset found when panic occurred |
