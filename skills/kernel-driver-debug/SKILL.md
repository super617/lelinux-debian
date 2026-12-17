---
name: kernel-driver-debug
description: >-
  The fast loop for debugging a kernel driver on this SDK: edit the source, build
  ONLY the modules (~45 s) instead of the image (~50 min), put the fresh .ko on a
  booted board, reload it and read dmesg. Covers the split out/<board>/kernel/src
  + obj tree, why single-target `make <path>.ko` and `M=...` both fail, the
  LOCALVERSION/vermagic trap that makes insmod refuse the module, transport to the
  board (adb is intended but broken -- known-issues I6; scp; fragile serial),
  rmmod refcnt/consumers, and how to prove the new module actually ran. Use when
  asked to "debug a driver", "驱动调试", "改驱动", "为什么我的改动没生效", "单编
  ko", "验证驱动改动", "adb 替换", "fast module iteration", or "push the .ko to the
  board". Not for building the kernel image or the deb (see kernel-build), not for
  integrating a new out-of-tree driver (see kmod-integrate), not for the deb
  channel (see vendor-packaging).
---

# kernel-driver-debug: iterate on one driver without rebuilding the image

Changing one driver line and seeing it on the board costs either ~45 seconds
(this skill) or ~50 minutes (image rebuild). This is the short loop and the
traps that make it silently produce a module the board will not load.

Scope: a driver that is **already in the kernel tree** — in-tree code, or a file
dropped in through `KERNEL_FILES` (the LT9611 bridges and the waveshare panel
here). Out-of-tree drivers packaged as debs are `kmod-integrate`; the kernel
image and the debs are `kernel-build`; the final packaging is
`vendor-packaging`.

Every command below was run on 2026-12-16 in this checkout
(`KVER=7.2.0-qcom-next-20260826`, `KMOD_IMAGE=qcs6490-kmod:4`) with a rootfs
build running in parallel. Timings are measured, not estimated.

---

## 1. Deciding fact — the module, not the image, is the unit of iteration

| Route | Command | Measured | What you get |
|---|---|---|---|
| **modules only** | `make ... modules` in `obj/` (§3) | **44 s** no-op, **46–49 s** with one file changed | fresh `.ko` in `obj/`, nothing else |
| kernel deb | `tools/build-kernel-deb.sh <board>` | ~7 min (most of it the `-dbg` deb) | `linux-image`/`linux-headers` debs |
| image | `./build-firmware.sh <board>` | ~50 min | rootfs, UKI, flash images |

The split tree is what makes this work: the build is incremental against
`obj/`, and `obj/` is never cleaned by a normal run.

| Path | Role |
|---|---|
| `out/<board>/kernel/src` | throwaway clone of `$KERNEL_TAG`, with `KERNEL_FILES` and patches already applied. Edit here. |
| `out/<board>/kernel/obj` | `O=` object tree; holds `.config`, `Module.symvers`, every `.ko`. Build here. |
| `out/<board>/kernel` | `KDIR`; `obj/include/config/kernel.release` holds `$KVER` |
| `le2.1/...` (repo) | source of truth for `KERNEL_FILES` files; `src/` is a copy of it |

Derive the two strings below, never retype them — a typo in `LOCALVERSION` is
the single most common way this loop produces an unloadable module:

```bash
cd "$SDK" && . tools/lib.sh && sdk_init <board>
echo "KVER=$KVER"; echo "LV=$KERNEL_LOCALVERSION"
# KVER=7.2.0-qcom-next-20260826   LV=-qcom-next-20260826
```

---

## 2. The loop, one screen

```bash
SDK=/home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK
cd "$SDK" && . tools/lib.sh && sdk_init <board>

# 1. edit the driver IN THE THROWAWAY COPY (edit tool, never sed/python)
$EDITOR out/<board>/kernel/src/drivers/gpu/drm/bridge/lontium-lt9611uxc.c

# 2. build modules only -- whole target, LOCALVERSION always, ~45 s
time docker run --rm -u $(id -u):$(id -g) -e HOME=/tmp -e LOCALVERSION="$KERNEL_LOCALVERSION" \
  -v $PWD:$PWD:ro -v $PWD/out/<board>/kernel:$PWD/out/<board>/kernel \
  -w $PWD/out/<board>/kernel/obj "$KMOD_IMAGE" \
  bash -c 'make -j8 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules'

# 3. gate: vermagic must equal KVER, refcnt/consumer check before pushing
KO=out/<board>/kernel/obj/drivers/gpu/drm/bridge/lontium-lt9611uxc.ko
modinfo -F vermagic "$KO"     # 7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64

# 4. deliver (see §4 -- adb is broken on this image)
adb push "$KO" /lib/modules/$KVER/updates/

# 5. reload and look
adb shell 'lsmod | grep lt9611; dmesg | grep -i lt9611 | tail -20'
```

