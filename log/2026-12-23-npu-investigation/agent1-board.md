# 任务A：板端 NPU/FastRPC 实测报告（设备 ebaf82c6）

日期：2026-12-23
执行者：agent1
范围：只读调查（仅通过 adb 操作设备 ebaf82c6，只写板端 `/tmp`，未装包、未改板子文件系统）。

---

## 1) 板子 SoC / 内核 / 发行版

命令：
```bash
adb devices -l
adb -s ebaf82c6 shell 'uname -a; cat /etc/os-release; cat /sys/class/socinfo/soc_id; cat /sys/devices/soc0/machine; cat /proc/device-tree/model; cat /proc/device-tree/compatible'
```

原始输出：
```
List of devices attached
ebaf82c6               device usb:4-2.2 transport_id:19

Linux debian 7.2.0-qcom-next-20260826 #19quecpih1 SMP PREEMPT Wed Dec 23 03:48:36 UTC 2026 aarch64 GNU/Linux
PRETTY_NAME="Debian GNU/Linux 13 (trixie)"
NAME="Debian GNU/Linux"
VERSION_ID="13"
VERSION="13 (trixie)"
VERSION_CODENAME=trixie
DEBIAN_VERSION_FULL=13.8
ID=debian
HOME_URL="https://www.debian.org/"
SUPPORT_URL="https://www.debian.org/support"
BUG_REPORT_URL="https://bugs.debian.org/"

QCS6490
Quectel Pi H1 
quectel,pi-h1 qcom,qcs6490-idp qcom,qcm6490 qcom,qcs6490
```

---

## 2) CDSP/ADSP remoteproc 状态

命令：
```bash
adb -s ebaf82c6 shell 'ls -l /sys/class/remoteproc/; for d in /sys/class/remoteproc/remoteproc*; do echo "== $d"; cat $d/name; cat $d/state; cat $d/firmware; done; dmesg | grep -iE "cdsp|adsp|fastrpc|remoteproc|q6v5|pil" | tail -100'
adb -s ebaf82c6 shell 'journalctl -b -k --no-pager | grep -iE "cdsp|adsp|q6v5|fastrpc|remoteproc" | head -40'
```

原始输出（sysfs）：
```
lrwxrwxrwx 1 root root 0 Apr 14  2026 remoteproc0 -> ../../devices/platform/soc@0/4080000.remoteproc/remoteproc/remoteproc0
lrwxrwxrwx 1 root root 0 Apr 14  2026 remoteproc1 -> ../../devices/platform/soc@0/3700000.remoteproc/remoteproc/remoteproc1
lrwxrwxrwx 1 root root 0 Apr 14  2026 remoteproc2 -> ../../devices/platform/soc@0/a300000.remoteproc/remoteproc/remoteproc2
== /sys/class/remoteproc/remoteproc0
modem
offline
qcom/qcs6490/modem.mbn
== /sys/class/remoteproc/remoteproc1
adsp
running
qcom/qcs6490/adsp.mbn
== /sys/class/remoteproc/remoteproc2
cdsp
running
qcom/qcs6490/cdsp.mbn
```

dmesg 中 adsp(3700000) 周期刷屏（每约 3 秒一条）：
```
[  720.195721] qcom_q6v5_pas 3700000.remoteproc: Handover signaled, but it already happened
[  723.203057] qcom_q6v5_pas 3700000.remoteproc: Handover signaled, but it already happened
... (持续到 [ 1037.052217] 等，dmesg 中大量重复)
```

启动阶段日志（journalctl -b -k）：
```
remoteproc remoteproc0: modem is available
remoteproc remoteproc1: adsp is available
remoteproc remoteproc2: cdsp is available
remoteproc remoteproc2: powering up cdsp
remoteproc remoteproc1: powering up adsp
remoteproc remoteproc2: Booting fw image qcom/qcs6490/cdsp.mbn, size 3641344
remoteproc remoteproc1: Booting fw image qcom/qcs6490/adsp.mbn, size 12111452
qcom_q6v5_pas a300000.remoteproc: Handover signaled, but it already happened
remoteproc remoteproc2: remote processor cdsp is now up
qcom_q6v5_pas 3700000.remoteproc: Handover signaled, but it already happened
remoteproc remoteproc1: remote processor adsp is now up
platform a300000.remoteproc:glink-edge:fastrpc:compute-cb@1: Adding to iommu group 21
platform a300000.remoteproc:glink-edge:fastrpc:compute-cb@2: Adding to iommu group 22
...
qcom,fastrpc 3700000.remoteproc:glink-edge.fastrpcglink-apps-dsp.-1.-1: assigned reserved memory node adsp-rpc-remote-heap
remoteproc remoteproc0: powering up modem
remoteproc remoteproc0: Direct firmware load for qcom/qcs6490/modem.mbn failed with error -2
remoteproc remoteproc0: request_firmware failed: -2
```
保留内存：`cdsp-secure-heap@81800000`(30 MiB)、`adsp@86100000`(40 MiB)、`cdsp@88900000`(30 MiB)、`adsp-rpc-remote-heap`(8 MiB)。

