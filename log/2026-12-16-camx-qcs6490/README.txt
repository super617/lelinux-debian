# 2026-12-16 CamX on QCS6490（Quectel Pi H1）调研记录

## 背景

主线 camss（V4L2 media + libcamera softwareISP）在这块板子上效果不可接受，
需要评估高通 CamX（Spectra ISP 全栈）能否上 Debian 镜像。本文是纯调研：
**没有把任何 CamX 资源加进 SDK 的构建流程**，也没有改任何源码/board.env/recipe。

调研时间：2026-12-16。数据来源：本 SDK 内的 meta-qcom 树、内核源码树、
已构建 rootfs 的 apt 索引、以及 2026-12-16 当天拉取的 QLI live 仓库索引。

## 结论摘要

| 判断 | 结果 |
|---|---|
| `qcom-linux-skills` 有没有相机资源 | **没有**。14 个 skill 全是 boot/build/flash/CI/kernel-backport |
| CamX 内核驱动支持 QCS6490 吗 | **支持**。`camx-dkms` 的 `SUPPORTED_TARGETS` 里有 `qcm6490`，产出 `camera_qcm6490.ko` |
| CamX 的设备树有吗 | **有，而且已经在我们内核源码树里**，我们自己的构建还已经编出了现成的 CamX DTB |
| CamX 固件/用户态拿得到吗 | **公开可下**（qartifactory-edge，HTTP 200） |
| "不要 camss，只用 CamX" 是否官方支持 | **是**。上游 CamX overlay 就是 `&camss { status = "disabled"; }` |
| IMX219 能用吗 | **不能直接用**。CamX 的 sensor 是二进制交付，现成的 9 个 sensor 里没有 imx219 |

一句话：**除了 IMX219 的 sensor 二进制，其余环节全部齐备且公开**。

## 证据 1：qcom-linux-skills 无相机内容

```bash
cd third_party/qcom-linux-skills
git fetch --depth 1 origin main            # main = 869fd26（2026-12-16）
git ls-tree --name-only FETCH_HEAD skills/  # 14 个，无相机相关
git grep -il 'camx' FETCH_HEAD      # 0
git grep -il 'camss' FETCH_HEAD     # 0
git grep -il 'imx219' FETCH_HEAD    # 0
git grep -il 'qmmf' FETCH_HEAD      # 0
git grep -il 'libcamera' FETCH_HEAD # 0
```

`camera` 的 3 处命中都是无关上下文（kernel-backport 里"板子没有相机就不用背 camera
pinctrl 补丁"、lava-ci-report 里 LAVA 设备的 `has-camera` tag）。

## 证据 2：内核驱动 = camx-dkms，支持 qcm6490

QLI apt **contrib** 仓库，`camx-dkms 1.0.13-0qli1~bpo13+1`：

```
Filename: pool/contrib/c/camx-dkms/camx-dkms_1.0.13-0qli1~bpo13+1_arm64.deb
Size: 1764684
SHA256: 33216f366721f8c99c6a09ae13ed54757aac94e24b1daf7bfc5f8b01ad7c196c
```

解开后 `usr/src/camx-1.0.13/dkms.conf`：

```
SUPPORTED_TARGETS="iq10 qcm6490 qcs9100 qcs615 shikra x1e80100"
BUILD_EXCLUSIVE_CONFIG="CONFIG_ARCH_QCOM CONFIG_VIDEO_DEV"
BUILD_EXCLUSIVE_KERNEL_MIN="6.16"
BUILT_MODULE_NAME[1]="camera_qcm6490"
DEST_MODULE_LOCATION[1]="/updates/camera"
```

`config/qcm6490-camera.mk`：`CONFIG_SPECTRA_KT/ISP/ICP/JPEG/LRME/SENSOR=y`，
`CONFIG_QCM6490=y`。`Makefile: SUPPORTED_ARCH = qcm6490 qcs9100 qcs615 x1e80100 shikra iq10`。
`dkms-build` 用 `${kernel_source_dir}` 编译，模块名 `camera_<arch>.ko`。

上游源码：`github.com/qualcomm-linux/camera-driver`，branch
`camera-kernel.qclinux.0.0`，Yocto 侧 `camx-dlkm_1.0.6.bb` 用 tag `v1.0.6`。

可移植性观察（读源码得出，未编译验证）：
- `camera_kt/drivers/cam_cust/cam_custom_dev.c` 仍引用 `msm_ion`（7.2 已无 ION）
- 源码里只有 `LINUX_VERSION_CODE >= 6.10` 与 `< 6.17` 两个分支，7.2 走前者