---

## 3. Building the modules — the two forms that do **not** work

Both were measured today in this tree. Do not spend time on them.

**Single-target `.ko`** — modpost has no symbols for the rest of the tree:

```bash
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- drivers/gpu/drm/bridge/lontium-lt9611uxc.ko
```
```
ERROR: modpost: "drm_bridge_edid_read" [drivers/gpu/drm/bridge/lontium-lt9611uxc.ko] undefined!
ERROR: modpost: "drm_edid_connector_update" [drivers/gpu/drm/bridge/lontium-lt9611uxc.ko] undefined!
WARNING: modpost: suppressed 11 unresolved symbol warnings because there were too many)
make[2]: *** [.../scripts/Makefile.modpost:147: Module.symvers] Error 1
make[1]: *** [.../Makefile:2167: single_modules] Error 2
```
The existing `.ko` is **not** refreshed — its mtime stays at the previous good
build. A loop that ignores the exit status silently tests the old module.

**`M=<dir>`** — the directory in `obj/` has no `Makefile` of its own:

```bash
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- M=drivers/gpu/drm/bridge/
```
```
make[3]: *** No rule to make target 'Makefile'.  Stop.
make[2]: *** [.../Makefile:2187: .] Error 2
```

**What works** is the whole `modules` target from `obj/`, which is incremental:
only the edited file, its module link and the BTF step run. That is the 44–49 s.

Mount rules that matter, all of them earned:

| Rule | Why |
|---|---|
| `-v $PWD:$PWD:ro` **and** `-v $PWD/out/<board>/kernel:$PWD/out/<board>/kernel` | the second mount re-exposes the kernel dir writable over the read-only SDK mount; the build writes `.ko` and `Module.symvers` into it |
| `-w .../kernel/obj` | `obj/` is the build root; the `Makefile` there is what `make` finds |
| `-u $(id -u):$(id -g) -e HOME=/tmp` | a root-owned `obj/` breaks the next incremental build (and the deb build) |
| `-e LOCALVERSION="$KERNEL_LOCALVERSION"` | see below; this is not optional |

---

## 4. The vermagic trap (it will cost you a flash)

`CONFIG_LOCALVERSION` in `obj/.config` is **empty** — the `-qcom-next-20260826`
suffix is injected at build time through the `LOCALVERSION=` variable. Without
it the module gets `7.2.0+` and the board refuses it:

```
insmod: ERROR: could not insert module lontium-lt9611uxc.ko: Invalid module format
dmesg: lontium_lt9611uxc: version magic '7.2.0+ SMP preempt mod_unload aarch64'
       should be '7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64'
```

| Check, before every push | Command | Expected |
|---|---|---|
| release the tree thinks it is | `cat out/<board>/kernel/obj/include/config/kernel.release` | `7.2.0-qcom-next-20260826` |
| release the module carries | `modinfo -F vermagic <ko>` | starts with `$KVER ` and ends ` aarch64` |
| release the board runs | on the board: `uname -r` | equals `$KVER` |

Anything else and the answer is "wrong module", not "driver bug". The
`build-kernel-deb.sh` sanity line (`msm.ko vermagic`) checks the same field; a
`.ko` built through this loop must print the same string.

---

## 5. Delivering the `.ko` to a booted board

Order matters, and only the last option is currently proven.

| Route | Status on the 2026-12-16 image | Notes |
|---|---|---|
| **adb** | **intended, broken** — `adbd.service` starts in the boot log, `adb devices` stays empty, no `18d1` gadget in `lsusb`. Tracked as known-issues **I6**, cause not found. | never delivered a module on this image |
| ssh/scp over eth0 | not available yet — the rootfs ships `openssh-client` only, there is no `/usr/sbin/sshd` | needs `openssh-server` in the recipe **and** a working interface; verify with `command -v sshd`, `systemctl is-active ssh`, `ip -br addr` before promising it |
| serial console | works for small files, **fragile** | see the warning below |
| reflash `system` | always works, kills the loop | `qdl ... efi-only.xml` / full `system` write ~60 s, full image ~50 min |

