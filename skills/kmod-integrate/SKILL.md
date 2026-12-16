---
name: kmod-integrate
description: >-
  Integrate a third-party out-of-tree kernel driver into a Debian image running a
  Qualcomm Linux (LE/QLI) kernel. Covers deciding whether mainline already has the
  driver, proving the board really has that chip, matching vermagic (Yocto and
  Debian kernels differ), the exact-version cross toolchain, adapting driver code
  to newer ethtool/timer APIs, and shipping the module as a deb through
  boards/<board>/kmods/*.conf. Use when asked to "add a vendor driver", "make this
  NIC work", "why is my module not loading", "加驱动". Not for building the kernel
  (see kernel-build) or the packaging channel in general (see vendor-packaging).
---

# kmod-integrate: Integrating third-party kernel drivers into a QCS6490 Debian image

For agents taking over this SDK. Use when a vendor ships an out-of-tree driver
tree (e.g. the `yt6801` sources under `le2.1/meta-quectel/recipes-quectel/eth-pcie-drv/files/`) that must run on
**LE/QLI 2.1 kernel (7.2 qcom-next) + Debian 13 rootfs**, and must be baked into
the shipping image.

Every statement below was verified on real hardware — Quectel Quectel Pi H1
(QCS6490) — on 2026-12-14. Pitfalls are ordered by how many hours they cost.

---

## 0. Three checks before you compile anything

### Check 1 — Does mainline already have it?

**Look first. Do not build what is already there.**

```bash
cd out/<board>/kernel/src          # the tree this image ships (kernel-build §5)
ls drivers/net/ethernet/ | grep -iE "motorcomm|realtek"
grep -E "CONFIG_R8169|CONFIG_YT6801" /obj/.config   # or ../obj/.config
```

Measured on 7.2 qcom-next:

| Driver | In mainline? | Consequence |
|---|---|---|
| `r8169` | **Yes** — `drivers/net/ethernet/realtek/r8169_main.c` | Covers RTL8168/8111. Do **not** build the vendor `r8168`. |
| `yt6801` | **No** (no `motorcomm/` directory) | Must be built out-of-tree. |

If mainline has it (e.g. r8169): just enable `CONFIG_*` and rebuild the kernel.
Building the vendor driver anyway is wasted effort and worse code.

### Check 2 — Is the chip actually on *this* board?

Search the schematic for the part number. Do not infer "the SDK ships this
driver directory, therefore this board uses it".

```bash
pdftotext <schematic>.pdf /tmp/sch.txt
grep -icE "RTL8168|REALTEK" /tmp/sch.txt          # measured: 0 for Quectel Pi H1
grep -oE "YT6801[A-Z0-9]*" /tmp/sch.txt | sort -u # YT6801SH / YT6801SH1
```

Measured: the Quectel Pi H1 schematic mentions Realtek **zero** times and only
YT6801SH. Therefore `r8168_1.0.bb` stays in the SDK for other carriers but
**is not part of this image**.

### Check 3 — Can vermagic ever match? (the decisive one)

**The kernel loads a module only if vermagic matches byte-for-byte.** This
single fact determines which build route is legal.

```bash
adb shell 'modinfo -F vermagic /lib/modules/$(uname -r)/kernel/drivers/net/.../foo.ko'
# measured: 7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64
```

| Build route | Resulting vermagic | Usable? |
|---|---|---|
| **Debian headers/config** (recommended) | `7.2.0-qcom-next-20260826 ...` | yes |
| Yocto (LE2.1 `linux-qcom-next`) | `7.2.0 ...` | **no** |
| Arbitrary kernel tree + defconfig | `7.2.0 ...` | **no** |

> **Why the Yocto module cannot be reused**: LE2.1's
> `meta-qcom-distro/conf/distro/include/qcom-base.inc` no longer defines
> `LINUX_VERSION_EXTENSION` (1.7 had `"-qli-${DISTRO_VERSION}"`), so the Yocto
> `uname -r` is plain `7.2.0`. The Debian `linux-image-qcom-next` package is
> built with `LOCALVERSION=-qcom-next-20260826`. Different vermagic ⇒ the module
> will not load.
>
> The Yocto recipes must still be provided (section 5) for future QLI images —
> they are simply not the artifacts used by the Debian image.

---

## 1. Cross-compile environment (several guaranteed pitfalls)

### 1.1 The compiler version must match the kernel's

The kernel was built with **Debian trixie gcc 14.2**. Ubuntu 22.04's
`aarch64-linux-gnu-gcc` (gcc 11) fails immediately:

```
aarch64-linux-gnu-gcc: error: unrecognized command-line option '-fmin-function-alignment=8'
```

(`-fmin-function-alignment` requires gcc 13+.) Use a container —
`tools/Dockerfile.kmod`:

```dockerfile
FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
      gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu \
      make bc flex bison libelf-dev libssl-dev kmod python3 ca-certificates
```

### 1.2 Pitfall: binfmt_misc interferes

The host registers qemu-aarch64:

```bash
cat /proc/sys/fs/binfmt_misc/qemu-aarch64
# enabled / interpreter /usr/libexec/qemu-binfmt/aarch64-binfmt-P / flags: PF
```

With `flags: F` (fix-binary) qemu only looks for the loader at the fixed path
`/lib/ld-linux-aarch64.so.1`. If the container lacks it you get:

```
aarch64-binfmt-P: Could not open '/lib/ld-linux-aarch64.so.1': No such file or directory
```

**This error is usually a symptom, not the cause** — something aarch64 was
executed (see 1.3). Add the symlink anyway:

```dockerfile
RUN ln -sf /usr/aarch64-linux-gnu/lib/ld-linux-aarch64.so.1 /lib/ld-linux-aarch64.so.1
```

### 1.3 Pitfall (most obscure): host tools in the Debian headers package are aarch64

`linux-headers-*-arm64` ships `scripts/basic/fixdep` etc. as **aarch64
binaries**. Build runs them, qemu intercepts, libc is missing:

```
/kbuild/linux-headers-7.2.0-*/scripts/basic/fixdep: error while loading shared
  libraries: libc.so.6: cannot open shared object file
