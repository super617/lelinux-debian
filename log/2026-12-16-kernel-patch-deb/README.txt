# 2026-12-16 内核 patch + deb 机制 / panel-bridge 真相

## 背景

QLI 2.1 的内核是预编译 apt 包（`linux-image-7.2.0-qcom-next-20260826`），
SDK 只从 `le2.1/kernel` 编**模块**（`M=...`），从不编 `Image`。
但显示的三驱动自适应需要改内核 core：`drivers/gpu/drm/msm/dsi/dsi.c`
的 `dsi_bind()` 在 7.2 里硬编码只取 `(port 1, endpoint 0)`，找不到就
`return PTR_ERR()`，导致 `msm_dpu` 整体 probe 失败（panel 场景没有 card0）。

## 做了什么

### 1. 内核以 patch + 自打 deb 的方式进镜像

| 产物 | 说明 |
|---|---|
| `tools/build-kernel-deb.sh` | clone `qualcomm-linux/kernel` @ `qcom-next-7.2-20260826` → apply patch → `make Image` → `dpkg-deb` |
| `le2.1/meta-quectel/recipes-kernel/linux/files/*.patch` | git 跟踪的补丁目录，脚本自动全部应用 |
| `out/kernel-build/` | clone 目标（不入库，`CLONE_ONLY=1` 可只验 patch 能否打上） |
| `out/local-repo/linux-image-..._+quectel1_arm64.deb` | 产物 |

关键点：脚本从已有 rootfs 拷 `/boot/config-<ver>`，`CONFIG_LOCALVERSION` 保持空，
`vermagic` 仍是 `7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64`，
所以 QLI 包里所有 `.ko` 继续可用——**只重编 vmlinuz**，`.ko`/DTB/headers 从
QLI 包复制进新 deb。

构建：

```bash
./tools/build-kernel-deb.sh          # 约 40-60 分钟（-j$(nproc)，32 线程实测 ~记）
KVER_PKG="linux-image-7.2.0-qcom-next-20260826,linux-headers-7.2.0-qcom-next-20260826" \
  ./build-firmware.sh                # apt 选版本更高的 +quectel1
```

### 2. 当前补丁

`0001-dsi-bind-allow-missing-ext-bridge.patch`

- `dsi_bind()` 里把单次 `(port 1, endpoint 0)` 查询改成 0-4 循环回退；
- 全部找不到时 `ext_bridge = NULL`，不再 `return PTR_ERR()`。

### 2a. 错误：只编 Image 没用（2026-12-16 发现并修正）

第一版 `build-kernel-deb.sh` 只 `make Image`，`.ko`/DTB/headers 从 QLI 包复制。
这个机制对 `dsi.c` 补丁**完全无效**：

```
CONFIG_DRM_MSM=m                        →  msm 是模块
nm msm.ko        →  00000000000c6778 t dsi_bind
nm vmlinux       →  空
```

`dsi_bind` 在 `msm.ko` 里，不在 `vmlinuz` 里。只编 Image 等于改了源码却没编进任何
产物，而且它会正常启动——症状看起来像“补丁没用”，实际是“补丁根本没编”。

修正：全编全替换。

```
make Image modules dtbs          →  vmlinuz + 1152 个 .ko + DTB
modules_install                  →  /lib/modules/<ver>/（自编）
dtbs_install                     →  /usr/lib/linux-image-<ver>/（自编）
include/ arch/arm64/include/ scripts/ Makefile Module.symvers
                                 →  /usr/src/linux-headers-<ver>/（自编）
```

只有 `/boot/config-<ver>` 仍从 QLI 包取，作为配置基线（它就是 Yocto 的
defconfig + prune.config + qcom.config 合并结果，ABI 与板上现有的一致）。

代价：32 线程下 Image ~40-60 分钟，模块再 ~60-90 分钟，共 **2-2.5 小时**；
deb 从 44 M 变成 ~200 M。

判据（脚本末尾会打印）：

```
aarch64-linux-gnu-nm vmlinux | grep -w dsi_bind    # 必须为空
nm <pkg>/lib/modules/<ver>/.../msm.ko | grep dsi_bind   # 必须有
```

### 3. 目录重构：干掉 `firmware/`

原来的 `firmware/` 目录混了两类完全不同的东西，已经拆掉：

| 原来 | 现在 | 理由 |
|---|---|---|
| `firmware/LT9611UXD.bin` | `le2.1/.../gpu-drm/files/lt9611uxd-firmware/LT9611UXD.bin` | 和驱动同目录，Yocto `SRC_URI` 与 Debian deb 通道共用一份，不再两处副本 |
| `firmware/lt9611uxc_fw.bin` | `le2.1/.../gpu-drm/files/lt9611uxc-firmware/lt9611uxc_fw.bin` | 同上；并补了 `lt9611uxc-firmware_1.0.bb` |
| `firmware/qcs6490-quectel-pi-h1.dts` | `boards/quectel-pi-h1/qcs6490-quectel-pi-h1.dts` | 板级 DTS 跟板子走 |
| `firmware/qcs6490-quectel-pi-h1.dtb` | 构建时从 DTS 编，不提交 | 二进制产物不入库 |
| `firmware/efi-working-20261214.img` | 移到本 log 目录 | 512 MB 历史产物，不是源 |

因此改了三处引用：