The adb form, if it is ever fixed, is:

```bash
adb devices                                   # serial must be listed first
adb push <ko> /lib/modules/$KVER/updates/
adb shell "ls -l /lib/modules/$KVER/updates/; depmod -a $KVER"
```

`updates/` outranks `kernel/` for `modprobe` (the same convention
`build-kmods.sh` installs to). `insmod /full/path/to/foo.ko` skips the search
path entirely and is the honest test; `modprobe foo` needs the `depmod -a` above
to notice the new file.

**Serial transfer is fragile — measured failure.** A 46 KB base64 transfer into
a shell in `stty raw -echo` mode wedged the console: the receiving side kept
waiting for its sentinel, and `\x03` does nothing in raw mode, so the shell never
came back. If you must use serial:

- keep the file small (strip first: the `.ko` is ~735 KB with BTF, `strip --strip-debug` is smaller but do not strip symbols you need for the trace),
- terminate the receiver with a sentinel line that appears once, and write the
  transfer in a form that ends on its own even if a chunk is lost,
- assume recovery needs a power cycle; do not rely on `Ctrl-C`.

Never claim a route works because it is documented here — the table above is the
current state, and only the serial path has ever put a file on the board.

---

## 6. Reloading the module — the consumers decide

A bridge driver is held by whoever bound it. Measured on a real board:

```
$ lsmod | grep lt9611
lontium_lt9611uxd   28672  2  panel_waveshare_dsi,lontium_lt9611uxc
```

The last column is the consumer list, the middle number the refcount. While it
is non-zero, `rmmod` fails with `Module lontium_lt9611uxd is in use`. Order:

```bash
lsmod | grep <drv>                       # who uses it
ls /sys/module/<drv>/holders/            # same list, one file per holder
cat /sys/module/<drv>/refcnt             # refcount, empty/absent is fine
rmmod panel_waveshare_dsi                # unload consumers first
rmmod <drv>
insmod /lib/modules/$KVER/updates/<ko>
```

`msm` is different: it is what the DSI bridge binds to, and it cannot be
unloaded in practice once the DRM device is up. **If `msm` holds your driver,
there is no in-place replacement — the only way to run the new `.ko` is to put it
in `/lib/modules/$KVER/updates/` and reboot.** Decide this *before* the loop:
`lsmod | grep msm`, and check the consumer column of your own module.

`-EPROBE_DEFER` looks identical to a broken driver from the outside: the module
loads, `lsmod` shows it, and nothing appears in dmesg beyond the deferral. Check
`/sys/bus/*/devices/*/driver` and `/sys/module/<drv>/drivers/` before concluding
the code is wrong.

---

## 7. Proving the new module actually ran

"it compiled" is not evidence, and neither is "the push returned 0". All three
lines below are required:

```bash
modinfo -F vermagic /lib/modules/$KVER/updates/<ko>   # matches $KVER
dmesg | grep -i <drv> | tail -20                      # the driver's own probe line
lsmod | grep <drv>                                    # present, fresh refcount
```

For this board the probe line is the driver talking to its chip, e.g.:

```
lt9611uxc 0-002b: current version: ...
```

A probe line is what distinguishes "loaded" from "bound and talking to the
hardware". A load with no probe line means deferred, unmatched compatible, or an
early `-ENODEV` — not "the fix did not work".

---

## 8. Where to look after the reload

| What | Where | Reading |
|---|---|---|
| connector state | `/sys/class/drm/card*-*/status` | `connected` / `disconnected` |
| DRM internals | `/sys/kernel/debug/dri/*/` | needs `mount -t debugfs none /sys/kernel/debug` first |
| the driver's own trace | `dmesg \| grep -i <drv>` | probe order, register reads, errors |
| everything else broken | `systemctl --failed` | distinguishes a driver fault from a system fault |
| module bookkeeping | `lsmod`, `/sys/module/<drv>/holders/` | who is holding what |

---

## 9. Landing the fix (do not skip this)

`out/<board>/kernel/src` is a throwaway clone: `build-kernel-deb.sh` runs
`git reset --hard` + `git clean -fdxq` and re-copies `KERNEL_FILES` on every
run. **A fix that lives only in `src/` disappears on the next build.**

