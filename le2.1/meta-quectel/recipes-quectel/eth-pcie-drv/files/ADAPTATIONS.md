# yt6801: changes applied to the vendor drop

This is a **vendored** copy of the Motorcomm YT6801 driver (v1.0.27). It is not
pristine upstream: the tree has been adapted so it compiles against the
Qualcomm Linux 7.2 `qcom-next` kernel.

The changes are committed **in place** rather than as patch files. Applying
patches on top of an already-adapted tree fails with
`Reversed (or previously applied) patch detected`, and a second layer of
indirection buys nothing when the source is owned by this repo anyway.

To see the diff against a fresh vendor drop:

```bash
diff -Nru <pristine>/yt6801 le2.1/meta-quectel/recipes-quectel/eth-pcie-drv/files/yt6801
```

---

## 1. `fuxi-gmac-common.c` — `hex_to_bin()` moved to a new header

7.x moved `hex_to_bin()` out of `linux/kernel.h` into `linux/hex.h`. Without the
include the compiler stops at `implicit declaration of function 'hex_to_bin'`.

Added, guarded so the same tree still builds on 6.x where the header does not
exist:

```c
#if defined(__has_include)
#if __has_include(<linux/hex.h>)
#include <linux/hex.h>
#endif
#endif
```

`LINUX_VERSION_CODE` was tried first and does not work here: it is not yet
defined at that point in this translation unit.

## 2. `fuxi-gmac-ethtool.c` — ethtool RXFH API changed

`get_rxfh` / `set_rxfh` no longer take loose arguments; 7.x passes a struct.

```c
int (*get_rxfh)(struct net_device *, struct ethtool_rxfh_param *rxfh);
int (*set_rxfh)(struct net_device *, struct ethtool_rxfh_param *rxfh,
                struct netlink_ext_ack *extack);
```

The implementation is dual-branched on `LINUX_VERSION_CODE >= KERNEL_VERSION(7,0,0)`
so 6.x keeps working. Note that in the getter `hfunc` is now a **value** field:

```c
rxfh->hfunc = ETH_RSS_HASH_TOP;      /* not  *hfunc = ... */
```

## 3. `fuxi-gmac-pci.c` — double disable on the probe error path

`fxgmac_probe()` opens with `pcim_enable_device()`, which registers the disable
action with devres, but the error label called `pci_disable_device()` as well.
On any probe failure this produced

```
WARNING: drivers/pci/pci.c:2209 at pci_disable_device+0xf4/0x108
yt6801 0000:01:00.0: disabling already-disabled device
```

The manual call was removed; devres performs the single disable.

## 4. `fuxi-os.h` + `fuxi-gmac-net.c` — TX ring 256 -> 1024, TX hang detection on

`FXGMAC_TX_HANG_TIMER_EN` was `0`, which selects a 256-descriptor TX ring. Under
a gigabit load that ring ran dry constantly:

```
tx_buffer_unavailable: 88623
```

Enabling the hang timer selects the 1024-descriptor ring (see the `#if` in
`fuxi-gmac.h`) and turns on TX stall recovery.

It is not a free switch: with the timer enabled, `fuxi-gmac-net.c` compiles in a
path that used `from_timer()`, which 7.2 removed in favour of
`timer_container_of()`. That call site is updated and `linux/timer.h` is now
included.

Measured on the reference board (QCS6490, gigabit, iperf3, 10 s unless noted):

|                   | TX ring 256 | TX ring 1024 |
|-------------------|-------------|--------------|
| TCP 1 stream      | 778 Mbit/s  | 765 Mbit/s   |
| TCP 4 streams     | 691 Mbit/s  | **788 Mbit/s** (30 s run: 791) |
| TCP 8 streams     | —           | 720 Mbit/s   |
| UDP 900M offered  | 850 Mbit/s  | 851 Mbit/s   |
| host -> board TCP | 930 Mbit/s  | 930 Mbit/s   |
| tx_buffer_unavailable | 88623   | **3001**     |

So the larger ring mostly buys multi-stream throughput (+14%) and removes
96.6% of the TX buffer starvation; single-stream is unchanged and receive was
already at 99% of line rate (4 RX queues vs 1 TX queue, which is a hardware
property reported by `MAC_HWF2R_TXQCNT`, not a driver choice).

No TX hang or reset was logged during a 30 s four-stream run at ~790 Mbit/s.

---

## Not changed (deliberate)

`fxgmac_drv_probe()` still bails out with `-EPROBE_DEFER` unless `/var/persist`
exists:

```c
if (!dir_exists("/var/persist"))
        return -EPROBE_DEFER;
```

That is vendor policy, not a kernel-API issue: the driver reads the factory MAC
from `/var/persist/mac_addr`. The image, not the driver, satisfies it — see the
`persist` mount in `tools/make-flash-image.sh` and `quecpi-restore-mac.service`.

## Verified

Built against `linux-headers-7.2.0-qcom-next-20260826` with gcc 14.2:

```
vermagic: 7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64
version:  1.0.27
```

On hardware: PCIe0 links up, `lspci` shows `1f0a:6801`, `eth0` comes up at
1000 Mb/s full duplex, DHCP works, and a TCP download from another host
completes.
