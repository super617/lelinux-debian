# 15. Independent verification: btrfs built-in (CONFIG_BTRFS_FS=y)

Task: independent verification of the btrfs built-in change and the rev 26 kernel
artifacts. No code changes, no rebuild, no debos, no flash, no commit; `out/` left
untouched. Every check below was re-run on this host unless marked secondary.

Verdict: **PASS** for every reachable item; remaining unverified items listed in
section D.

## A. Change review

| Item | Result | Evidence |
|---|---|---|
| `board.config` has `CONFIG_BTRFS_FS=y` | PASS | `git diff` adds exactly 2 lines: comment `# Built-in btrfs (no btrfs.ko in the image); POSIX ACL is already y upstream.` and `CONFIG_BTRFS_FS=y` (line 18-19 of `boards/quectel-pi-h1/kernel/board.config`). Comment is 1 line, English, <=2 lines. No neighbouring line removed. |
| `BOARD_KERNEL_REV=26quecpih1`, other changes kept | PASS | `git diff boards/quectel-pi-h1/board.env`: `BOARD_KERNEL_REV=25quecpih1 -> 26quecpih1`, `VENDOR_VER=19 -> 22`, `SYSTEM_GIB=8 -> 12` all present. |
| Hook guard around `manual_add_modules btrfs` | PASS | Full file read. Hook is a new untracked file (`?? boards/quectel-pi-h1/rootfs/etc/initramfs-tools/`), so `git diff` is empty; compared against the pre-change backup `/tmp/quectel-ota.hook.bak` (mtime Dec 31 20:18): the only delta is `manual_add_modules btrfs` wrapped in `if [ -n "${version:-}" ] && [ -n "$(find "/lib/modules/${version}" -name 'btrfs.ko*' 2>/dev/null | head -n1)" ]; then ... fi`, plus 1 comment line. Mode 0755. |
| Hook syntax | PASS | `sh -n boards/quectel-pi-h1/rootfs/etc/initramfs-tools/hooks/quectel-ota` -> exit 0. |
| Guard behaviour | PASS (simulated) | Ran the exact guard expression with a synthetic `/lib/modules/7.2.0-test`: no `btrfs.ko*` -> skipped; `btrfs.ko.zst` present -> would call `manual_add_modules`. Pattern `btrfs.ko*` covers `.ko`, `.ko.zst`, `.ko.xz`. |
| `rootfs.yaml` btrfs-progs conditional install kept | PASS | `debian/recipes/rootfs.yaml:421-424`: `{{- if eq $rootfsfs "btrfs" }}` + `- btrfs-progs` + `{{- end }}`; also the `/etc/initramfs-tools/modules` write at line 883-893 is still there. |

## B. Artifact evidence

### Config and dropped fragments

- `out/quectel-pi-h1/kernel/obj/.config` (mtime 2026-12-31 20:18:41):
  - line 8963 `CONFIG_BTRFS_FS=y`
  - line 8964 `CONFIG_BTRFS_FS_POSIX_ACL=y`
- `out/quectel-pi-h1/kernel/dropped-fragments.txt`: no `board.config:` entry.
  Mechanism (`tools/build-kernel-deb.sh:144-153`): for each fragment line matching
  `CONFIG_*=y|CONFIG_*=m`, it is reported if that exact line is absent from the
  final `.config`. The only btrfs lines reported are:
  ```
  docker.config: CONFIG_BTRFS_FS=m
  incus.config: CONFIG_BTRFS_FS=m
  ```
  These are the *earlier* `=m` requests from the upstream docker/incus fragments
  that `board.config` (`=y`, later in the merge order) overrode. They are recorded
  because the final `.config` no longer contains the literal `=m` line; this is the
  expected override, not a lost `board.config` item (`board.config`'s `=y` line is
  present in `.config`, so it is not reported).
- Caveat (pre-existing script behaviour): the loop only checks `=y`/`=m`, so `=n`
  fragment lines (e.g. `CONFIG_CFG80211_USE_KERNEL_REGDB_KEYS=n`) are never reported.

### Deb packages

New revision 26 image deb
(`out/quectel-pi-h1/kernel/linux-image-7.2.0-qcom-next-20260826_7.2.0-qcom-next-20260826-26quecpih1_arm64.deb`,
32,920,292 bytes, mtime 2026-12-31 20:19:43):

- `dpkg-deb -c ... | grep -i btrfs` -> no output (exit 1). No `btrfs.ko`, no
  `kernel/fs/btrfs/` directory in the package.