rpmsg 端点（两者 glink-edge 均存在）：
```
/sys/bus/rpmsg/devices:
3700000.remoteproc:glink-edge.adsp_apps.-1.-1
3700000.remoteproc:glink-edge.fastrpcglink-apps-dsp.-1.-1
3700000.remoteproc:glink-edge.IPCRTR.-1.-1
... rpmsg_ctrl.0.0 等
a300000.remoteproc:glink-edge.cdsprmglink-apps-dsp.-1.-1
a300000.remoteproc:glink-edge.cvp-glink-apps-dsp.-1.-1
a300000.remoteproc:glink-edge.fastrpcglink-apps-dsp.-1.-1
a300000.remoteproc:glink-edge.IPCRTR.-1.-1
a300000.remoteproc:glink-edge.LOOPBACK_CTL_CDSP.-1.-1
```
相关模块：`fastrpc`、`qcom_q6v5_pas`、`qcom_q6v5`、`qcom_sysmon`、`qcom_glink_smem`、`qcom_pil_info`、`mdt_loader`、`pdr_interface`、`rpmsg_char`、`rpmsg_ctrl`。

---

## 3) 固件文件

命令：
```bash
adb -s ebaf82c6 shell 'ls -la /lib/firmware/qcom/qcs6490/; find /lib/firmware/qcom -maxdepth 2 -iname "*cdsp*" -o -maxdepth 2 -iname "*adsp*"; md5sum /lib/firmware/qcom/qcs6490/cdsp.mbn /lib/firmware/qcom/qcm6490/cdsp.mbn /lib/firmware/qcom/qcs6490/cdspr.jsn'
```

原始输出（`/lib/firmware/qcom/qcs6490/`）：
```
lrwxrwxrwx 1 root root    23 Dec 13 20:19 a660_zap.mbn -> ../qcm6490/a660_zap.mbn
lrwxrwxrwx 1 root root    19 Oct 29 02:00 adsp.mbn -> ../qcm6490/adsp.mbn
lrwxrwxrwx 1 root root    20 Oct 29 02:00 adspr.jsn -> ../qcm6490/adspr.jsn
lrwxrwxrwx 1 root root    20 Oct 29 02:00 adsps.jsn -> ../qcm6490/adsps.jsn
lrwxrwxrwx 1 root root    21 Oct 29 02:00 adspua.jsn -> ../qcm6490/adspua.jsn
lrwxrwxrwx 1 root root    22 Oct 29 02:00 battmgr.jsn -> ../qcm6490/battmgr.jsn
lrwxrwxrwx 1 root root    19 Oct 29 02:00 cdsp.mbn -> ../qcm6490/cdsp.mbn
lrwxrwxrwx 1 root root    20 Oct 29 02:00 cdspr.jsn -> ../qcm6490/cdspr.jsn
lrwxrwxrwx 1 root root    50 Dec 13 20:19 QCS6490-Radxa-Dragon-Q6A-tplg.bin -> radxa/dragon-q6a/QCS6490-Radxa-Dragon-Q6A-tplg.bin
...
lrwxrwxrwx 1 root root    22 Dec 13 20:19 qupv3fw.elf -> ../qcm6490/qupv3fw.elf
lrwxrwxrwx 1 root root    43 Dec 13 20:19 wpss.mbn -> ../../ath11k/WCN6750/hw1.0/qcm6490/wpss.mbn
```
注意：`qcs6490/` 下没有 cdsp 实体文件，`cdsp.mbn`/`cdspr.jsn` 都是软链到 `../qcm6490/`。