```

**Correct fix: do not use the headers package — use the full kernel source
tree.** Every host tool (`fixdep`, `modpost`, `sorttable`, …) is C source there,
so make builds them with the host gcc and the architecture is right by
construction.

"Delete the headers' `fixdep` so make rebuilds it" does **not** work — the
headers package has no rule for it and you get `fixdep: not found` (verified).

### 1.4 Pitfall: `LOCALVERSION` must be passed explicitly

`CONFIG_LOCALVERSION` in the Debian `config-*` is **empty**; the version suffix
is injected at package build time via `LOCALVERSION=`. Omitting it yields `7.2.0`:

```bash
make ... KDIR=/kbuild                                  # vermagic = 7.2.0            (wrong)
make ... LOCALVERSION=-qcom-next-20260826 KDIR=/kbuild # vermagic = 7.2.0-qcom-next-20260826
```

`modules_prepare` must receive the same `LOCALVERSION`, otherwise
`include/config/kernel.release` diverges.

### 1.5 Working build invocation (verified)

This is what `tools/build-kmods.sh <board>` does; do not retype it, and do not
build against a copied kernel tree — the module must see the exact
`Module.symvers` of the kernel the image ships.

```bash
tools/build-kmods.sh quectel-pi-h1 yt6801
# internally:
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp \
  -e LV="-qcom-next-20260826" -e KV="7.2.0-qcom-next-20260826" \
  -e KBUILD="$PWD/out/quectel-pi-h1/kernel/obj" \
  -v "$PWD/out/quectel-pi-h1/kernel/src:$PWD/out/quectel-pi-h1/kernel/src:ro" \
  -v "$PWD/out/quectel-pi-h1/kernel/obj:$PWD/out/quectel-pi-h1/kernel/obj" \
  -v "$PWD/out/quectel-pi-h1/kmod-build/yt6801:$PWD/out/quectel-pi-h1/kmod-build/yt6801" \
  -w "$PWD/out/quectel-pi-h1/kmod-build/yt6801" \
  qcs6490-kmod:4 bash -c '
    make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
         LOCALVERSION="$LV" modules KDIR="$KBUILD"
    modinfo -F vermagic ./yt6801.ko
  '