- Package contains `./boot/vmlinuz-7.2.0-qcom-next-20260826` (16,978,432 bytes) and
  `./lib/modules/7.2.0-qcom-next-20260826/modules.builtin` (25,098 bytes, plus
  `.builtin.bin`, `.builtin.alias.bin`, `.builtin.modinfo`).
  `./lib/modules/.../kernel/fs/` exists but holds other filesystem drivers only.
- Extracted `modules.builtin` from the deb: 653 lines, line 29 is
  `kernel/fs/btrfs/btrfs.ko`.
- `out/quectel-pi-h1/kernel/obj/modules.builtin` line 29 is the same entry.

Old revision 25 image deb (kept in `kernel/` for comparison):

- `dpkg-deb -c ...-25quecpih1_arm64.deb | grep -i btrfs` ->
  `./lib/modules/7.2.0-qcom-next-20260826/kernel/fs/btrfs/btrfs.ko` (3,204,512 bytes)
  plus the `kernel/fs/btrfs/` directory. The module disappeared in rev 26 as intended.

Note: `out/quectel-pi-h1/kernel/obj/fs/btrfs/btrfs.ko` still exists (mtime
2026-12-30 23:26) - a stale leftover of the rev 25 module build. It is not packed
into the rev 26 deb (verified above). Harmless for the deb, but do not treat it as
evidence of a module build.

### Symbols, repo index, headers

- `out/quectel-pi-h1/kernel/obj/System.map` (mtime 2026-12-31 20:19:18):
  `grep -c btrfs` = 3108 lines; examples
  `ffff80008074bb48 t btrfs_init_fs_context`,
  `ffff8000807c8e28 T btrfs_read_sys_array`.
  (14-b report quoted 3128; my count is 3108 - same order, likely a digit
  transposition in the earlier report. No functional difference.)
- Header deb: `dpkg-deb -f` gives `Version: 7.2.0-qcom-next-20260826-26quecpih1`
  for both `kernel/linux-headers-...-26quecpih1_arm64.deb` and
  `local-repo/linux-headers-...-26quecpih1_arm64.deb`.
- `local-repo/Packages`: `Package: linux-headers-...` and `Package: linux-image-...`
  both at `Version: 7.2.0-qcom-next-20260826-26quecpih1`, `Filename:` pointing at the
  26 debs. No rev 25 `linux-image` / `linux-headers` entry remains in the index or
  in `local-repo/`.
- Caveat: `local-repo/Packages` still contains 20 occurrences of `25quecpih1` that
  belong to *other* packages rebuilt for rev 25 (`quectel-pi-h1-vendor_20+...`,
  `quectel-pi-h1-kmod-*`, `camx-camera_...`, `quectel-pi-h1-atci_...`). Also
  `board.env` now says `VENDOR_VER=22` while the repo still holds vendor rev 20,
  and no rev 26 rebuild of those packages has happened yet. Consistent with the
  rootfs/other debs not having been rebuilt for rev 26 (see D).

### Build completion

- Artifact timestamps are coherent: `.config` 20:18:41 -> `System.map`/deb contents
  20:18 -> image deb 20:19:43 -> dbg deb 20:20:12. The full build log itself was not
  re-run by me (secondary: 14-b report shows `CC fs/btrfs/*.o`, both debs built,
  `repo_put` done, sanity check DTB/msm.ko printed). My independent artifact checks
  (symbols, modules.builtin, depmod outputs inside the deb) are consistent with a
  completed build.

## C. initramfs built-in safety

Sources extracted from the old `out/quectel-pi-h1/rootfs.tar` (Dec 31 07:30, still
rev 25 while my check ran):

- `/usr/share/initramfs-tools/hook-functions`:
  - line 97 `manual_add_modules()` only appends names to `$__MODULES_TO_ADD`.
  - line 112 `_call_dracut_install()` ends with
    `/usr/lib/dracut/dracut-install -D "$DESTDIR" --kerneldir "/lib/modules/${version?}" ... -o -m "$@"`
    (`-o` = optional).
  - line 25 `force_load()` calls `manual_add_modules "$1"` and appends the line to
    `${DESTDIR}/conf/modules`; line 40 `add_modules_from_file()` iterates over the
    file and calls `force_load`.
- `/usr/sbin/mkinitramfs`: line 319 `export version`; lines 349-361 copy
  `modules.builtin`, `modules.builtin.bin`, `modules.builtin.modinfo`,
  `modules.order` into `$DESTDIR` and call `add_modules_from_file` for
  `${CONFDIR}/modules`; lines 440/449 `apply_add_modules`.