与 QLI Debian 包的互斥关系：QLI 发的是预编 `camx-modules-<QLI内核版本>`
（`Replaces/Conflicts: camx-dkms`，模块装 `/usr/lib/modules/<kver>/updates/qli/`）。
我们的内核是自编 `7.2.0-qcom-next-20260826`，vermagic 不同，**只能用 camx-dkms 现编**。

## 证据 3：CamX 设备树已在源码树里

`out/quectel-pi-h1/kernel/src/arch/arm64/boot/dts/qcom/`：

| 文件 | 行数 | 作用 |
|---|---|---|
| `qcs6490-camera.dtsi` | 2471 | CamX 全量 DT：`&soc` 下 cam-a5 / cam-cpas / cam-cdm-intf / cam-isp / cam-icp / cam-jpeg / cam-lrme / cam-sync / cam-req-mgr / cam-res-mgr / msm-cam-smmu(+6 个 cb) / 2× `qcom,cci` / csiphy / csid；`&tlmm` 下 pinctrl（`cam_sensor_mclk*_active` 等） |
| `qcs6490-rb3gen2-camera-sensor.dtsi` | 551 | `qcom,cam-sensor` 节点写法样例：cell-index / csiphy-sd-index / cci-master / VIO 供电 / pinctrl / `camcc CAM_CC_MCLKx_CLK` 24 MHz |
| `qcs6490-rb3gen2-vision-mezzanine-camx.dtso` | 24 | `#include` 上面两个 dtsi，然后 `&camss { status = "disabled"; }; &cci1 { status = "disabled"; };` |

`qcs6490-camera.dtsi` 依赖 `dt-bindings/camera/msm-camera.h`、
`CAM_CC_TITAN_TOP_GDSC`（camcc-sc7280.h 里 = 5），都在树里。

**我们自己的构建已经产出 CamX DTB**（`out/quectel-pi-h1/dtbs.tar.gz`）：

```bash
tar xzf out/quectel-pi-h1/dtbs.tar.gz qcom/qcs6490-rb3gen2-vision-mezzanine-camx.dtb -O > /tmp/camx.dtb
# 254002 字节
dtc -I dtb -O dts /tmp/camx.dtb | grep -oE 'compatible = "[^"]*"' | grep -iE 'cam|cci|csiphy|icp' | sort | uniq -c
```

结果（节选）：`qcom,cam-sensor` ×10、`qcom,msm-cam-smmu-cb` ×6、
`qcom,csiphy-v1.2.1` ×5、`qcom,cci` ×2、`qcom,cam-isp`、`qcom,cam-jpeg`、
`qcom,cam-ipe`、`qcom,cam-lrme`、`qcom,cam-sync`、`qcom,cam-req-mgr`、
`qcom,msm-cam-smmu-fw-dev`、`qcom,sc7280-camss`（disabled）、`qcom,sc7280-camcc`。

所以 CamX 的 DT 不是要"从零移植"，而是**照 rb3gen2 的写法给本板加一个 overlay/dtsi**。

## 证据 4：CamX 固件公开可下，我们镜像里没有

`le2.1/meta-qcom/recipes-bsp/firmware/camxfirmware-kodiak_1.0.7.bb`：

```
PBT_BUILD_DATE = "260209.1"
SRC_URI = ".../camx.qclinux.0.0/260209.1/prebuilt_yocto/camxfirmware-kodiak_1.0.7_armv8-2a.tar.gz"
SRC_URI[sha256sum] = "e346b7b5b20e8f28e2dc5cf36edc52f25eb3aeab315f77999c55c6dc1b2efbe6"
FW_QCOM_NAME = "qcm6490"
# 安装内容：/lib/firmware/qcom/qcm6490/CAMERA_ICP_170.elf
```

`packagegroup-qcm6490-idp.bb` 里包含了 `camxfirmware-kodiak`。
URL 实测公开：`curl -sIL ... -o /dev/null -w '%{http_code}'` → **200**。

当前镜像里**没有**这个固件（`out/quectel-pi-h1/flash/rootfs/lib/firmware/qcom/qcm6490/`
只有 a660_zap / adsp / cdsp / wpss / qupv3fw 等，`find -iname '*CAMERA*'` 无命中）。

## 证据 5：用户态预编译包公开可下

`le2.1/meta-qcom/dynamic-layers/openembedded-layer/recipes-multimedia/camx/camxlib-kodiak_1.0.35.bb`
（`PBT_BUILD_DATE=260825`，`PBT_BRANCH=master`，路径 `prebuilt_yocto_master/`）：