```
fetch-upstream.sh                    cp boards/quectel-pi-h1/*.dts -> 内核树
debian/quectel-pi-h1/make-uki.sh     .dtb 从 boards/quectel-pi-h1/ 找
tools/build-vendor-debs.sh           FW_GLOB=gpu-drm/files/*-firmware/*.bin
```

### 4. UXC 固件也进镜像了

UXC 和 UXD 是两颗不同的 MCU 桥，各自要自己的 blob，名字还不一样：

| 文件 | 大小 | 来源 |
|---|---|---|
| `firmware/LT9611UXD.bin` | 34697 B | 原厂 SDK（一直在） |
| `firmware/lt9611uxc_fw.bin` | 17932 B | 1.7 的 linux-firmware：`Pi-H1-Linux-SDK/build-qcom-wayland/tmp-glibc/work/all-qcom-linux/linux-firmware/*/linux-firmware-*/lt9611uxc_fw.bin`（md5 `1ec4527beb2dc65c086e11edb45421de`） |

驱动端对应 `FW_FILE`：UXD 是 `LT9611UXD.bin`，UXC 是 `lt9611uxc_fw.bin`
（`lontium-lt9611uxc-quectel.c:34` + `MODULE_FIRMWARE`）。
两个都在 `firmware/` 根下，`tools/build-vendor-debs.sh` 的 `firmware/*.bin`
通配会一起打进 vendor deb：

```
./lib/firmware/LT9611UXD.bin
./lib/firmware/lt9611uxc_fw.bin
```

只有 UXD 一台板子看不出问题（UXD 加载的是另一个文件）；缺 UXC 固件时
UXC 分支 probe 会 `request_firmware()` 失败，症状看起来像"这块板子特别"。

### 5. 重要结论：`drm_panel` 不需要改成 `drm_bridge`

之前误判“7.2 的 msm_dsi 只认 bridge”，**收回**。真相在：

```c
drivers/gpu/drm/bridge/panel.c:497  devm_drm_of_get_bridge()
  ret = drm_of_find_panel_or_bridge(np, port, endpoint, &panel, &bridge);
  if (panel)
      bridge = devm_drm_panel_bridge_add(dev, panel);   /* panel 自动包成 bridge */
```

`devm_drm_of_get_bridge()` 同时接受 `drm_bridge` 和 `drm_panel`。所以
`panel-waveshare-dsi.c` 继续用 `drm_panel` + `devm_mipi_dsi_attach()` 就行：
后者负责把 `lanes`/`format` 送进 `dsi_host_attach()`（`dsi_host.c:1707`），
前者由 panel.c 自动包成 bridge 送去 `drm_bridge_connector_init()`。

结论：panel 驱动**不要**改 `drm_bridge_funcs`（曾试着改，已 `git checkout` 回退）。

### 6. DTS 结构（和 1.7 一致，注释里“port 0”是错的）

```
&mdss_dsi { ports { port@1 {
    mdss_dsi0_out: endpoint { remote-endpoint = <&panel_in>; };       /* 无 reg = endpoint 0 */
    mdss_dsi1_out: endpoint@1 { remote-endpoint = <&lt9611_a>; };     /* UXC 0x2b */
    mdss_dsi2_out: endpoint@2 { remote-endpoint = <&lt9611_uxd_in>; };/* UXD 0x41 */
}; }; };
```

`mdss_dsi0_out` 是 **port@1 的 endpoint 0**（`sc7280.dtsi` 里 port@1 是输出侧，
port@0 是 DPU 输入）。panel 从 7.2.0 起就一直在这里，之前没点亮不是 DTS 错。

## 1.7 为什么 panel 能用

1.7 DT 同样是 `&mdss_dsi0_out { reg = <0>; remote-endpoint = <&panel_in>; }`
+ `endpoint@1/@2` 给 UXC/UXD，机制与上面完全一致（panel.c 自动包装）。
1.7 能在 5 次 endpoint 查询全失败时继续，是因为它的 `dsi_bind` 根本不查
bridge，查询放在 `msm_dsi_manager_ext_bridge_init()` 里且失败才 goto fail。

## 验证状态

- [x] `dsi.c` 补丁编进 Image，deb 产出（44M）
- [x] 内核源码不入库，构建时 clone
- [ ] HDMI 分支（UXD/UXC）无回归 — 待烧录
- [ ] panel 分支出图 — 待烧录

## 复现

```bash
cd QCS6490-LE2.1-Debian-SDK
CLONE_ONLY=1 ./tools/build-kernel-deb.sh    # 只验 patch 能打上（约 2 分钟）
./tools/build-kernel-deb.sh                 # 全编 + 打 deb
KVER_PKG="linux-image-7.2.0-qcom-next-20260826,linux-headers-7.2.0-qcom-next-20260826" \
  ./build-firmware.sh
# 烧录：adb shell "/sbin/reboot edl" && cd out/flash && qdl -s ufs -i . \
#        prog_firehose_Qcm6490_ddr.elf rawprogram0.xml
```

板上确认内核确实是自编的：

```bash
dpkg -l | grep linux-image        # 期望 ...+quectel1
cat /proc/version                 # 期望含 7.2.0-qcom-next-20260826
dmesg | grep -i "dsi\|bridge"     # 期望没有 "failed to get bridge"
ls /sys/class/drm/                # 期望 card0-HDMI-A-1 或 card0-DSI-1
```
