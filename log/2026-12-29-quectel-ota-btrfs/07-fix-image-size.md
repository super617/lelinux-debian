# 07 — Fix btrfs image size blocker (fixfs rework)

- Date: 2026-12-31 10:07 CST
- Scope: task #9 rework; edit `tools/make-flash-image.sh` only.
- No commit, no debos full build, no flash. Original `out/quectel-pi-h1/` untouched.
- Inputs copied to `/tmp/fixfs-out/`; original file md5s unchanged:
  - `rootfs.tar`: `57f81c4a5eaad9a1187915650b5237d5`
  - `linux-quectel-pi-h1.efi`: `251c1c70c4c953950b5b4c3925de79d7`

## Result

The blocker is real and cannot be solved by `--shrink`/`-m single` alone with
host `btrfs-progs v5.16.2` on the existing 8 GiB `system` partition:

- Real `rootfs.tar` minimum with default metadata DUP: **10,348,396,544 bytes
  (9.64 GiB)** — exceeds 8 GiB (8,589,934,592 bytes).
- Real `rootfs.tar` minimum with `-m single`: **9,559,867,392 bytes (8.90 GiB)**
  — still exceeds 8 GiB; data block groups alone are 8.62 GiB.
- Therefore the script now builds with `--shrink`, checks the minimized size
  before padding, **fails fast with a clear error**, and relies on the existing
  EXIT trap to remove the oversized image. The btrfs success path was verified
  with a small synthetic rootfs: final file is exactly `SYSTEM_GIB` (8 GiB),
  `blkid` TYPE/LABEL are correct, `btrfs check --readonly` passes, and fstab
  root line is correct.

No change is needed in `tools/update-rootfs.sh` or other shared scripts for this
fix. The real fix to make the current gnome rootfs fit 8 GiB would require either
a larger `system` partition (GPT + `SYSTEM_GIB` + `rawprogram0.xml`, not done
this round) or an offline chunk-cleanup path that is not available unprivileged
with btrfs-progs 5.16.2.

## Root cause (measured + source inspection)

Host: `mkfs.btrfs, part of btrfs-progs v5.16.2`.

Inspection of btrfs-progs v5.16.2 source (`mkfs/main.c`, `mkfs/rootdir.c`,
`kernel-shared/extent-tree.c`) shows:

- `--rootdir` fills data with 1 MiB extents into 8 MiB single data chunks.
- `do_chunk_alloc()` allocates a new data chunk when used space reaches
  `0.7 * space_info->total_bytes`; it therefore keeps about 30% of the allocated
  data chunks free (`total / used ~ 1.43`).
- `--shrink` only sets the device size to the end of the last device extent and
  truncates the regular file; it does **not** remove already-allocated empty
  chunks.

For the real rootfs (`rootfs.tar` 6.3 GiB on disk, unpacked file bytes sum
6,533,637,526 = 6.085 GiB), the measured old image had 1,103 data chunks of
8 MiB = 8.617 GiB allocated, while file data blocks used were only
6,469,148,672 bytes (6.024 GiB). That 30% headroom is the size blocker.

## Experiments and measurements

### 1. Small synthetic rootfs parameter checks (not real rootfs)

Tree: one 512 MiB file plus 800 tiny files; image pre-truncated to 8 GiB;
`--rootdir ... --shrink`.

| Options | Final file size | Data | Metadata | System | Result |
|---|---:|---|---|---|---|
| default (`-m dup`) | 1,330,642,944 (1.24 GiB) | single 736 MiB | DUP 256 MiB | DUP 8 MiB | 92 data chunks of 8 MiB; 512 MiB file used only 512 MiB, 27 chunks empty |
| `-m single` | 785,383,424 (749 MiB) | single 736 MiB | single 8 MiB | single 4 MiB | same 736 MiB data chunk overhead |
| `-M` (mixed) | 776,994,816 (741 MiB) | mixed 736 MiB | — | single 4 MiB | same ~1.43x overhead |
| `-d single -m single` | 785,383,424 (749 MiB) | single 736 MiB | single 8 MiB | single 4 MiB | same |