| tarball | 大小 | 说明 |
|---|---|---|
| `camxlib-kodiak_1.0.35_armv8-2a.tar.gz` | 110 462 988 | camxlib 公共库 |
| `camx-kodiak_1.0.35_armv8-2a.tar.gz` | 24 635 991 | CamX 引擎 |
| `chicdk-kodiak_1.0.35_armv8-2a.tar.gz` | 74 603 687 | CHI-CDK：sensor 模块 + tuning |
| `camxtest-kodiak_1.0.35_armv8-2a.tar.gz` | 11 599 117 | 测试程序 |

四个都实测 HTTP 200。`chicdk` 解包后 188 个条目（162 个 `.so` + `.bin`），
装在 `/usr/lib/camx/kodiak/camera/`。**不含头文件**。

CamX 与 SoC 无关的部分已在 Debian 仓库里：`qti-camera-server 1.0.6`（QMMF，
`Source: qti-camera-service`），`Recommends: camx-server-runtime-all | camx-server-runtime-any`。
`libcamx-dev 1.0.32`（non-free，94 KB）只有 camera3 HAL 头（`camx-v1`/`camx-v2`），
**没有 CHI-CDK / sensor 开发头**。

## 证据 6：QLI Debian 仓库为什么"看起来没有 QCS6490 相机"

```bash
grep -ci kodiak /tmp/qli_pkgs.txt   # 0
```

QLI Debian 仓库里的 camx 包只有 `camx-firmware-glymur` / `camx-firmware-hamoa`、
`camx-glymur` / `camx-hamoa`、`camx-server-runtime-all`（→ 只解析出 `libcamx-hamoa1`）。
**kodiak（QCS6490）的 CamX 只以 Yocto 包名存在**（`camxlib-kodiak` 等），
Debian 侧从未 port 成包。所以缺口不是"高通的 QCS6490 没有 CamX"，而是
"Debian 包装没做"，二进制本身是现成且公开的。

## 证据 7：IMX219 是硬缺口

`chicdk-kodiak` 现成 sensor（`tar tzf chicdk-kodiak.tgz | grep com.qti.sensor`）：

```
cmk_imx577  imx476  imx481  imx586  imx686  ov9282  s5k3m5
max9296a_ar0231(GMSL)  imx415(GMSL openkit)
```

`imx219` 命中 **0**。CamX 的 sensor 是三件二进制：

| 文件 | 内容 |
|---|---|
| `com.qti.sensor.<name>.so` | CHI sensor 库 |
| `com.qti.sensormodule.<vendor>_<sensor>.bin` | sensor 驱动数据 |
| `com.qti.tuned.<platform>_<vendor>_<sensor>.bin` | ISP tuning |

`strings com.qti.sensormodule.sunny_imx586.bin`（479865 字节）：

```
QTI Chromatix Header
Parameter Parser V7.4.1 (8cca6579)
com.qti.sensormodule.sunny_imx586
sensorDriverData / camxsensordriver.xsd
slaveInfo regAddrInfo resolutionInfo exposureControlInfo
streamOnSettings streamOffSettings groupHoldOn/OffSettings
masterSettings slaveSettings
```

即寄存器序列 + 曝光时序 + chromatix 调校，由高通私有工具从 XML 编译成 `.bin`。
公开渠道拿不到生成工具，也拿不到 CHI-CDK 头：

```bash
for r in camera-chi camera-chi-cdk camera-sensor camx; do
  git ls-remote --heads https://github.com/qualcomm-linux/$r   # 全部无输出
done
# camera-driver（内核驱动）和 camera-service（QMMF，闭源预编译）存在
```

现有 tuning 只有：`com.qti.tuned.default`、`kodiak_cmk_imx577`、
`kodiak_sunny_imx481/586/s5k3m5`、`kodiak_truly_imx476`。

## 缺口与工作量分级

| 环节 | 状态 | 落到本 SDK 要做什么 |
|---|---|---|
| 内核驱动 | 公开源码 + QLI contrib deb | camx-dkms 对着 `linux-headers-$KVER` 编（内核 ≥6.16 ✓） |
| 设备树 | 源码树已有 | 板级 DTS `#include "qcs6490-camera.dtsi"` + 抄 rb3gen2 sensor dtsi + 关 `&camss` |
| 固件 | 公开 tarball | `CAMERA_ICP_170.elf` 打 deb 进 `local-repo`（vendor deb 通道） |
| 用户态 | 公开 tarball | camxlib/camx/chicdk/camxtest-kodiak 打 deb 进 `local-repo` |
| 相机服务 | Debian 仓库已有 | 装 `qti-camera-server` |
| **sensor** | **imx219 无二进制** | 需高通/Quectel 提供 sensor XML + tuning，或换已支持型号 |

两条路线：

- **D1：换用 CamX 已支持的 sensor**（imx577 / ov9282 / imx586 / imx476 …）→
  全流程可控、全部公开件；难点变成硬件侧（Pi H1 的 CSI0/CSI1 与连接器接哪个模组、
  供电与 GPIO 按原理图对齐）。
