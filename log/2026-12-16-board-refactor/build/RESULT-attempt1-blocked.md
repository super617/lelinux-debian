# Build verification — 2026-12-16 board refactor

**Status: BLOCKED at step 1/5.** The kernel deb build aborts at stage 5/6
(`bindeb-pkg`) after ~40 s, before compiling anything. Steps 2-5 were not run.
No tracked file was edited (see the last section); the fix is the lead's call.

## Environment

| | |
|---|---|
| host | 32 cores, 260 GB free |
| containers | `debos-trixie:3`, `qcs6490-kmod:2` (`sha256:04a93a2880…`, built 2026-12-16T14:40) |
| kernel tree | reused `out/quectel-pi-h1/kernel/{src,obj}` (worker A's earlier `CONFIG_ONLY=1` run, 2.1 GB) |
| log | `log/2026-12-16-board-refactor/build/1-kernel.log` (2780 lines) |

## Step 1 — kernel deb: FAILED

### Exact error (log lines 2766-2780, unabridged)

```
dpkg-buildpackage --build=binary --no-pre-clean --unsigned-changes -R'make -f debian/rules' -j1 -a$(cat debian/arch)
dpkg-buildpackage: info: source package linux-upstream
dpkg-buildpackage: info: source version 7.2.0-qcom-next-20260826-1quecpih1
dpkg-buildpackage: info: source distribution unstable
dpkg-buildpackage: info: source changed by Quectel Pi H1 SDK <devnull@example.invalid>
 dpkg-source --before-build .
dpkg-buildpackage: info: host architecture arm64
dpkg-checkbuilddeps: error: unmet build dependencies: libssl-dev
dpkg-buildpackage: error: build dependencies/conflicts unsatisfied; aborting
dpkg-buildpackage: hint: satisfy build dependencies with your package manager frontend
make[3]: *** [.../out/quectel-pi-h1/kernel/src/scripts/Makefile.package:126: bindeb-pkg] Error 3
make[2]: *** [.../out/quectel-pi-h1/kernel/src/Makefile:1797: bindeb-pkg] Error 2
make[1]: *** [.../out/quectel-pi-h1/kernel/src/Makefile:248: __sub-make] Error 2
make[1]: Leaving directory '.../out/quectel-pi-h1/kernel/obj'
make: *** [Makefile:248: __sub-make] Error 2
```

### Root cause

`scripts/package/mkdebian` generated `out/quectel-pi-h1/kernel/obj/debian/control`:

```
Build-Depends-Arch: bc, bison, flex,
 gcc-aarch64-linux-gnu <!pkg.linux-upstream.nokernelheaders>,
 kmod, libdw-dev:native, libelf-dev:native,
 libssl-dev:native, libssl-dev <!pkg.linux-upstream.nokernelheaders>,
 python3:native, rsync
```

`scripts/Makefile.package:126` runs `dpkg-buildpackage … -a$(cat debian/arch)`,
i.e. `-a arm64`. For a cross build dpkg requires the **target-arch** variant of
`Multi-Arch: same` build deps, so it wants `libssl-dev:arm64`; the container
only has `libssl-dev:amd64` (`3.5.10-1~deb13u1`). Measured:

```
$ docker run --rm -u 1000:1000 -e HOME=/tmp -v $PWD/out/quectel-pi-h1/kernel/obj:/obj \
      qcs6490-kmod:2 sh -c 'cd /obj && dpkg-checkbuilddeps'
exit=0
$ docker run … sh -c 'cd /obj && dpkg-checkbuilddeps -aarm64'
dpkg-checkbuilddeps: error: unmet build dependencies: libssl-dev
```

`libssl-dev` is the only complaint because every other entry is `:native`
(amd64, satisfied) or arch:all. This is a *new* failure mode of the refactor:
the old flow ran plain `make Image modules dtbs` and packed with `dpkg-deb`,
so `dpkg-checkbuilddeps` never ran; `bindeb-pkg` is the first caller.

### Proposed fix — lead decides (I changed nothing)

**A. Preferred — one make variable, no image rebuild.**
`tools/build-kernel-deb.sh`, stage 5/6 invocation:

```diff
-make O=/obj ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j"$JOBS" \
-    KDEB_PKGVERSION="$KDEB_PKGVERSION" DEB_HOST_ARCH=arm64 bindeb-pkg
+make O=/obj ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j"$JOBS" \
+    DPKG_FLAGS=-d KDEB_PKGVERSION="$KDEB_PKGVERSION" DEB_HOST_ARCH=arm64 bindeb-pkg
```

`scripts/Makefile.package:130` appends `$(DPKG_FLAGS)`, so this becomes
`dpkg-buildpackage … -d` and skips only the build-dep check. Correct for cross
packaging: the `arm64` libssl is never linked — the kernel's host tools link the
native one. Verified in the container by stubbing the rules command so nothing
compiles:

```
$ dpkg-buildpackage --build=binary --no-pre-clean --unsigned-changes \
      -d -R"echo ROOT-CMD-RAN" -j1 -aarm64
 dpkg-source --before-build .
dpkg-buildpackage: info: host architecture arm64
 echo ROOT-CMD-RAN binary
ROOT-CMD-RAN binary
```

It passes the check that aborted the real run and reaches the rules command.

**B. Alternative — satisfy the check honestly.**
`tools/Dockerfile.kmod`, before `WORKDIR`:

```diff
+RUN dpkg --add-architecture arm64 && apt-get update \
+ && apt-get install -y --no-install-recommends libssl-dev:arm64 \
+ && rm -rf /var/lib/apt/lists/*
```

then `docker build -f tools/Dockerfile.kmod -t qcs6490-kmod:2 tools/`
(`kmod_image()` skips the build while the tag exists). ~5 MB extra in the image,
no script change, but leaves two openssl trees in the container.

## Verified before the failure (kernel stages 1-4)

| Check | Result |
|---|---|
| source pin | `HEAD d49c33864d06e9672dce57738be8851384578fcf == KERNEL_SRCREV` (`qcom-next-7.2-20260826`) |
| `KERNEL_FILES` | 4 copied: `lontium-lt9611uxd.c`, `lcd_panel_info.h`, `lontium-lt9611uxc.c`, `panel-waveshare-dsi.c` |
| patches | 2 applied: `meta-quectel/…/0001-dsi-bind-allow-missing-ext-bridge.patch`, `boards/quectel-pi-h1/kernel/patches/0001-drm-register-quectel-pi-h1-display-drivers.patch` |
| DTB | `qcs6490-quectel-pi-h1.dtb` copied and registered in the qcom Makefile |
| config | 18 fragments merged; `olddefconfig` + `syncconfig` OK |
| kernelrelease | `7.2.0-qcom-next-20260826` == `$KVER` ✔ |
| debs | **none** — `bindeb-pkg` aborted |

`out/quectel-pi-h1/kernel/dropped-fragments.txt` has 32 lines. All of them are
upstream QLI fragments overriding each other in the merge order
(`qcom.config`, `docker.config`, `incus.config`, `usb-can.config`,
`bsp-additions.cfg`); **no line comes from `boards/quectel-pi-h1/kernel/board.config`**,
so the board fragment fully survived. `config-diff.txt` was written (QLI vs ours).

## Steps 2-5 — not run (blocked by step 1)

| Step | State |
|---|---|
| 2 `tools/build-kmods.sh quectel-pi-h1` | would refuse: `out/quectel-pi-h1/kernel/obj/Module.symvers` does not exist (by design, it points at `build-kernel-deb.sh`) |
| 3 `./build-firmware.sh quectel-pi-h1` | needs `linux-image-*` / `linux-headers-*` in `out/quectel-pi-h1/local-repo`; only `quectel-pi-h1-vendor_2+7.2.0-qcom-next-20260826-1quecpih1_arm64.deb` is there |
| 4/5 UKI, flash | no `rootfs.tar`, no UKI, no `flash/` |

Nothing was produced that could be flashed, so no artefact claims are made.

## How to resume once A or B is applied

```bash
cd /home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK
nohup tools/build-kernel-deb.sh quectel-pi-h1 > log/2026-12-16-board-refactor/build/1-kernel.log 2>&1 &
tail -f log/2026-12-16-board-refactor/build/1-kernel.log     # ~2 h, then:
tools/build-kmods.sh quectel-pi-h1   > log/2026-12-16-board-refactor/build/2-kmods.log   2>&1
./build-firmware.sh quectel-pi-h1    > log/2026-12-16-board-refactor/build/3-firmware.log 2>&1
```

The failed run left `out/quectel-pi-h1/kernel/obj` configured but with no
compiled objects, so a retry starts from a clean build state (no stale `.o`).

## No tracked file was edited

`git status` lists only the other workers' pre-existing changes. This task wrote
`log/2026-12-16-board-refactor/build/1-kernel.log` and this file, plus build
output under the gitignored `out/`.