实际文件：
```
-rw-r--r-- 1 root root 3641344 Oct 29 02:00 /lib/firmware/qcom/qcm6490/cdsp.mbn
lrwxrwxrwx 1 root root      18 Oct 29 02:00 /lib/firmware/qcom/qcm6490/cdspr.jsn -> ../eliza/cdspr.jsn
1e19c398564a31f76bbe0aabe62e325f  /lib/firmware/qcom/qcs6490/cdsp.mbn
1e19c398564a31f76bbe0aabe62e325f  /lib/firmware/qcom/qcm6490/cdsp.mbn
49003ffcd10ec16dee11caad22b11b42  /lib/firmware/qcom/qcs6490/cdspr.jsn
```
另有 `/lib/firmware/qcom/qcs6490/radxa/dragon-q6a/cdsp.mbn` 等其它板级副本存在。固件存在且被 remoteproc 成功加载。

---

## 4) FastRPC 用户态

命令：
```bash
adb -s ebaf82c6 shell 'dpkg -l | grep -iE "fastrpc|hexagon|qcom|qnn|snpe"; which fastrpc_test; ls -la /usr/bin/*fastrpc*; ldconfig -p | grep -iE "fastrpc|cdsprpc|adsprpc"; ls /usr/lib/aarch64-linux-gnu | grep -iE "cdsprpc|adsprpc|fastrpc"; ls -la /dev/fastrpc*; ls -la /usr/lib/dsp /usr/lib/rfsa /usr/share/qcom'
```

关键输出：
```
ii  fastrpc-support       1.0.10-1qli1~bpo13+1   arm64  Qualcomm FastRPC - support daemons and udev rules
ii  fastrpc-tests         1.0.10-1qli1~bpo13+1   arm64  Qualcomm FastRPC - test programs
ii  libfastrpc1           1.0.10-1qli1~bpo13+1   arm64  Qualcomm FastRPC and library
ii  firmware-qcom-dsp     0~20261019-1~bpo13+1   all    Binary firmware for DSP on Qualcomm SoCs
ii  firmware-qcom-soc     20261019-1~bpo13+1     all    Binary firmware for Qualcomm SoCs
ii  hexagon-dsp-binaries  0~20261019-1~bpo13+1  all    Hexagon DSP binaries and libraries
ii  hexagon-dsp-binaries-qualcomm-qcm6490-idp  0~20261019-1~bpo13+1  all
... (以及 elfiza/glymur/hawi/kaanapali/qcs615/qcs8300/sa8775p/sm8750/shikra/thundercomm/rb3gen2/radxa-dragon-q6a 等全套 hexagon-dsp-binaries-*)
ii  camx-modules-7.2.0-qcom-next-20260826      1.0.6  arm64
ii  quectel-pi-h1-vendor  17+7.2.0-qcom-next-20260826-19quecpih1  arm64
(未发现 qnn / snpe 包)

/usr/bin/fastrpc_test
-rwxr-xr-x 1 root root 68368 Dec  1 00:30 /usr/bin/fastrpc-healthcheck
-rwxr-xr-x 1 root root 67856 Dec  1 00:30 /usr/bin/fastrpc_test

ldconfig -p:
        libcdsprpc.so.1 (libc6,AArch64) => /lib/aarch64-linux-gnu/libcdsprpc.so.1
        libadsprpc.so.1 (libc6,AArch64) => /lib/aarch64-linux-gnu/libadsprpc.so.1
/usr/lib/aarch64-linux-gnu: libadsprpc.so.1, libadsprpc.so.1.0.0, libcdsprpc.so.1, libcdsprpc.so.1.0.0, fastrpc_test/

ls -la /dev/fastrpc*:
crw-r----- 1 root fastrpc 10, 264 Apr 14  2026 /dev/fastrpc-adsp
crw-r----- 1 root fastrpc 10, 263 Apr 14  2026 /dev/fastrpc-cdsp
crw------- 1 root root    10, 262 Apr 14  2026 /dev/fastrpc-cdsp-secure

/usr/lib/rfsa/adsp:
total 8468
-rwxr-xr-x 1 root root 3091896 Dec 23 18:04 bm2n08.bin
-rwxr-xr-x 1 root root 5566756 Dec 23 18:04 libbitml_nsp_v2_skel.so
（dpkg -S 归属 camx-1.7-runtime）

/usr/lib/dsp: No such file or directory
/usr/share/qcom: No such file or directory
```