# expect: vermagic: 7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64
```

The source is copied to `out/<board>/kmod-build/<name>` first, so the tracked
vendor tree under `le2.1/` stays clean. `kernel/src` and `kernel/obj` are mounted
at their own paths (`make O=` recorded them), and the whole thing runs as the
calling uid — a root-owned `out/` breaks the next incremental build.

---

## 2. Adapting vendor drivers to a new kernel's API

7.x changed a number of ethtool/timer APIs; older drivers fail to compile.
**That failure is useful** — the compiler points at each call site. Fix them one
at a time; never batch-replace.

### 2.1 Observed breakages

| Error | Change in 7.2 | Fix |
|---|---|---|
| `hex_to_bin` implicitly declared | moved from `kernel.h` to `linux/hex.h` | `#if __has_include(<linux/hex.h>) #include <linux/hex.h> #endif` |
| `.get_rxfh` incompatible pointer | now `struct ethtool_rxfh_param *rxfh` (loose args removed) | see 2.2 |
| `.set_rxfh` same | adds `struct netlink_ext_ack *extack` | see 2.2 |
| `.get_eee` / `.set_eee` incompatible | `struct ethtool_eee` → `struct ethtool_keee` | change parameter type |
| `del_timer_sync` undeclared | renamed `timer_delete_sync` | rename |
| `from_timer` / `setup_timer` undeclared | moved to `linux/timer.h`; `setup_timer` → `timer_setup` | add include + switch API |

### 2.2 ethtool rxfh adaptation template (verified)

7.2 structure (`include/linux/ethtool.h`):

```c
struct ethtool_rxfh_param {
        u8      hfunc;          /* a value, not a pointer */
        u32     indir_size;
        u32     *indir;
        u32     key_size;
        u8      *key;
        u32     rss_context;
        ...
};
```

Dual-branch on `LINUX_VERSION_CODE` to keep older kernels working:

```c
#if LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0)
static int drv_get_rxfh(struct net_device *netdev, struct ethtool_rxfh_param *rxfh)
{
        rxfh->hfunc = ETH_RSS_HASH_TOP;
        if (rxfh->indir) /* fill indir */
        if (rxfh->key)   /* fill key   */
        return 0;
}

static int drv_set_rxfh(struct net_device *netdev, struct ethtool_rxfh_param *rxfh,
                        struct netlink_ext_ack *extack)
{
        const u32 *indir = rxfh->indir;
        const u8  *key   = rxfh->key;
        u8 hfunc = rxfh->hfunc;
        /* ... existing logic unchanged ... */
}
#else
/* keep the original implementation verbatim */
#endif
```

**Watch out**: in the getter `hfunc` is now assigned directly
(`rxfh->hfunc = X`), not through a pointer (`*hfunc = X`). Easy to miss.

### 2.3 Discipline when editing vendor code

- Edit with the `edit` tool, one hunk at a time. **Never** script-based bulk
  replacement — it silently deletes or skips neighbouring statements.
- Keep each explanatory comment to at most two lines.
- Because the source is vendored into this repo, edit it in place: no patch
  files, `SRC_URI` references only the tree. Record each change in
  `files/ADAPTATIONS.md` (what, why, the error it fixes) — source comments are
  limited to two lines, so the rationale cannot live there.
- To make a future kernel bump easy, note the pristine vendor version in that
  file so the diff can be re-derived:

```bash
diff -Nru <pristine-vendor-drop>/yt6801 files/yt6801
```

---

## 3. Baking the driver into the image

**"Baked in" means: present in the final image, loaded automatically at boot —
not requiring a manual `modprobe`.**

### 3.0 One channel — the driver deb

Do not copy `.ko` files by hand, and do not invent a debos overlay for them.
Every out-of-tree driver is a deb in `out/<board>/local-repo`, installed by the
rootfs build through the recipe's local apt repo:

```
boards/<board>/kmods/yt6801.conf  ->  tools/build-kmods.sh <board>  ->  <board>-kmod-yt6801 deb
                                       out/<board>/local-repo/     ->  recipe aptlocalrepo
```

A driver that builds **inside** the kernel tree is not a kmod at all: it goes in
through `KERNEL_FILES` + the kernel deb (`kernel-build`). The channel rules live
in `skills/vendor-packaging/SKILL.md`; that skill is authoritative and this
section must not contradict it.

`tools/build-kmods.sh` builds against `out/<board>/kernel/obj`, packages the
module into `lib/modules/<kver>/updates/` with `Depends: linux-image-<kver> (= <kdebver>)`,
writes `etc/modules-load.d/<name>.conf` when `KMOD_AUTOLOAD=yes`, and adds a
`postinst` that runs `depmod -a <kver>`. Nothing is stripped: the module was
built against this very kernel, so BTF matches. See
`skills/vendor-packaging/SKILL.md §3` for the full descriptor and package
layout.