- **D2：坚持 IMX219** → 卡在 sensor 驱动 XML + chromatix tuning，
  没有厂商支持的话不可自闭环。

## 未验证（明确列出）

1. `camx-dkms` 能否对着我们的 7.2 内核真正编过（`msm_ion` 引用、6.17 分支）——未编译。
2. `qcs6490-camera.dtsi` 加进 Pi H1 DTS 后能否 probe（点位/供电/CCI 与 camss 的地址冲突）——未上板。
3. `qti-camera-server` 与 kodiak 预编译库的运行时依赖是否齐全（glibc/依赖版本）——未装。
4. Pi H1 的 CSI0/CSI1 实际对应哪个 csiphy、CAM_I2C0/1 是 QUP I2C 还是 CCI、
   CAM_GPIO20/21 极性与供电轨——原理图 PDF 文本层未能可靠还原，需人工核对 sheet 3/10。
5. D1 路线所需的模组硬件（是否买得到对应 sensor 模组、排线定义）——未调研。

## 复现命令

```bash
# QLI 仓库索引（live）
curl -sL "https://deb.debusine.qualcomm.com/qualcomm/qli/dists/trixie/main/binary-arm64/Packages.xz"      -o /tmp/main.xz
curl -sL "https://deb.debusine.qualcomm.com/qualcomm/qli/dists/trixie/contrib/binary-arm64/Packages.xz"   -o /tmp/contrib.xz
curl -sL "https://deb.debusine.qualcomm.com/qualcomm/qli/dists/trixie/non-free/binary-arm64/Packages.xz"  -o /tmp/nonfree.xz
xz -dc /tmp/main.xz | grep -A20 "^Package: camx-dkms$"      # contrib 里
xz -dc /tmp/main.xz | grep -c "^Package:"                    # 2026-12-16 为 593

# camx-dkms 源码
curl -sL "https://deb.debusine.qualcomm.com/qualcomm/qli/pool/contrib/c/camx-dkms/camx-dkms_1.0.13-0qli1~bpo13+1_arm64.deb" -o /tmp/camx.deb
dpkg-deb -x /tmp/camx.deb /tmp/camxsdk && grep -E "SUPPORTED_TARGETS|KERNEL_MIN|camera_qcm6490" /tmp/camxsdk/usr/src/camx-1.0.13/dkms.conf

# 固件 / 用户态（公开）
B=https://qartifactory-edge.qualcomm.com/artifactory/qsc_releases/software/chip/component/camx.qclinux.0.0
curl -sIL $B/260209.1/prebuilt_yocto/camxfirmware-kodiak_1.0.7_armv8-2a.tar.gz | head -3
curl -sL  $B/260825/prebuilt_yocto_master/chicdk-kodiak_1.0.35_armv8-2a.tar.gz -o /tmp/chicdk.tgz
tar tzf /tmp/chicdk.tgz | grep -oE "com\.qti\.sensor\.[a-z0-9_]+" | sort -u   # 无 imx219

# 我们自己的 CamX DTB
tar xzf out/quectel-pi-h1/dtbs.tar.gz qcom/qcs6490-rb3gen2-vision-mezzanine-camx.dtb -O > /tmp/camx.dtb
dtc -I dtb -O dts /tmp/camx.dtb | grep -oE 'compatible = "[^"]*"' | sort | uniq -c | grep -i cam
```

## 本次调研产生的临时文件（都不在仓库内）

`/tmp/camx-dkms.deb`、`/tmp/camxsdk/`、`/tmp/chicdk-kodiak.tgz`、`/tmp/chicdk.list`、
`/tmp/chk/`、`/tmp/camx.dtb`、`/tmp/camx.dts`、`/tmp/qli_*`、`/tmp/q_*`、`/tmp/libcamx-dev.deb`

清理：`rm -rf /tmp/camxsdk /tmp/chk /tmp/camx-dkms.deb /tmp/chicdk-kodiak.tgz /tmp/chicdk.list /tmp/camx.dtb /tmp/camx.dts /tmp/qli_* /tmp/q_* /tmp/libcamx-dev.deb`

## 下一步（未执行，等决定）

1. 最便宜的一步：`camx-dkms` 对着 `out/quectel-pi-h1/kernel/obj` 编一次，
   验证内核侧不堵（约几分钟，不动镜像）。
2. 若内核过：给板级 DTS 加 CamX dtsi + 一个已支持 sensor 的节点，验 probe + `media-ctl -p`。
3. 若 IMX219 是硬需求：先找 Quectel/高通确认能否提供 imx219 的 sensor 驱动与 tuning。