DSP 库真实位置（hexagon-dsp-binaries）：
```
/usr/share/hexagon-dsp/conf.d/*.yaml（每个板型一个 yaml）
/usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/adsp/  (fastrpc_shell_0, CFCM.so.1, libsns_*_skel.so, libsysmon*_skel.so, SAPlusCmnModule.so.1, ...)
/usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/cdsp/  (fastrpc_shell_3, fastrpc_shell_unsigned_3, example_image.so, libbenchmark_skel.so, libc++.so.1, libc++abi.so.1, libcvpdsp_2_1.so, libhcp_rpc_skel.so, libloadalgo_skel.so, libstabilitydomain_skel.so, libsysmon*_skel.so, libvpp_svc_skel.so, ubwcdma_dynlib.so, ...)
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/{adsp,cdsp}
/usr/share/hexagon-dsp/qcs6490/Thundercomm/RB3gen2/dsp/{adsp,cdsp}
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/{adsp,cdsp}
```
qcm6490-idp 的 yaml 内容：
```
machines:
  Qualcomm Technologies, Inc. QCM6490 IDP:
    DSP_LIBRARY_PATH: qcm6490/Qualcomm/QCM6490-IDP/dsp
```
板子 `/proc/device-tree/model` = `Quectel Pi H1`，**不在任何 yaml 的 machine 列表里**。

服务与 udev：
```
systemctl list-units "*rpcd*": adsprpcd.service active running, adsprpcd_audiopd.service active running, cdsprpcd.service active running

cdsprpcd.service journal（关键行）:
fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
fastrpc_apps_user.c:4788: fastrpc_apps_user_init done. default domain:3
fastrpc_apps_user.c:4909: multidsplib_env_init: libcdsprpc.so loaded
fastrpc_apps_user.c:1992: remote_handle_open: Successfully opened handle ... for adsp_default_listener on domain 100000 (spawn time 24668 us, load time 4497 us)
log_config.c:472:file_watcher_thread: Couldn't find file cdsprpcd.farf, errno (Success) at /usr/share/hexagon-dsp/hexagon/v68;;/usr/lib/rfsa/adsp;/usr/lib/dsp;
```
udev 规则 `59-fastrpc-remoteproc.rules`（自动拉起 offline 的 adsp/cdsp/slpi）与 `60-fastrpc.rules`（节点属主 root:fastrpc 0640、绑定 cdsprpcd/adsprpcd 服务）已在 `/usr/lib/udev/rules.d/` 安装。

---

## 5) 实测 fastrpc_test

### 5.1 用法/帮助

命令：
```bash
adb -s ebaf82c6 shell 'fastrpc_test --help; fastrpc-healthcheck --help'
```
输出：
```
fastrpc_test: invalid option -- '-'
Usage:
    fastrpc_test [-d domain] [-U unsigned_PD] [-t target] [-a arch_version]

Options:
-d domain: Run on a specific domain.
    0: Run the example on ADSP
    1: Run the example on MDSP
    2: Run the example on SDSP
    3: Run the example on CDSP
    4: Run the example on CDSP1
    5: Run the example on GDSP0
    6: Run the example on GDSP1
        Default Value: 3(CDSP) for targets having CDSP.
-U unsigned_PD: Run on signed or unsigned PD.
    0: Run on signed PD.
    1: Run on unsigned PD.
        Default Value: 1
-t target: Specify the target platform (android or linux).
    Default Value: linux
-a arch_version: Specify the architecture version (v68 or v75).
    Default Value: v68
RC=255

fastrpc-healthcheck 用法:
Usage: fastrpc-healthcheck [OPTIONS]
Options:
  -l, --lib-path DSP:PATH   Add library search path for specific DSP (repeatable)
  -h, --help                Show this help message
DSP names: ADSP, CDSP, CDSP1, GDSP0, GDSP1, MDSP, SDSP
ENV: DSP_LIBRARY_PATH (global for all DSPs)
```

### 5.2 默认运行（失败）