### 3.1 Install location

Follow the LE2.1/Yocto convention and use `updates/` (Debian honours it too, and
it takes priority over `kernel/`):

```
rootfs/lib/modules/7.2.0-qcom-next-20260826/updates/yt6801.ko
```

`build-kmods.sh` already installs there and runs `depmod -a` from the package's
`postinst`. To inspect a built rootfs by hand:

```bash
depmod -b <rootfs> 7.2.0-qcom-next-20260826
```

### 3.2 Autoload

```bash
# rootfs/etc/modules-load.d/yt6801.conf
yt6801
```

`depmod -a` also generates `modules.alias`, so a driver exposing
`MODULE_DEVICE_TABLE(pci, ...)` is bound by udev automatically.

**Check for blacklists.** The 1.7 SDK's Debian image shipped
`/etc/modprobe.d/blacklist-yt6801.conf` containing `blacklist yt6801`, which is
why an early board booted with no `eth0`. Our image does not create it, but
verify on the target:

```bash
adb shell 'ls /etc/modprobe.d/ | grep -i yt6801; lsmod | grep yt6801'
```

### 3.3 Acceptance criteria (all required)

| Criterion | Command | Expected |
|---|---|---|
| vermagic matches | `modinfo yt6801.ko \| grep vermagic` | `7.2.0-qcom-next-20260826 ...` |
| loads | `adb shell 'modprobe yt6801; lsmod \| grep yt6801'` | present |
| interface exists | `adb shell 'ip -br link'` | `eth0` |
| enumerated on PCI | `adb shell 'lspci -nn'` | `0000:01:00.0` Ethernet controller |
| link | `ethtool eth0` | `Link detected: yes` (cable plugged) |
| data path | `ping` / `wget` | works |
| throughput | `./tools/bench-ethernet.sh` | see below |

**Throughput measurement — do not mistake the test path for the NIC.**
`tools/bench-ethernet.sh` runs iperf3 both directions, multi-stream, and UDP. It
first checks whether the host reaches the board over a wireless interface and
says so, because that is the single most common false negative here.

Signs that you are measuring the path rather than the port:

- TCP throughput and UDP throughput are **the same number** (~95 Mbit/s) with
  **0% UDP loss** — that is a 100BASE-TX ceiling somewhere in the middle, not
  congestion and not a driver issue
- both directions are symmetric to within a few percent
- adding streams (`-P 4`) does not raise the aggregate

Conversely, a **send-only** shortfall (receive at ~line rate, transmit ~80%) with
`tx_buffer_unavailable` climbing is a driver ring-size problem, not a link
problem. On the reference board the vendor shipped `FXGMAC_TX_HANG_TIMER_EN 0`,
which selects a 256-descriptor TX ring; enabling it selects 1024 and cut
`tx_buffer_unavailable` from 88623 to 3001 with multi-stream throughput going
691 -> 788 Mbit/s. Check `ethtool -S <if>` for `tx_buffer_unavailable` before
suspecting the path.

Confirm the two ends independently before blaming the driver:

```bash
adb shell 'ethtool eth0 | grep -E "Speed|Duplex"'   # board side, expect 1000Mb/s Full
ethtool <host-iface> | grep -E "Speed|Duplex"        # host side
ip route get <board-ip>                              # must not print a wlan iface
grep eth0 /proc/net/dev                              # errs/drop must stay 0
```

For a real number the host and the board must be wired into the same L2 segment
with no 100 Mb switch between them. On the reference setup the host's NIC was
gigabit but plugged into a different network, so traffic to the board went over
Wi-Fi and capped the measurement at ~96 Mbit/s while the board itself reported
1000 Mb/s full duplex with zero errors.

---

## 4. Enabling PCIe (YT6801 is on PCIe0, not PCIe1)

**Confirm against the schematic and the vendor board DTS. Guessing here costs
hours.**

The per-board wiring for this section is in `boards/<board>/README.md`; the
DTS snippets below are illustrative. Taken from Quectel Pi H1, whose on-board
NIC is a YT6801SH on PCIe0 and whose M.2 slot is on PCIe1:

| Controller | Purpose | Key configuration |
|---|---|---|
| **PCIe0** | **YT6801SH gigabit Ethernet** (on-board) | `vdda-supply = <&rtl8111h_3v3_vreg>` (tlmm **116** — the name is historical), `perst-gpios = <&tlmm 87 GPIO_ACTIVE_LOW>` |
| PCIe1 | M.2 FPC: NVMe *or* 5G (one at a time) | `max-link-speed = <1>` pins it to Gen1 |

```dts
&pcie0 {
    status = "okay";
    vdda-supply = <&rtl8111h_3v3_vreg>;
    perst-gpios = <&tlmm 87 GPIO_ACTIVE_LOW>;
};
&pcie0_phy {
    status = "okay";
    vdda-phy-supply = <&vreg_l10c_0p88>;
    vdda-pll-supply = <&vreg_l6b_1p2>;
};
```

Two traps:

- Upstream 7.2 `qcs6490-rb3gen2.dtb` has `pcie@1c00000` (pcie0) **`disabled`** and
  carries none of the board-level properties above. Do not assume mainline
  leaves it enabled.
- Our current image boots the rb3gen2-derived DTB, where **pcie0 is still
  disabled** — so `lspci` is empty and there is no `eth0`. The DTB must be
  patched and the EFI partition reflashed before YT6801 can work.

---

## 5. Yocto (LE2.1) side: recipes must also be provided

Even though the deliverable here is a Debian image, the LE2.1 recipes belong in
the SDK for future QLI images. Canonical form (from
`meta-quectel/recipes-quectel/eth-pcie-drv/`):

A layer is only usable if bitbake can discover it. Before the recipes matter,
the layer needs `conf/layer.conf`:

```bitbake
# le2.1/meta-quectel/conf/layer.conf
BBPATH .= ":${LAYERDIR}"
BBFILES += "${LAYERDIR}/recipes-*/*/*.bb ${LAYERDIR}/recipes-*/*/*.bbappend"
BBFILE_COLLECTIONS += "quectel"
BBFILE_PATTERN_quectel = "^${LAYERDIR}/"
BBFILE_PRIORITY_quectel = "6"
LAYERSERIES_COMPAT_quectel = "wrynose"      # same series as meta-qcom (LE/QLI)
LAYERDEPENDS_quectel = "core qcom"
```

Without it the recipes are dead files: `bitbake` reports `Nothing PROVIDES` even
after adding the directory to `bblayers.conf`.

Recipe shape, following `meta-qcom`'s own dlkm recipes:

```bitbake
# yt6801_1.0.bb
DESCRIPTION = "Motorcomm YT6801 PCIe gigabit Ethernet driver"
LICENSE = "GPL-2.0-only"                       # read the SPDX header, never CLOSED
LIC_FILES_CHKSUM = "file://Notice.txt;md5=..."

# Sources live INSIDE the layer. Do not use ${WORKSPACE}: that is a Quectel-SDK
# variable, undefined in a plain OE/LE2.1 environment.
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI = "file://yt6801"          # already kernel-adapted, no patches
S = "${UNPACKDIR}/yt6801"                      # wrynose: UNPACKDIR, not WORKDIR

inherit module

EXTRA_OEMAKE += "KDIR=${STAGING_KERNEL_DIR}"

KERNEL_MODULE_AUTOLOAD += "yt6801"
COMPATIBLE_MACHINE = "^$"
COMPATIBLE_MACHINE:aarch64 = "(.*)"
```

Things that are wrong in the vendor drop and must be corrected:

| Vendor drop | Why it is wrong | Correct form |
|---|---|---|
| no `conf/layer.conf` | layer is invisible to bitbake | add it (above) |
| `FILESPATH:prepend = "${WORKSPACE}/..."` | `WORKSPACE` is not an OE variable | `FILESEXTRAPATHS:prepend := "${THISDIR}/files:"` |
| `LICENSE = "CLOSED"` | source SPDX is `GPL-2.0-only`; CLOSED skips licence auditing | `GPL-2.0-only` + `LIC_FILES_CHKSUM` |
| `S = "${WORKDIR}/..."` | wrynose unpacks into `UNPACKDIR` | `S = "${UNPACKDIR}/<dir>"` |
| `RPROVIDES_${PN} += "kernel-module-x"` | `inherit module` already splits that package | delete |
| `RM_WORK_EXCLUDE` | debug-only, keeps the workdir | delete from a product recipe |
| no `COMPATIBLE_MACHINE` | a kernel module is aarch64-only here | `COMPATIBLE_MACHINE:aarch64 = "(.*)"` |
| `SUMMARY` | the layer it sits next to uses `DESCRIPTION` | `DESCRIPTION` |