Chunk count for the default synthetic image: 92 `DATA|single` chunks × 8 MiB =
736 MiB; actual file data extents = 512 MiB. This confirms the ~1.43x data chunk
overhead is inherent to `mkfs.btrfs --rootdir` in 5.16.2, not an image initial
size issue and not fixable by metadata profile/mixed mode.

`--shrink` on a pre-truncated file did work mechanically: on a small 64 MiB tree
with 512 MiB pre-truncate, `--shrink` produced 181 MiB file (metadata DUP 32 MiB,
data single 96 MiB), and truncating the file back to 512 MiB kept
`btrfs check --readonly` passing. So the padding step is valid; the problem is
the minimized size still exceeds 8 GiB.

### 2. Real rootfs run 1 — edited script fail-fast (real budget #1 of 4)

Command:

```bash
ROOTFS_FS=btrfs OUT=/tmp/fixfs-out tools/make-flash-image.sh quectel-pi-h1
```

Measured output:

```text
[*] building system.img (8GiB, btrfs)
...
Filesystem size:    9.64GiB
  Data:             single            8.62GiB
  Metadata:         DUP             512.00MiB
  System:           DUP               8.00MiB
[x] btrfs rootfs minimum 10348396544 bytes exceeds 8GiB partition (8589934592)
...
Exit status: 1
Elapsed (wall clock) time: 0:52.78
```

Post-run check: `/tmp/fixfs-out/flash/system-small.img` was absent (EXIT trap
removed it). `blkid`/`btrfs check`/fstab assertions were not reached because
the fail-fast happened before padding/checks — expected for this path.

### 3. Real rootfs `-m single` minimum (real budget #2 of 4)

Direct mkfs on the already-unpacked temp rootfs (not a script run), to measure
the best metadata-profile option without touching the original OUT:

```bash
truncate -s 8G /tmp/fixfs-m-single.img
mkfs.btrfs -f -L system -m single --rootdir /tmp/fixfs-out/flash/rootfs \
  --shrink /tmp/fixfs-m-single.img
stat -c 'size=%s' /tmp/fixfs-m-single.img
blkid -s TYPE -o value /tmp/fixfs-m-single.img
blkid -s LABEL -o value /tmp/fixfs-m-single.img
btrfs check --readonly /tmp/fixfs-m-single.img
```

Measured:

```text
Filesystem size:    8.90GiB
  Data:             single            8.62GiB
  Metadata:         single          288.00MiB
  System:           single            4.00MiB
size=9559867392
blkid TYPE=btrfs, LABEL=system
btrfs check --readonly: rc=0, no error found
elapsed=0:27.44
```

Conclusion: even with metadata single, the minimum is 9,559,867,392 bytes
(8.90 GiB) > 8,589,934,592 (8 GiB), because data chunks alone are 8.62 GiB.
Metadata DUP is therefore kept for safety; switching to `-m single` would lose
metadata redundancy and still not fit. The temporary image was deleted.

### 4. Edited script btrfs success path (small synthetic rootfs)

Command:

```bash
ROOTFS_FS=btrfs OUT=/tmp/fixfs-synth tools/make-flash-image.sh quectel-pi-h1
```

Measured (tiny synthetic rootfs containing `/etc/passwd`, `/etc/group`,
`/etc/shadow`, `/usr/bin/sudo` 4755, `/var/lib/blob` 8 MiB):

- rc=0; `mkfs.btrfs --rootdir ... --shrink` produced minimal FS 549.00 MiB.
- Final `stat -c %s /tmp/fixfs-synth/flash/system-small.img` =
  **8,589,934,592 bytes (exactly 8 GiB)**.
- `blkid -s TYPE` = `btrfs`; `blkid -s LABEL` = `system`.
- `btrfs check --readonly` rc=0, no error found.
- `/tmp/fixfs-synth/flash/rootfs/etc/fstab` root line:
  `/dev/disk/by-partlabel/system               /         btrfs   rw,noatime                                                           0      0`