命令：
```bash
adb -s ebaf82c6 shell 'cd /tmp; fastrpc_test > /tmp/fr_default.out 2>&1; echo "RC=$?"; cat /tmp/fr_default.out'
```
输出（RC=3）：
```
Error occurred with selector FARF_RUNTIME (id: 0): -2147482112
Error occurred with selector MEM (id: 1): -2147482112
Error occurred with selector PERF (id: 2): -2147482112
ERROR 0x80000600: Unable to create FastRPC session on domain 3
Exiting...
Test FAILED
Please look at the mini-dm logs or the adb logcat logs for DSP output
[FAIL] libmultithreading.so (error code: 0x80000600)

ERROR 0x80000600: Unable to create FastRPC session on domain 3
hap_example function FAILED
...
[FAIL] libhap_example.so (error code: 0x80000600)

Allocate 4000 bytes from ION heap
Creating sequence of numbers from 0 to 999
Compute sum on domain 3
Retry attempt unsuccessful. Timing out....
ERROR 0x80000600: Failed to compute sum on domain 3
ERROR 0x80000600: Failed to find max on domain 3
[FAIL] libcalculator.so (error code: 0x80000600)

========================================
Test Summary:
  Total tests run:    3
  Passed:             0
  Failed:             3
  Skipped:            0
========================================
RESULT: 3 test(s) FAILED
```

同样 `-d 3 -U 0`（signed PD）默认路径也失败（同上）；`-d 0`（ADSP）默认路径也失败（同上，domain 0）。

### 5.3 失败点定位（strace）

命令：
```bash
adb -s ebaf82c6 shell 'cd /tmp; strace -f -e trace=openat,ioctl,mmap,write -o /tmp/fr.strace fastrpc_test -d 3 -U 1 -t linux; echo RC=$?; grep -E "fastrpc|FASTRPC|dma_heap|ioctl" /tmp/fr.strace | tail -60'
```
关键输出：
```
openat("/dev/dma_heap/system", O_RDONLY|O_CLOEXEC) = 4
openat("/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 10
ioctl(10, FASTRPC_IOCTL_GET_DSP_INFO, ...) = 0
ioctl(4, DMA_HEAP_IOCTL_ALLOC, ...) = 0
openat("/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 10
ioctl(10, FASTRPC_IOCTL_GET_DSP_INFO, ...) = 0
openat("fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT
openat("/usr/lib/rfsa/adsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT
openat("/usr/lib/rfsa/adsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT
openat("/usr/lib/dsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT
openat("/usr/lib/dsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT
openat("/vendor/dsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT
openat("/vendor/dsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT
openat("fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT
... /usr/lib/rfsa/adsp/... /usr/lib/dsp/... /vendor/dsp/... 全部 ENOENT
ioctl(10, FASTRPC_IOCTL_INIT_CREATE, 0xffffc1360130) = 18446744071562069504   # 失败（库返回 -0x80000100）
```
结论：设备节点/权限/DMA heap 都正常，失败点是 `FASTRPC_IOCTL_INIT_CREATE`，直接原因是 libfastrpc 在其固定搜索路径里找不到 `fastrpc_shell_unsigned_3`（及后续 skel `.so`）。没有任何内核 dmesg 报错（运行前后 dmesg delta 为空）。

尝试用环境变量修正搜索路径（均无效，strace 显示仍未搜索目标路径）：
```bash
DSP_LIBRARY_PATH=/usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp  fastrpc_test -d 3   # 仍失败
# 试了 4 种写法（.../dsp、.../dsp/cdsp、带尾斜杠、大写 CDSP）—— strace 中 grep hexagon-dsp 计数都是 105（仅来自二进制默认字符串，未实际 openat）
ADSP_LIBRARY_PATH=/usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/cdsp strace ...      # 仍只搜索默认路径，未搜索 hexagon-dsp
```
（libcdsprpc 二进制里同时含 `DSP_LIBRARY_PATH`、`ADSP_LIBRARY_PATH` 字符串，以及 `/sys/firmware/devicetree/base/model` 读取逻辑；实际 machine 映射来自 `/usr/share/hexagon-dsp/conf.d/*.yaml`，`Quectel Pi H1` 未命中，故 `DSP_LIBRARY_PATH` 未注入。）

`fastrpc-healthcheck -l CDSP:/usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/cdsp`：
```
DSP firmware path : /lib/firmware/
DSP build ID      : N/A
DSP dynamic libs path : N/A
DMA-BUF Heap Support:
System heap -> available
DSP Summary:
DSP      State      SignedPD  UnsignedPD* FastRPC Support
---------------------------------------------------------------------------------
ADSP     Online     No        No          No (Missing DSP modules)
CDSP     Online     No        No          No (Missing shell build ID)

* If Unsigned PD not supported, needs signing to run
HC_RC=0
```

### 5.4 加入搜索路径后（只写 /tmp）→ CDSP 全部 PASS