1. Copy the file back to its repo path — the `KERNEL_FILES` source, e.g.
   `boards/<board>/kernel/drivers/lt9611uxd/lontium-lt9611uxd.c`.
   (Check `grep <file> boards/<board>/board.env` for the exact mapping; a file
   edited in `src/` that is *not* a `KERNEL_FILES` entry is a patch candidate
   under `boards/<board>/kernel/patches/` instead.)
2. **No version bump for a local iteration.** `build-firmware.sh` stage 1 hashes
   the `KERNEL_FILES` sources and rebuilds when one changed, and stage 5
   reinstalls the repo's package with `--reinstall`, so the fix reaches the
   image at the same version. Bump `BOARD_KERNEL_REV` only in the commit that
   lands the fix (known-issues **S1/S2**).
3. `tools/build-kernel-deb.sh <board>`, then reflash or install the deb.
4. Re-read `out/<board>/kernel/dropped-fragments.txt` if config changed, and
   `kernelrelease.txt` — it must still equal `$KVER`.

Verify the round trip rather than trusting it:

```bash
diff out/<board>/kernel/src/drivers/gpu/drm/bridge/<file>.c \
     boards/<board>/kernel/drivers/<dir>/<file>.c && echo identical
```

---

## 10. Pitfalls, in the order they cost time

| Symptom | Cause | Fix |
|---|---|---|
| `.ko` mtime unchanged, board runs old code | single-target `make ...dev.ko` exited 2 at modpost; nothing was built | use the whole `modules` target, check `$?` |
| `Invalid module format` on insmod | built without `-e LOCALVERSION=$KERNEL_LOCALVERSION` -> `7.2.0+` | rebuild with it; gate on `modinfo -F vermagic` |
| `No rule to make target 'Makefile'` | `M=<dir>` against the split `src`/`obj` tree | run the `modules` target from `obj/` |
| change has no effect after a "successful" build | edited the file in `src/`, then ran a build that reset the tree, or edited a file that is not a `KERNEL_FILES` entry | diff `src/` against the repo path (§9) |
| `rmmod: Module ... is in use` | a consumer (panel, or `msm`) holds it | unload consumers, §6; if it is `msm`, reboot with the new `.ko` in `updates/` |
| module loaded, no probe line | `-EPROBE_DEFER`, or no device matched | check `/sys/bus/.../driver` and dmesg for `deferred` |
| `src/` is suddenly clean / patches re-applied | `build-kernel-deb.sh` resets the tree every run | copy the fix to the repo path first |
| `Permission denied` writing in `obj/` after a build | a container ran as root and left root-owned files (same failure `kmod-integrate` hit) | run with `-u $(id -u):$(id -g)`; `chown -R $USER out/<board>/kernel` once |
| board still boots the old kernel after a deb rebuild | the board already has that exact version and apt keeps it | `dpkg -i` the new deb or reflash; no local bump needed, the stamps rebuilt the deb (known-issues S2) |

---

## 11. Acceptance criteria for the loop

| Check | Command | Expected |
|---|---|---|
| the module built just now | `stat -c %y <ko>` after the build | timestamp is this run |
| vermagic | `modinfo -F vermagic <ko>` | `7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64` |
| release consistency | `cat out/<board>/kernel/obj/include/config/kernel.release` | equals `$KVER` |
| delivery | on the board: `ls -l /lib/modules/$KVER/updates/<ko>` | file present, size matches |
| loaded | `lsmod \| grep <drv>` | present, refcount > 0 once consumers bind |
| bound and talking | `dmesg \| grep -i <drv> \| tail` | the driver's own probe line |
| fix survives a rebuild | the `diff` in §9 | `identical` |

---

## 12. What has not been verified

- **The adb path has never delivered a module on this image.** `adb devices` is
  empty while `adbd` is in the boot log (known-issues I6). Everything in §5 that
  is written as `adb push` is the intended form, not a measured success.
- **scp has never been used here.** The current rootfs contains
  `openssh-client` only (no `/usr/sbin/sshd`), so it cannot work before
  `openssh-server` is added to the recipe. Unverified beyond that.
- **Serial module transfer succeeds only for small files.** One 46 KB base64
  attempt wedged the console; the size ceiling and a robust sentinel protocol
  have not been established.
- **No driver fix has been run through this loop end to end on hardware yet.**
  The build side (44 s no-op, 46–49 s one-file change, correct vermagic, both
  failing single-target forms) was measured on 2026-12-16; the delivery and
  reload side was measured on earlier images over adb-free channels and is
  recorded above as such.