### Adapt the sources in place, do not carry patches

When the driver source is **vendored into this repo** (it is, under
`recipes-quectel/eth-pcie-drv/files/`), edit the sources directly and let
`SRC_URI` reference only the tree:

```bitbake
SRC_URI = "file://yt6801"
```

Do not also ship `SRC_URI` patches generated against a pristine copy. The tree
in `files/` is *already* the adapted one, so `do_patch` reports

```
Reversed (or previously applied) patch detected!  Assume -R? [n]
```

and the build fails. This is the exact mistake made while assembling this repo.

Patches only make sense when the recipe fetches pristine sources that you cannot
modify in-tree, for example `SRC_URI = "git://vendor/driver.git;tag=v1.0.27"`.
If you later switch to that model, generate patches so they apply with `-p1`
**from `S`** — header `a/<file>` rather than `a/<dir>/<file>`, because
`S = ${UNPACKDIR}/<dir>` already contains the directory level:

```bash
mkdir -p a b && cp <orig>/x.c a/ && cp <new>/x.c b/
diff -Nru a/x.c b/x.c > 0001-fix.patch
cd <copy-of-orig-source> && patch -p1 --dry-run -i 0001-fix.patch   # must pass
```

Record what was changed in `files/ADAPTATIONS.md` next to the sources: source
comments are limited to two lines, and the diff against a fresh vendor drop is
what a future kernel bump needs to re-check.

Layout:

```
le2.1/meta-quectel/
  conf/layer.conf
  COPYING.MIT
  recipes-quectel/eth-pcie-drv/
    yt6801_1.0.bb
    r8168_1.0.bb
    files/
      yt6801/                 <- sources
      r8168/
      ADAPTATIONS.md          <- what was changed and why (no patch files)
```

Verify the layer is actually visible (this is the only proof that matters).
**kas rewrites `build/conf/bblayers.conf` on every invocation**, so adding the
layer in one run and building in the next loses it — the layer must be added and
the target built inside *one* kas shell session:

```bash
cd le2.1/ws
kas shell meta-qcom/ci/qcs6490-rb3gen2-core-kit.yml -c '
    bitbake-layers add-layer $PWD/../meta-quectel
    bitbake-layers show-recipes yt6801
    bitbake yt6801
'
# expect: "yt6801:  meta-quectel  1.0" and 0 parse errors
```

`tools/yocto-build-driver.sh` wraps exactly this (it also guards for a missing
`conf/layer.conf`, the most common cause of `Nothing PROVIDES`).

Do not try to declare the layer in your own kas YAML: meta-qcom's `ci/*.yml`
use repo-relative `includes:`, which only resolve when kas is pointed at the
meta-qcom repository itself, so an outer config fails with
`Configuration file not found: .../ci/base.yml`.

Keep the two drivers' kernel-dir variable straight:

| | yt6801 | r8168 |
|---|---|---|
| kernel-dir variable | `KDIR` | `KERNELDIR` |
| extra | — | `MAKE_TARGETS = "modules"` |

---

## 6. One-page checklist

```
1. Already mainline?      ls drivers/net/ethernet/ | grep -i <vendor>
2. Chip on this board?    pdftotext schematic + grep part number
3. vermagic match?        target modinfo -F vermagic  vs  your artifact
4. Toolchain              debian:trixie + gcc-aarch64-linux-gnu (14.2)
                          symlink /lib/ld-linux-aarch64.so.1   (binfmt trap)
                          use full kernel source, NOT the headers package
                          always pass LOCALVERSION=-qcom-next-20260826
5. API adaptation         fix each compiler error, edit don't script, keep patch
6. Bake in                boards/<board>/kmods/<name>.conf -> deb -> local apt repo
                          lib/modules/<ver>/updates/*.ko + depmod
                          + etc/modules-load.d/*.conf
                          confirm no blacklist entry
7. PCIe enable            schematic decides pcie0 vs pcie1; add regulator/perst
8. Yocto recipe           follow eth-pcie-drv; KDIR vs KERNELDIR
```