命令：
```bash
adb -s ebaf82c6 shell '
mkdir -p /tmp/frdsp
ln -sf /usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/cdsp/* /tmp/frdsp/
ln -sf /usr/share/fastrpc_test/v68/* /tmp/frdsp/
ln -sf /usr/lib/aarch64-linux-gnu/fastrpc_test/* /tmp/frdsp/
cd /tmp/frdsp && fastrpc_test -d 3 -U 1 -t linux; echo "RC=$?"'
```
输出（RC=0）：
```
Test PASSED
Please look at the mini-dm logs or the adb logcat logs for DSP output
[PASS] libmultithreading.so

Demonstrating FARF run-time logging
hap_example function PASSED
...
[PASS] libhap_example.so

Allocate 4000 bytes from ION heap
Creating sequence of numbers from 0 to 999
Compute sum on domain 3
Call calculator_sum on the DSP
Sum = 499500
Call calculator_max on the DSP
Max value = 999
[PASS] libcalculator.so

========================================
Test Summary:
  Total tests run:    3
  Passed:             3
  Failed:             0
  Skipped:            0
========================================
RESULT: All applicable tests PASSED
```
Signed PD（`-U 0`）同样 3/3 PASS：
```
fastrpc_test -d 3 -U 0 -t linux
...
Test Summary: Total 3 / Passed 3 / Failed 0
RESULT: All applicable tests PASSED
```

成功后 dmesg 尾部出现（CDSP 计算通道确实被使用）：
```
[ 1439.942977] qcom,fastrpc-cb a300000.remoteproc:glink-edge:fastrpc:compute-cb@2: unmmap	pt 0x2ff000000 ERROR
[ 1448.762427] qcom,fastrpc-cb a300000.remoteproc:glink-edge:fastrpc:compute-cb@2: unmmap	pt 0x2ff000000 ERROR
```
（同时间段还有 camera_qcm6490 卸载的调用栈日志，与 fastrpc 无关。）

### 5.5 附：ADSP 域测试

```
cd /tmp/fradsp（软链 qcm6490/.../dsp/adsp/* + fastrpc_test/v68/* + fastrpc_test/*）
fastrpc_test -d 0 -U 1 -t linux   -> FAIL (ERROR 0x80000600: Unable to create FastRPC session on domain 0)
  （adsp 目录只有 fastrpc_shell_0，无 fastrpc_shell_unsigned_0）
fastrpc_test -d 0 -U 0 -t linux   -> PASS 3/3
  [PASS] libcalculator.so; Sum=499500; Max=999; RESULT: All applicable tests PASSED
```

### 5.6 healthcheck（/tmp/frdsp 下）
```
DSP      State      SignedPD  UnsignedPD* FastRPC Support
---------------------------------------------------------------------------------
ADSP     Online     No        No          No (Missing DSP modules)
CDSP     Online     No        No          No (Missing DSP modules)
```

---

## 6) 板子网络

命令：
```bash
adb -s ebaf82c6 shell 'cat /etc/apt/sources.list.d/*.sources; ping -c 2 -W 3 deb.debian.org; ip route; ip addr show; which curl wget python3 nc openssl'
adb -s ebaf82c6 shell 'wget -T 8 -S --spider https://deb.debusine.qualcomm.com/qualcomm/qli/dists/trixie/Release'
adb -s ebaf82c6 shell 'python3 -c "import urllib.request; ... deb.debusine..."; python3 -c "... deb.debian.org ..."'
adb -s ebaf82c6 shell 'apt-cache policy fastrpc-tests libfastrpc1'
```
配置源：`debian.sources`(deb.debian.org trixie/trixie-updates/backports)、`debian-backports.sources`、`qli.sources`(`https://deb.debusine.qualcomm.com/qualcomm/qli` trixie main contrib non-free non-free-firmware)。`curl` 未装，`wget`/`python3`/`nc`/`openssl` 可用。