- Note: after shrink+pad, the btrfs superblock `total_bytes` is still the
  minimal 575,668,224 bytes (549 MiB); the on-board
  `quectel-pi-h1-grow-rootfs.service` (`btrfs filesystem resize max /`) is what
  expands it to the 8 GiB partition on first boot. This is inherent to the
  `--shrink` approach and is already covered by the grow service design.

### 5. Other alternative checked (not adopted)

`btrfs-convert` from host btrfs-progs v5.16.2 can convert a regular ext4 image
file to btrfs (tested on a 128 MiB synthetic ext4 image: rc=0, TYPE=btrfs,
LABEL=system, `btrfs check --readonly` rc=0). However it creates an
`/ext2_saved` subvolume and preserves ext4 artifacts (`lost+found`), and the real
8 GiB rootfs conversion was **not** run or verified. It is not adopted in this
fix.

## Change made (`tools/make-flash-image.sh`)

Only the btrfs branch changed (ext4 branch commands/lines unchanged; verified
with `diff -u /tmp/fixfs-make-flash-image.sh.pre tools/make-flash-image.sh`):

```diff
 if [ "$ROOTFS_FS" = "btrfs" ]; then
-  # --rootdir builds the btrfs image without a privileged loop mount.
-  if ! mkfs.btrfs -f -L system --rootdir "$R" "$IMG"; then
+  # --rootdir can grow past the partition; --shrink minimizes before padding.
+  if ! mkfs.btrfs -f -L system --rootdir "$R" --shrink "$IMG"; then
     echo "[x] mkfs.btrfs failed building $IMG (${GIB}GiB)" >&2
     exit 1
   fi
+  SZ_BYTES=$(stat -c %s "$IMG")
+  MAX_BYTES=$((GIB * 1024 * 1024 * 1024))
+  if [ "$SZ_BYTES" -gt "$MAX_BYTES" ]; then
+    echo "[x] btrfs rootfs minimum $SZ_BYTES bytes exceeds ${GIB}GiB partition ($MAX_BYTES)" >&2
+    exit 1
+  fi
+  truncate -s "${GIB}G" "$IMG"
```

- Existing `IMG_OK=0` / `trap '[ "$IMG_OK" = 1 ] || rm -f "$IMG"' EXIT` kept;
  verified it removes the image on real fail-fast.
- `bash -n tools/make-flash-image.sh` passed.
- No comments over two lines; comment is one line, English.

## Rollback

- Minimal rollback of this fix only: in the btrfs branch, change
  `mkfs.btrfs -f -L system --rootdir "$R" --shrink "$IMG"` back to
  `mkfs.btrfs -f -L system --rootdir "$R" "$IMG"` and remove the `SZ_BYTES` /
  `MAX_BYTES` check and the following `truncate -s "${GIB}G" "$IMG"` line.
- Full-file pre-fix backup from this session is at
  `/tmp/fixfs-make-flash-image.sh.pre` (same as the working tree before task #9).
- **Do not** use `git checkout -- tools/make-flash-image.sh` unless you intend to
  discard all earlier uncommitted btrfs work from task #05 too.

## Unverified / next steps

- A real 8 GiB btrfs image for the current gnome rootfs is still impossible with
  btrfs-progs 5.16.2 `--rootdir` (fail-fast verified instead). To unblock it,
  either enlarge the `system` partition (+ GPT, `SYSTEM_GIB`, `rawprogram0.xml`,
  minimum 10 GiB; 12 GiB gives margin) or provide a privileged/offline btrfs
  chunk-balance/cleanup step (not implemented; requires mount/root, not
  available to the current unprivileged fakeroot flow).
- Full debos build, flash, on-board boot, and grow-service execution were not
  run. The grow service execution is explicitly unverified here.
- Mid-build `mkfs.btrfs` failure cleanup (trap) was verified only through the
  fail-fast after mkfs (image removed) and success path; a crash mid-mkfs was
  not exercised.
- `btrfs-convert` on the real rootfs was not tested; only the small synthetic
  check above.