Independently reproduced experiments (extracted the arm64 `dracut-install`,
`depmod`, `kmod` plus needed loader/libs from `rootfs.tar`, ran under
`qemu-aarch64-static` against synthetic module trees in `/tmp/btrfsverify-exp`):

| Test | Result |
|---|---|
| tree with only `modules.builtin` containing `kernel/fs/btrfs/btrfs.ko`, no `.bin`, `dracut-install -v -o -m btrfs` | `dracut-install: Failed to find module 'btrfs'` (verbose only), exit 0 |
| after `depmod -b` generated `modules.builtin.bin`, same command | no output, exit 0 |
| no btrfs anywhere, with `-o` | exit 0 |
| no btrfs anywhere, without `-o` | `Failed to find module 'btrfs'`, exit 254 |
| `modprobe -n btrfs` on tree with `modules.builtin`+`.bin` | exit 0 |
| `modprobe -n btrfs` against the real rev 26 deb modules dir | exit 0 (control: `ext4` exit 0, `nosuchmodule` exit 1) |

Rootfs rev 25 state (from `rootfs.tar`): `./usr/lib/modules/7.2.0-qcom-next-20260826/kernel/fs/btrfs/btrfs.ko`
present; `./usr/lib/modules/7.2.0-qcom-next-20260826/modules.builtin` (649 lines) has
no btrfs line; `/etc/initramfs-tools/modules` has no btrfs line; `./lib -> usr/lib`
symlink present, so the hook's `/lib/modules/${version}` path resolves on the
usr-merged rootfs.

Conclusion of C: the unguarded `manual_add_modules btrfs` (from the recipe's
`/etc/initramfs-tools/modules` write) is safe with a built-in btrfs because
`dracut-install -o` ignores missing modules and `modprobe` of a built-in exits 0,
matching 14-b. The hook guard additionally skips the request when no `btrfs.ko*`
file exists, so it only requests the module in module builds. Guard uses the
`version` variable exported by `mkinitramfs` (verified line 319); when run outside
mkinitramfs (`version` unset) it skips, which is the desired safe default.

## D. Verdict per item

| Item | Verdict |
|---|---|
| A1 `CONFIG_BTRFS_FS=y` + comment <=2 lines in board.config | PASS |
| A2 `BOARD_KERNEL_REV=26quecpih1` with `VENDOR_VER=22`, `SYSTEM_GIB=12` kept | PASS |
| A3 hook guard present (vs backup), full file reviewed, `sh -n` OK | PASS |
| A4 `rootfs.yaml` btrfs-progs conditional install present | PASS |
| B1 `.config` `CONFIG_BTRFS_FS=y`, `CONFIG_BTRFS_FS_POSIX_ACL=y` | PASS |
| B2 `dropped-fragments.txt` has no `board.config` loss; docker/incus `=m` explained | PASS |
| B3 rev 26 image deb: no btrfs.ko / no kernel/fs/btrfs, `modules.builtin` lists btrfs, vmlinuz present | PASS |
| B4 old rev 25 deb still ships btrfs.ko (contrast) | PASS |
| B5 `System.map` has btrfs symbols (3108 lines) | PASS |
| B6 `local-repo/Packages` points to rev 26 image+headers, no rev 25 linux-image/headers; headers deb rev 26 | PASS (caveat: other packages still rev 25 / vendor rev 20) |
| B7 build succeeded (artifact coherence + 14-b report, not re-run) | PASS (secondary for the log itself) |
| C1 hook guard logic + syntax + simulated guard behaviour | PASS |
| C2 initramfs-tools handling of built-in module name re-measured with rootfs binaries | PASS |
| D unverified items | see list below |

Not verified here:

1. Rootfs/debos rebuild against the rev 26 kernel and the guarded hook (the existing
   `out/quectel-pi-h1/rootfs.tar` is still rev 25: contains `btrfs.ko`, has no btrfs
   line in `/etc/initramfs-tools/modules`, and `local-repo` still holds rev 25 vendor
   / kmod / camx / atci debs although `board.env` says `VENDOR_VER=22`).
2. A full real `update-initramfs`/`mkinitramfs` run with the new rootfs (the guard
   was tested with the extracted binaries on synthetic trees, not inside debos).
3. On-board boot and mounting the btrfs rootfs with the built-in driver (no flash).
4. A fresh kernel build log capture (I did not re-run the build; artifacts and the
   14-b log excerpt were used).
5. `obj/fs/btrfs/btrfs.ko` stale file cleanup in the build tree (not packed; left in
   place per the "do not modify out/" rule).
