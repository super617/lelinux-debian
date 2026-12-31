# 13 — Stage 2 minor-finding fixes (task #15, worker `stg2fix`)

- Date: 2026-12-31
- Scope: the 2 minor FAIL findings of `12-stage2-verification.md`
  (A: comment >2 lines; C1/C3: temp metadata file left on failed `mv`), plus
  aligning the 3 config/unit files to 0644 as documented in
  `11-stage2-implementation.md`.
- Not done: no commit, no debos/rootfs rebuild, no flash, no other file edited.

## Changes

| File | Change |
|---|---|
| `boards/quectel-pi-h1/rootfs/usr/lib/quectel-ota/ota-initramfs:2-3` | 3-line header comment compressed to 2 lines (still English; says selector + what it reads/writes). |
| `ota-initramfs` `write_meta()` | write failure and `mv` failure now `rm -f "$_t"` before `return 1`; atomic order (write `.tmp.$$`, `sync`, `mv -f`, `sync`) unchanged. |
| `boards/quectel-pi-h1/rootfs/usr/sbin/ota_run` `meta_write()` | same cleanup on write/mv failure; success path unchanged. |
| `etc/default/quectel-ota`, `etc/systemd/system/quectel-ota-{init,boot}.service` | mode `0664` → `0644` (`chmod 0644`). Scripts stay 0755 (`ota_run`, `ota-initramfs`, initramfs hook, local-top); `wants/` symlinks untouched. |

Out of scope, left as-is (only `meta_write` was in the finding): other
`.tmp.$$` spots in `ota_run` (`sync_esp_uki_to_state_dir` lines ~269/272/274,
`init_mark_failed` line ~303).

## Verification (all run on 2026-12-31, host)

Syntax, all 4 shell files (sh/bash/dash):

```text
$ for f in ota-initramfs ota_run hooks/quectel-ota scripts/local-top/quectel-ota; do
    for s in sh bash dash; do $s -n "$f" && echo "OK $s $(basename $f)"; done; done
OK sh ota-initramfs
OK bash ota-initramfs
OK dash ota-initramfs
OK sh ota_run
OK bash ota_run
OK dash ota_run
OK sh quectel-ota
OK bash quectel-ota
OK dash quectel-ota
OK sh quectel-ota
OK bash quectel-ota
OK dash quectel-ota
```

Permissions and symlinks:

```text
$ stat -c '%a %n' .../etc/default/quectel-ota .../etc/systemd/system/quectel-ota-*.service \
    .../etc/initramfs-tools/hooks/quectel-ota .../etc/initramfs-tools/scripts/local-top/quectel-ota \
    .../usr/lib/quectel-ota/ota-initramfs .../usr/sbin/ota_run
644 boards/quectel-pi-h1/rootfs/etc/default/quectel-ota
644 boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-ota-boot.service
644 boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-ota-init.service
755 boards/quectel-pi-h1/rootfs/etc/initramfs-tools/hooks/quectel-ota
755 boards/quectel-pi-h1/rootfs/etc/initramfs-tools/scripts/local-top/quectel-ota
755 boards/quectel-pi-h1/rootfs/usr/lib/quectel-ota/ota-initramfs
755 boards/quectel-pi-h1/rootfs/usr/sbin/ota_run
$ readlink .../multi-user.target.wants/*   # unchanged
../quectel-ota-boot.service
../quectel-ota-init.service
```

`mv`-failure simulation (real host `/` untouched; `mktemp -d` meta dir + a
`mv` PATH shim in the temp dir that always exits 1; functions extracted
verbatim from the two scripts with `awk`, run under both `sh` and `dash`):

```text
=== shell: sh ===
injected mv failure: -f /tmp/stg2fix.Vt03Pk/meta1/boot_attempts.tmp.3437242 /tmp/stg2fix.Vt03Pk/meta1/boot_attempts
write_meta  fail:   rc=1 old_or_new=1   leftovers=0
injected mv failure: -f /tmp/stg2fix.Vt03Pk/meta2/current_vol.tmp.3437254 /tmp/stg2fix.Vt03Pk/meta2/current_vol
meta_write  fail:   rc=1 old_or_new=@v1 leftovers=0
write_meta  normal: rc=0 old_or_new=2   leftovers=0
meta_write  normal: rc=0 old_or_new=@v2 leftovers=0
=== shell: dash ===
write_meta  fail:   rc=1 old_or_new=1   leftovers=0
meta_write  fail:   rc=1 old_or_new=@v1 leftovers=0
write_meta  normal: rc=0 old_or_new=2   leftovers=0
meta_write  normal: rc=0 old_or_new=@v2 leftovers=0
=== write-path failure (0555 dir, non-root user) ===
/tmp/stg2fix.Vt03Pk/wm: line 6: .../ro/boot_attempts.tmp.3437326: Permission denied
ro dir: rc=1 content=1 leftovers=0
```

Result: on failure rc=1, old metadata byte-for-byte preserved, zero `*.tmp.*`
left; on success new content written, zero leftovers.

## Not verified

- No debos/rootfs rebuild, so the 0644 modes inside a built vendor deb / rootfs
  tar were not checked here (only worktree `stat`).
- No on-board / real initramfs / real btrfs run; the fix was exercised by
  function-level mock in a temp dir only.
- `busybox sh -n` was not run in this task (host has no busybox).

## Revert

Both scripts are untracked (`git status` shows `??`), so `git checkout` cannot
restore them. Revert = re-apply these 3 edits by hand:

1. `ota-initramfs` lines 2-3 back to the old 3-line comment:
   `# Initramfs btrfs subvolume selector for the quectel OTA boot/rollback loop.`
   / `# Reads top-level ota-meta/current_vol, applies failure thresholds, and hands`
   / `# the chosen subvolume to stock initramfs-tools through /conf/param.conf.`
2. `write_meta()` / `meta_write()`: drop `{ rm -f "$_t"; return 1; }` back to
   plain `|| return 1` on the `printf` and `mv` lines.
3. `chmod 0664` on the 3 config/unit files.