原始输出：
```
PING debian.map.fastlydns.net (151.101.130.132) 56(84) bytes of data.
64 bytes from 151.101.130.132: icmp_seq=1 ttl=51 time=76.5 ms
64 bytes from 151.101.130.132: icmp_seq=2 ttl=51 time=75.7 ms
2 packets transmitted, 2 received, 0% packet loss

default via 192.168.3.1 dev eth0 proto dhcp src 192.168.3.114 metric 100
eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> ... inet 192.168.3.114/24
wlan0: <NO-CARRIER,BROADCAST,MULTICAST,UP> ... DOWN

wget --spider https://deb.debusine.qualcomm.com/qualcomm/qli/dists/trixie/Release:
Resolving deb.debusine.qualcomm.com ... 16.148.186.118, 44.242.70.168
Connecting to ...:443... connected.
HTTP/1.1 302 Found -> Location: https://s3.us-west-2.amazonaws.com/debusine-prod-filestore/... (S3)

python3 urllib:
deb.debusine.qualcomm.com/qualcomm/qli/dists/trixie/Release -> HTTP 200 3929 bytes
deb.debian.org/debian/dists/trixie/Release -> HTTP 200 138611 bytes

apt-cache policy fastrpc-tests libfastrpc1:
  Installed: 1.0.10-1qli1~bpo13+1
  Candidate: 1.0.10-1qli1~bpo13+1
  Version table:
 *** 1.0.10-1qli1~bpo13+1 1000
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
        100 /var/lib/dpkg/status
     1.0.10-1~bpo13+1 900
        100 http://deb.debian.org/debian trixie-backports/contrib arm64 Packages
```
（未执行 `apt-get update`/`install`；`apt-cache policy` 读本地缓存/已有列表。）

---

## 结论

1. 板子 SoC = QCS6490（Quectel Pi H1），Debian 13 trixie，内核 `7.2.0-qcom-next-20260826 #19quecpih1`。
2. 固件齐全且加载成功：`remoteproc2 = cdsp`、`remoteproc1 = adsp` 均 `running`；`/lib/firmware/qcom/qcs6490/cdsp.mbn` 软链到 `../qcm6490/cdsp.mbn`（md5 `1e19c398564a31f76bbe0aabe62e325f`）；`modem` 离线因缺 `modem.mbn`（与 FastRPC 无关，udev 规则明确不匹配 modem）。
3. FastRPC 用户态完整：fastrpc-support/fastrpc-tests/libfastrpc1 已装，`libcdsprpc.so.1`/`libadsprpc.so.1` 与 `/dev/fastrpc-{cdsp,adsp,cdsp-secure}` 正常，`cdsprpcd`/`adsprpcd`/`adsprpcd_audiopd` 运行中。
4. 默认 `fastrpc_test` 失败（3/3 FAIL, RC=3, error `0x80000600`），**不是固件/权限/库缺失/签名问题**：strace 证明失败在 `FASTRPC_IOCTL_INIT_CREATE`，原因是 libfastrpc 搜索路径不含 `/usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/{cdsp,adsp}`，找不到 `fastrpc_shell_3`/`fastrpc_shell_unsigned_3`/skel `.so`。根因是 hexagon-dsp-binaries 的 yaml 按 `/sys/firmware/devicetree/base/model` 匹配，只列了 `Qualcomm Technologies, Inc. QCM6490 IDP` 等，不包含本板 model `Quectel Pi H1`，导致 `cdsprpcd` 日志报 `No DSP library path found for machine [Quectel Pi H1]` 且 `DSP_LIBRARY_PATH` 未注入。
5. 把 hexagon-dsp 的 cdsp 库 + `/usr/share/fastrpc_test/v68/*` + `/usr/lib/aarch64-linux-gnu/fastrpc_test/*` 放入 cwd（仅 `/tmp/frdsp` 软链）后，`fastrpc_test -d 3` **3/3 PASS（unsigned PD `-U 1` 与 signed PD `-U 0` 都通过）**，Sum=499500，Max=999；ADSP `-d 0 -U 0` 也 3/3 PASS（ADSP 无 unsigned shell，`-U 1` 失败）。实测说明 CDSP/ADSP FastRPC 计算链路本身可用。
6. 待关注的旁支现象：adsp remoteproc(3700000) 每 ~3 秒刷 `Handover signaled, but it already happened`；成功后 CDSP 侧有 `compute-cb@2: unmmap pt 0x2ff000000 ERROR`；`fastrpc-healthcheck` 对 SignedPD/UnsignedPD 报 `No` 且报 `Missing shell build ID` / `Missing DSP modules`，与实际 signed/unsigned PD 都能跑的结果矛盾（诊断工具判断逻辑待核实）。
7. 网络可用（eth0 192.168.3.114，ping/HTTP 200 到 deb.debian.org 与 deb.debusine.qualcomm.com），未装包。
