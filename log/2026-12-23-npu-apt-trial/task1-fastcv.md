# 任务 1 — 通过 apt 从 QLI 源安装 FastCV/DSP 包并在板端实测（2026-12-23）

- 目标板：`ebaf82c6`（仅操作此设备；模型 `Quectel Pi H1`，compatible `quectel,pi-h1 qcom,qcs6490-idp qcom,qcm6490 qcom,qcs6490`，SoC QCS6490）
- 系统/内核：Debian GNU/Linux 13 (trixie) 13.8；`Linux debian 7.2.0-qcom-next-20260826 #19quecpih1 ... aarch64`
- 范围：apt 安装 3 个 QLI FastCV 包并运行 `fastcv_simple_test64`，建立 `/tmp/fcdsp` 软链目录，验证是否走 CDSP。
- 新装包保留未卸：`qcom-fastcv-binaries`、`qcom-fastcv-utils`、`libfastcvopt1`（均 `1.8.12-0qli1~bpo13+1`，来源 QLI `trixie/non-free`）。

## 关键结论摘要

1. `apt-get update` 成功；`apt-cache policy` 确认三个包均来自
   `https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free`，候选/安装版本
   `1.8.12-0qli1~bpo13+1`。`apt-get install -y qcom-fastcv-binaries qcom-fastcv-utils libfastcvopt1`
   成功（0 failed，3 newly installed，5,017 kB，33.8 MB 磁盘）。
2. `qcom-fastcv-binaries` 安装了各 SoC/板型的 FastCV DSP skel；qcm6490 路径为
   `/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/`，包含新装的
   `libdspCV_skel.so`、`libfastcvadsp.so`、`libfastcvdsp_skel.so`（另原有
   `fastrpc_shell_3`、`fastrpc_shell_unsigned_3` 等）。
   `qcom-fastcv-utils` 只装 `/usr/bin/fastcv_simple_test64`；
   `libfastcvopt1` 装 `libfastcvopt.so.1.8.0` 与 `fastcv/libfastcvdsp_stub.so.1.8.0`。
   `ldd` 显示测试程序依赖 `libfastcvopt.so.1`、`libfastcvdsp_stub.so.1`、`libcdsprpc.so.1`、glib 等，无缺失库。
3. `fastcv_simple_test64` 直接运行即通过：**退出码 0**，stdout 末尾
   `Results match, Deinterleave Test passed`；不需要 `/tmp/fcdsp` 软链也能通过。
   建立 `/tmp/fcdsp`（27 个软链：RB3gen2/cdsp 全部文件 + FastCV 库 + fastrpc_test 库）后，
   在 cwd=/tmp/fcdsp、以及 `DSP_LIBRARY_PATH`/`ADSP_LIBRARY_PATH=/tmp/fcdsp` 下重跑均同样
   `RC=0` PASS。
4. **但未验证到真正走 CDSP，实测证据显示本次为 CPU 模式**：
   - `fastcv_simple_test64` 反汇编确认它调用 `fcvSetOperationMode(3)`；下载
     `libfastcvopt-dev`（仅解包到 /tmp，未安装）头文件确认
     `FASTCV_OP_CPU_PERFORMANCE = 3`（`fastcv.h:176`）。扩展 DSP 模式是
     `FASTCV_OP_EXT_CDSP`（`fastcvExt.h`）。
   - strace（cwd=/tmp/fcdsp + `ADSP_LIBRARY_PATH`/`DSP_LIBRARY_PATH`）显示：
     仅打开 `/dev/fastrpc-adsp` 并执行 3 次 `FASTRPC_IOCTL_GET_DSP_INFO`；
     **没有**打开 `/dev/fastrpc-cdsp`，**没有** `FASTRPC_IOCTL_INIT_CREATE`，
     **没有**打开任何 skel / `fastrpc_shell*`；只 stat 了候选目录
     `/tmp/fcdsp/{cdsp,}`、`/usr/lib/rfsa/adsp/{cdsp,}`、`/usr/lib/dsp/{cdsp,}` 并读取 `conf.d/*.yaml`。
   - 运行前后 `dmesg | grep -iE "cdsp|adsp|fastrpc"`：31 行，`diff` 为 0；
     `journalctl -u cdsprpcd --no-pager -n 30` 前后 `diff` 也为 0（无新 cdsprpcd 日志）。
   - 客户端 syslog（journal）显示 FastRPC 只做了 `fastrpc_apps_user_init` ->
     `fastrpc_apps_user_deinit`，无 `remote_handle_open/invoke`；并告警
     `No DSP library path found for machine [Quectel Pi H1] in any configuration file`
     （conf.d 的 qcm6490 yaml 只映射 `Qualcomm Technologies, Inc. QCM6490 IDP`，
     没有 `Quectel Pi H1`；`ro.vendor.qti.soc_id Value 0`）。
   - 因此“PASS”只证明 FastCV CPU 路径可用；要用 CDSP 需要显式
     `FASTCV_OP_EXT_CDSP` 客户端并把板型/路径映射补上，本任务未做该改造。
5. 过程备注：板子在测试期间出现两次正常的 systemd 重启（18:53 与测试结束后的 18:57；
   日志见 `systemd-reboot.service` / `Reached target reboot.target`，非本任务执行的命令；
   当时 adb 短暂断开后恢复）。3 个包在重启后仍为已安装状态，18:53 重启后已重测并复现以上结论。
   因 /tmp 为 tmpfs，重启会清空 `/tmp/fcdsp` 及临时 strace 文件。全程未触碰其它板子（未操作 RK 设备）。

---

## 0) 板端身份与源（只读）

命令：
```bash
adb devices -l
adb -s ebaf82c6 shell 'cat /proc/device-tree/model; cat /proc/device-tree/compatible; uname -a; \
  grep -E "^(PRETTY_NAME|VERSION_ID|VERSION_CODENAME|DEBIAN_VERSION_FULL)=" /etc/os-release; \
  grep -A5 "Qualcomm Linux repository" /etc/apt/sources.list.d/qli.sources; \
  dpkg -l qcom-fastcv-binaries qcom-fastcv-utils libfastcvopt1; \
  apt-cache show qcom-fastcv-binaries qcom-fastcv-utils libfastcvopt1 | grep -E "^(Package|Version|Description|Filename|Depends|Origin|Section):"'
```

原始输出（device-tree 字符串的 NUL 分隔符已去除）：
```text
List of devices attached
ebaf82c6               device usb:4-2.2 transport_id:21

== adb devices -l
== model/compatible
Quectel Pi H1
quectel,pi-h1qcom,qcs6490-idpqcom,qcm6490qcom,qcs6490
== uname
Linux debian 7.2.0-qcom-next-20260826 #19quecpih1 SMP PREEMPT Wed Dec 23 03:48:36 UTC 2026 aarch64 GNU/Linux
== os-release
PRETTY_NAME="Debian GNU/Linux 13 (trixie)"
VERSION_ID="13"
VERSION_CODENAME=trixie
DEBIAN_VERSION_FULL=13.8
== qli source
# Qualcomm Linux repository
Types: deb
URIs: https://deb.debusine.qualcomm.com/qualcomm/qli
Suites: trixie
Components: main contrib non-free-firmware non-free
Enabled: yes
== dpkg installed
Desired=Unknown/Install/Remove/Purge/Hold
| Status=Not/Inst/Conf-files/Unpacked/halF-conf/Half-inst/trig-aWait/Trig-pend
|/ Err?=(none)/Reinst-required (Status,Err: uppercase=bad)
||/ Name                 Version              Architecture Description
+++-====================-====================-============-==================================
ii  libfastcvopt1        1.8.12-0qli1~bpo13+1 arm64        Qualcomm FastCV - shared libraries
ii  qcom-fastcv-binaries 1.8.12-0qli1~bpo13+1 all          Qualcomm FastCV - DSP binaries
ii  qcom-fastcv-utils    1.8.12-0qli1~bpo13+1 arm64        Qualcomm FastCV - utilities
== apt-cache show
Package: qcom-fastcv-binaries
Version: 1.8.12-0qli1~bpo13+1
Description: Qualcomm FastCV - DSP binaries
Section: libs
Filename: pool/non-free/q/qcom-fastcv-binaries/qcom-fastcv-binaries_1.8.12-0qli1~bpo13+1_all.deb
Package: qcom-fastcv-utils
Version: 1.8.12-0qli1~bpo13+1
Depends: libc6 (>= 2.34), libfastcvopt1 (= 1.8.12-0qli1~bpo13+1)
Description: Qualcomm FastCV - utilities
Section: libs
Filename: pool/non-free/q/qcom-fastcv-binaries/qcom-fastcv-utils_1.8.12-0qli1~bpo13+1_arm64.deb
Package: libfastcvopt1
Version: 1.8.12-0qli1~bpo13+1
Depends: libc6 (>= 2.38), libfastrpc1 (>= 1.0.9), libglib2.0-0t64 (>= 2.32.0)
Description: Qualcomm FastCV - shared libraries
Section: libs
Filename: pool/non-free/q/qcom-fastcv-binaries/libfastcvopt1_1.8.12-0qli1~bpo13+1_arm64.deb
```

---

## 1) apt-get update 与来源确认

命令：
```bash
adb -s ebaf82c6 shell 'apt-get update'
adb -s ebaf82c6 shell 'apt-cache policy qcom-fastcv-binaries qcom-fastcv-utils libfastcvopt1'
```

`apt-get update` 原始输出（RC=0）：
```text
Hit:1 http://deb.debian.org/debian trixie-backports InRelease
Hit:2 http://deb.debian.org/debian trixie InRelease
Hit:3 http://deb.debian.org/debian trixie-updates InRelease
Hit:4 http://deb.debian.org/debian-security trixie-security InRelease
Hit:5 https://deb.debusine.qualcomm.com/qualcomm/qli trixie InRelease
Reading package lists...
```

`apt-cache policy` 原始输出：
```text
qcom-fastcv-binaries:
  Installed: (none)
  Candidate: 1.8.12-0qli1~bpo13+1
  Version table:
     1.8.12-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free all Packages
qcom-fastcv-utils:
  Installed: (none)
  Candidate: 1.8.12-0qli1~bpo13+1
  Version table:
     1.8.12-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free arm64 Packages
libfastcvopt1:
  Installed: (none)
  Candidate: 1.8.12-0qli1~bpo13+1
  Version table:
     1.8.12-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free arm64 Packages
```

---

## 2) apt-get install 与 dpkg -L 清单

命令：
```bash
adb -s ebaf82c6 shell 'apt-get install -y qcom-fastcv-binaries qcom-fastcv-utils libfastcvopt1'
adb -s ebaf82c6 shell 'dpkg -L qcom-fastcv-binaries qcom-fastcv-utils libfastcvopt1'
```

安装原始输出（RC=0）：
```text
Reading package lists...
Building dependency tree...
Reading state information...
The following packages were automatically installed and are no longer required:
  libb2-1 libevent-2.1-7t64 libevent-core-2.1-7t64 libevent-pthreads-2.1-7t64
  libmd4c0 libopengl0 libpcre2-16-0 libqt6core6t64 libqt6dbus6 libqt6gui6
  libqt6opengl6 libqt6openglwidgets6 libqt6widgets6 libsdl2-2.0-0 libts0t64
  libxcb-cursor0 libxcb-icccm4 libxcb-image0 libxcb-keysyms1
  libxcb-render-util0 libxcb-xinput0 libxss1
Use 'apt autoremove' to remove them.
The following NEW packages will be installed:
  libfastcvopt1 qcom-fastcv-binaries qcom-fastcv-utils
0 upgraded, 3 newly installed, 0 to remove and 36 not upgraded.
Need to get 5,017 kB of archives.
After this operation, 33.8 MB of additional disk space will be used.
Get:1 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free arm64 libfastcvopt1 arm64 1.8.12-0qli1~bpo13+1 [1,122 kB]
Get:2 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free all qcom-fastcv-binaries all 1.8.12-0qli1~bpo13+1 [3,885 kB]
Get:3 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free arm64 qcom-fastcv-utils arm64 1.8.12-0qli1~bpo13+1 [10.5 kB]
dpkg-preconfigure: unable to re-open stdin: No such file or directory
Fetched 5,017 kB in 6s (879 kB/s)
Selecting previously unselected package libfastcvopt1.
(Reading database ... (Reading database ... 5%(Reading database ... 10%(Reading database ... 15%(Reading database ... 20%(Reading database ... 25%(Reading database ... 30%(Reading database ... 35%(Reading database ... 40%(Reading database ... 45%(Reading database ... 50%(Reading database ... 55%(Reading database ... 60%(Reading database ... 65%(Reading database ... 70%(Reading database ... 75%(Reading database ... 80%(Reading database ... 85%(Reading database ... 90%(Reading database ... 95%(Reading database ... 100%(Reading database ... 110771 files and directories currently installed.)
Preparing to unpack .../libfastcvopt1_1.8.12-0qli1~bpo13+1_arm64.deb ...
Unpacking libfastcvopt1 (1.8.12-0qli1~bpo13+1) ...
Selecting previously unselected package qcom-fastcv-binaries.
Preparing to unpack .../qcom-fastcv-binaries_1.8.12-0qli1~bpo13+1_all.deb ...
Unpacking qcom-fastcv-binaries (1.8.12-0qli1~bpo13+1) ...
Selecting previously unselected package qcom-fastcv-utils.
Preparing to unpack .../qcom-fastcv-utils_1.8.12-0qli1~bpo13+1_arm64.deb ...
Unpacking qcom-fastcv-utils (1.8.12-0qli1~bpo13+1) ...
Setting up libfastcvopt1 (1.8.12-0qli1~bpo13+1) ...
Setting up qcom-fastcv-binaries (1.8.12-0qli1~bpo13+1) ...
Setting up qcom-fastcv-utils (1.8.12-0qli1~bpo13+1) ...
Processing triggers for libc-bin (2.41-12+deb13u6) ...

Running kernel seems to be up-to-date (ABI upgrades are not detected).

Failed to check for processor microcode upgrades.

No services need to be restarted.

No containers need to be restarted.

No user sessions are running outdated binaries.

No VM guests are running outdated hypervisor (qemu) binaries on this host.
```

`dpkg -L` 完整清单：
```text
/.
/usr
/usr/share
/usr/share/doc
/usr/share/doc/qcom-fastcv-binaries
/usr/share/doc/qcom-fastcv-binaries/changelog.Debian.gz
/usr/share/doc/qcom-fastcv-binaries/changelog.gz
/usr/share/doc/qcom-fastcv-binaries/copyright
/usr/share/hexagon-dsp
/usr/share/hexagon-dsp/eliza
/usr/share/hexagon-dsp/eliza/Qualcomm
/usr/share/hexagon-dsp/eliza/Qualcomm/Eliza-MTP
/usr/share/hexagon-dsp/eliza/Qualcomm/Eliza-MTP/dsp
/usr/share/hexagon-dsp/eliza/Qualcomm/Eliza-MTP/dsp/cdsp
/usr/share/hexagon-dsp/eliza/Qualcomm/Eliza-MTP/dsp/cdsp/libdspCV_skel.so
/usr/share/hexagon-dsp/eliza/Qualcomm/Eliza-MTP/dsp/cdsp/libfastcvadsp.so
/usr/share/hexagon-dsp/eliza/Qualcomm/Eliza-MTP/dsp/cdsp/libfastcvdsp_skel.so
/usr/share/hexagon-dsp/glymur
/usr/share/hexagon-dsp/glymur/Qualcomm
/usr/share/hexagon-dsp/glymur/Qualcomm/Glymur-CRD
/usr/share/hexagon-dsp/glymur/Qualcomm/Glymur-CRD/dsp
/usr/share/hexagon-dsp/glymur/Qualcomm/Glymur-CRD/dsp/cdsp
/usr/share/hexagon-dsp/glymur/Qualcomm/Glymur-CRD/dsp/cdsp/libdspCV_skel.so
/usr/share/hexagon-dsp/glymur/Qualcomm/Glymur-CRD/dsp/cdsp/libfastcvadsp.so
/usr/share/hexagon-dsp/glymur/Qualcomm/Glymur-CRD/dsp/cdsp/libfastcvdsp_skel.so
/usr/share/hexagon-dsp/hawi
/usr/share/hexagon-dsp/hawi/Qualcomm
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp/cdsp
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp/cdsp/libdspCV_skel.so
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp/cdsp/libfastcvadsp.so
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp/cdsp/libfastcvdsp_skel.so
/usr/share/hexagon-dsp/kaanapali
/usr/share/hexagon-dsp/kaanapali/Qualcomm
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp/cdsp
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp/cdsp/libdspCV_skel.so
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp/cdsp/libfastcvadsp.so
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp/cdsp/libfastcvdsp_skel.so
/usr/share/hexagon-dsp/nord
/usr/share/hexagon-dsp/nord/Qualcomm
/usr/share/hexagon-dsp/nord/Qualcomm/SA8797P-Ride-Embedded
/usr/share/hexagon-dsp/nord/Qualcomm/SA8797P-Ride-Embedded/dsp
/usr/share/hexagon-dsp/nord/Qualcomm/SA8797P-Ride-Embedded/dsp/cdsp
/usr/share/hexagon-dsp/nord/Qualcomm/SA8797P-Ride-Embedded/dsp/cdsp/libdspCV_skel.so
/usr/share/hexagon-dsp/nord/Qualcomm/SA8797P-Ride-Embedded/dsp/cdsp/libfastcvadsp.so
/usr/share/hexagon-dsp/nord/Qualcomm/SA8797P-Ride-Embedded/dsp/cdsp/libfastcvdsp_skel.so
/usr/share/hexagon-dsp/qcm6490
/usr/share/hexagon-dsp/qcm6490/Thundercomm
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libdspCV_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvadsp.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvdsp_skel.so
/usr/share/hexagon-dsp/qcs615
/usr/share/hexagon-dsp/qcs615/Qualcomm
/usr/share/hexagon-dsp/qcs615/Qualcomm/QCS615-RIDE
/usr/share/hexagon-dsp/qcs615/Qualcomm/QCS615-RIDE/dsp
/usr/share/hexagon-dsp/qcs615/Qualcomm/QCS615-RIDE/dsp/cdsp
/usr/share/hexagon-dsp/qcs615/Qualcomm/QCS615-RIDE/dsp/cdsp/libdspCV_skel.so
/usr/share/hexagon-dsp/qcs615/Qualcomm/QCS615-RIDE/dsp/cdsp/libfastcvadsp.so
/usr/share/hexagon-dsp/qcs615/Qualcomm/QCS615-RIDE/dsp/cdsp/libfastcvdsp_skel.so
/usr/share/hexagon-dsp/qcs8300
/usr/share/hexagon-dsp/qcs8300/Qualcomm
/usr/share/hexagon-dsp/qcs8300/Qualcomm/QCS8300-RIDE
/usr/share/hexagon-dsp/qcs8300/Qualcomm/QCS8300-RIDE/dsp
/usr/share/hexagon-dsp/qcs8300/Qualcomm/QCS8300-RIDE/dsp/cdsp
/usr/share/hexagon-dsp/qcs8300/Qualcomm/QCS8300-RIDE/dsp/cdsp/libdspCV_skel.so
/usr/share/hexagon-dsp/qcs8300/Qualcomm/QCS8300-RIDE/dsp/cdsp/libfastcvadsp.so
/usr/share/hexagon-dsp/qcs8300/Qualcomm/QCS8300-RIDE/dsp/cdsp/libfastcvdsp_skel.so
/usr/share/hexagon-dsp/sa8775p
/usr/share/hexagon-dsp/sa8775p/Qualcomm
/usr/share/hexagon-dsp/sa8775p/Qualcomm/SA8775P-RIDE
/usr/share/hexagon-dsp/sa8775p/Qualcomm/SA8775P-RIDE/dsp
/usr/share/hexagon-dsp/sa8775p/Qualcomm/SA8775P-RIDE/dsp/cdsp
/usr/share/hexagon-dsp/sa8775p/Qualcomm/SA8775P-RIDE/dsp/cdsp/libdspCV_skel.so
/usr/share/hexagon-dsp/sa8775p/Qualcomm/SA8775P-RIDE/dsp/cdsp/libfastcvadsp.so
/usr/share/hexagon-dsp/sa8775p/Qualcomm/SA8775P-RIDE/dsp/cdsp/libfastcvdsp_skel.so
/usr/share/hexagon-dsp/shikra
/usr/share/hexagon-dsp/shikra/Qualcomm
/usr/share/hexagon-dsp/shikra/Qualcomm/Shikra-CQS-EVK
/usr/share/hexagon-dsp/shikra/Qualcomm/Shikra-CQS-EVK/dsp
/usr/share/hexagon-dsp/shikra/Qualcomm/Shikra-CQS-EVK/dsp/cdsp
/usr/share/hexagon-dsp/shikra/Qualcomm/Shikra-CQS-EVK/dsp/cdsp/libdspCV_skel.so
/usr/share/hexagon-dsp/shikra/Qualcomm/Shikra-CQS-EVK/dsp/cdsp/libfastcvadsp.so
/usr/share/hexagon-dsp/shikra/Qualcomm/Shikra-CQS-EVK/dsp/cdsp/libfastcvdsp_skel.so
/usr/share/hexagon-dsp/sm8750
/usr/share/hexagon-dsp/sm8750/Qualcomm
/usr/share/hexagon-dsp/sm8750/Qualcomm/SM8750-MTP
/usr/share/hexagon-dsp/sm8750/Qualcomm/SM8750-MTP/dsp
/usr/share/hexagon-dsp/sm8750/Qualcomm/SM8750-MTP/dsp/cdsp
/usr/share/hexagon-dsp/sm8750/Qualcomm/SM8750-MTP/dsp/cdsp/libdspCV_skel.so
/usr/share/hexagon-dsp/sm8750/Qualcomm/SM8750-MTP/dsp/cdsp/libfastcvadsp.so
/usr/share/hexagon-dsp/sm8750/Qualcomm/SM8750-MTP/dsp/cdsp/libfastcvdsp_skel.so
/usr/share/hexagon-dsp/x1e80100
/usr/share/hexagon-dsp/x1e80100/Qualcomm
/usr/share/hexagon-dsp/x1e80100/Qualcomm/Hamoa-IoT-EVK
/usr/share/hexagon-dsp/x1e80100/Qualcomm/Hamoa-IoT-EVK/dsp
/usr/share/hexagon-dsp/x1e80100/Qualcomm/Hamoa-IoT-EVK/dsp/cdsp
/usr/share/hexagon-dsp/x1e80100/Qualcomm/Hamoa-IoT-EVK/dsp/cdsp/libdspCV_skel.so
/usr/share/hexagon-dsp/x1e80100/Qualcomm/Hamoa-IoT-EVK/dsp/cdsp/libfastcvadsp.so
/usr/share/hexagon-dsp/x1e80100/Qualcomm/Hamoa-IoT-EVK/dsp/cdsp/libfastcvdsp_skel.so
/usr/share/lintian
/usr/share/lintian/overrides
/usr/share/lintian/overrides/qcom-fastcv-binaries

/.
/usr
/usr/bin
/usr/bin/fastcv_simple_test64
/usr/share
/usr/share/doc
/usr/share/doc/qcom-fastcv-utils
/usr/share/doc/qcom-fastcv-utils/changelog.Debian.gz
/usr/share/doc/qcom-fastcv-utils/copyright
/usr/share/lintian
/usr/share/lintian/overrides
/usr/share/lintian/overrides/qcom-fastcv-utils

/.
/usr
/usr/lib
/usr/lib/aarch64-linux-gnu
/usr/lib/aarch64-linux-gnu/fastcv
/usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1.8.0
/usr/lib/aarch64-linux-gnu/libfastcvopt.so.1.8.0
/usr/share
/usr/share/doc
/usr/share/doc/libfastcvopt1
/usr/share/doc/libfastcvopt1/changelog.Debian.gz
/usr/share/doc/libfastcvopt1/copyright
/usr/share/lintian
/usr/share/lintian/overrides
/usr/share/lintian/overrides/libfastcvopt1
/usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1
/usr/lib/aarch64-linux-gnu/libfastcvopt.so.1
```

---

## 3) 新装文件、DSP skel 路径与 ldd

命令：
```bash
adb -s ebaf82c6 shell '
  echo "== ldd /usr/bin/fastcv_simple_test64"; ldd /usr/bin/fastcv_simple_test64
  echo "== ldd libfastcvopt"; ldd /usr/lib/aarch64-linux-gnu/libfastcvopt.so.1.8.0
  echo "== ldd stub"; ldd /usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1.8.0
  echo "== symlinks"; ls -l /usr/share/hexagon-dsp/qcm6490/Qualcomm/ /usr/share/hexagon-dsp/qcm6490/ /usr/share/hexagon-dsp/
  echo "== yaml"; find /usr/share/hexagon-dsp -maxdepth 2 -name "*.yaml" -o -maxdepth 2 -name "conf.d"; cat /usr/share/hexagon-dsp/conf.d/*'
```

原始输出（板端 `strings` 不存在，改为在主机用 adb pull 后分析）：
```text
== ldd /usr/bin/fastcv_simple_test64
	linux-vdso.so.1 (0x0000ffff8d157000)
	libfastcvopt.so.1 => /lib/aarch64-linux-gnu/libfastcvopt.so.1 (0x0000ffff8ccf0000)
	libc.so.6 => /lib/aarch64-linux-gnu/libc.so.6 (0x0000ffff8cb30000)
	libglib-2.0.so.0 => /lib/aarch64-linux-gnu/libglib-2.0.so.0 (0x0000ffff8c9a0000)
	libfastcvdsp_stub.so.1 => /lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1 (0x0000ffff8c930000)
	libcdsprpc.so.1 => /lib/aarch64-linux-gnu/libcdsprpc.so.1 (0x0000ffff8c890000)
	libm.so.6 => /lib/aarch64-linux-gnu/libm.so.6 (0x0000ffff8c7e0000)
	/lib/ld-linux-aarch64.so.1 (0x0000ffff8d110000)
	libatomic.so.1 => /lib/aarch64-linux-gnu/libatomic.so.1 (0x0000ffff8c7b0000)
	libpcre2-8.so.0 => /lib/aarch64-linux-gnu/libpcre2-8.so.0 (0x0000ffff8c6f0000)
	libyaml-0.so.2 => /lib/aarch64-linux-gnu/libyaml-0.so.2 (0x0000ffff8c6b0000)
	libbsd.so.0 => /lib/aarch64-linux-gnu/libbsd.so.0 (0x0000ffff8c670000)
	libmd.so.0 => /lib/aarch64-linux-gnu/libmd.so.0 (0x0000ffff8c640000)
== ldd libfastcvopt
	linux-vdso.so.1 (0x0000ffff90acc000)
	libglib-2.0.so.0 => /lib/aarch64-linux-gnu/libglib-2.0.so.0 (0x0000ffff90520000)
	libfastcvdsp_stub.so.1 => /usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1 (0x0000ffff904b0000)
	libcdsprpc.so.1 => /lib/aarch64-linux-gnu/libcdsprpc.so.1 (0x0000ffff90410000)
	libm.so.6 => /lib/aarch64-linux-gnu/libm.so.6 (0x0000ffff90360000)
	libc.so.6 => /lib/aarch64-linux-gnu/libc.so.6 (0x0000ffff901a0000)
	/lib/ld-linux-aarch64.so.1 (0x0000ffff90a90000)
	libatomic.so.1 => /lib/aarch64-linux-gnu/libatomic.so.1 (0x0000ffff90170000)
	libpcre2-8.so.0 => /lib/aarch64-linux-gnu/libpcre2-8.so.0 (0x0000ffff900b0000)
	libyaml-0.so.2 => /lib/aarch64-linux-gnu/libyaml-0.so.2 (0x0000ffff90070000)
	libbsd.so.0 => /lib/aarch64-linux-gnu/libbsd.so.0 (0x0000ffff90030000)
	libmd.so.0 => /lib/aarch64-linux-gnu/libmd.so.0 (0x0000ffff90000000)
== ldd stub
	linux-vdso.so.1 (0x0000ffff8db1b000)
	libcdsprpc.so.1 => /lib/aarch64-linux-gnu/libcdsprpc.so.1 (0x0000ffff8d9c0000)
	libc.so.6 => /lib/aarch64-linux-gnu/libc.so.6 (0x0000ffff8d800000)
	/lib/ld-linux-aarch64.so.1 (0x0000ffff8dad0000)
	libm.so.6 => /lib/aarch64-linux-gnu/libm.so.6 (0x0000ffff8d750000)
	libyaml-0.so.2 => /lib/aarch64-linux-gnu/libyaml-0.so.2 (0x0000ffff8d710000)
	libbsd.so.0 => /lib/aarch64-linux-gnu/libbsd.so.0 (0x0000ffff8d6d0000)
	libmd.so.0 => /lib/aarch64-linux-gnu/libmd.so.0 (0x0000ffff8d6a0000)
== symlinks
/usr/share/hexagon-dsp/:
total 88
drwxr-xr-x 3 root root 4096 Dec 22 15:15 apq8096
drwxr-xr-x 2 root root 4096 Dec 22 15:16 conf.d
drwxr-xr-x 3 root root 4096 Dec 22 15:15 eliza
drwxr-xr-x 3 root root 4096 Dec 22 15:15 glymur
drwxr-xr-x 3 root root 4096 Dec 22 15:15 hawi
drwxr-xr-x 3 root root 4096 Dec 22 15:15 kaanapali
drwxr-xr-x 3 root root 4096 Dec 22 15:16 mahua
drwxr-xr-x 3 root root 4096 Dec 22 15:16 maili
drwxr-xr-x 3 root root 4096 Dec 22 15:16 nord
drwxr-xr-x 4 root root 4096 Dec 22 15:16 qcm2290
drwxr-xr-x 4 root root 4096 Dec 22 15:16 qcm6490
drwxr-xr-x 3 root root 4096 Dec 22 15:16 qcs615
drwxr-xr-x 4 root root 4096 Dec 22 15:16 qcs6490
drwxr-xr-x 4 root root 4096 Dec 22 15:16 qcs8300
drwxr-xr-x 3 root root 4096 Dec 22 15:16 qrb4210
drwxr-xr-x 3 root root 4096 Dec 22 15:16 sa8775p
drwxr-xr-x 4 root root 4096 Dec 22 15:16 sdm845
drwxr-xr-x 3 root root 4096 Dec 22 15:16 shikra
drwxr-xr-x 3 root root 4096 Dec 22 15:16 sm8250
drwxr-xr-x 3 root root 4096 Dec 22 15:16 sm8750
drwxr-xr-x 3 root root 4096 Dec 22 15:16 x1e80100
drwxr-xr-x 3 root root 4096 Dec 22 15:16 x1p42100

/usr/share/hexagon-dsp/qcm6490/:
total 8
drwxr-xr-x 3 root root 4096 Dec 22 15:16 Qualcomm
drwxr-xr-x 3 root root 4096 Dec 22 15:16 Thundercomm

/usr/share/hexagon-dsp/qcm6490/Qualcomm/:
total 4
drwxr-xr-x 3 root root 4096 Dec 22 15:16 QCM6490-IDP
== yaml
/usr/share/hexagon-dsp/conf.d
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq8275-evk.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-monza.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8775p-ride.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs8300-ride.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-db845c.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb3gen2.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-lemans-draco-evk.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db410c.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-cqs-evk.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-radxa-dragon-q6a.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqs-evk.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sdm845-hdk.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-glymur-crd.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb2.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcm6490-idp.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hawi-mtp.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq9075-evk.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-imola.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-iqs-evk.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sm8750-mtp.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-mahua-crd.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rubikpi3.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqm-evk.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-purwa-iot-evk.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hamoa-iot-evk.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8797p-ride-embedded.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-kaanapali-mtp.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb1.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-mtp.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-monaco-draco-evk.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs615-ride.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-maili-mtp.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb5.yaml
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db820c.yaml
# SPDX-License-Identifier: MIT
# Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
# yaml-language-server: $schema=schema.json
machines:
  Arduino UnoQ:
    DSP_LIBRARY_PATH: qcm2290/Arduino/Imola/dsp
# SPDX-License-Identifier: MIT
# Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
# yaml-language-server: $schema=schema.json
machines:
  Arduino VENTUNO Q:
    DSP_LIBRARY_PATH: qcs8300/Arduino/Monza/dsp
# SPDX-License-Identifier: MIT
# Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
# yaml-language-server: $schema=schema.json
machines:
  Qualcomm Technologies, Inc. APQ 8016 SBC:
    DSP_LIBRARY_PATH: apq8016/Qualcomm/db410c/dsp
    ADSP_ARCH: v5
# SPDX-License-Identifier: MIT
# Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
# yaml-language-server: $schema=schema.json
machines:
  Qualcomm Technologies, Inc. DB820c:
    DSP_LIBRARY_PATH: apq8096/Qualcomm/db820c/dsp
    ADSP_ARCH: v60
    SDSP_ARCH: v60
# SPDX-License-Identifier: MIT
# Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
machines:
  Qualcomm Technologies, Inc. Eliza CQS EVK :
    DSP_LIBRARY_PATH: eliza/Qualcomm/Eliza-CQS-EVK/dsp
# SPDX-License-Identifier: MIT
# Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
machines:
  Qualcomm Technologies, Inc. Eliza MTP:
    DSP_LIBRARY_PATH: eliza/Qualcomm/Eliza-MTP/dsp
# SPDX-License-Identifier: MIT
# Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
# yaml-language-server: $schema=schema.json
machines:
  Qualcomm Technologies, Inc. Glymur CRD:
    DSP_LIBRARY_PATH: glymur/Qualcomm/Glymur-CRD/dsp
# SPDX-License-Identifier: MIT
# Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
# yaml-language-server: $schema=schema.json
machines:
  Qualcomm Technologies, Inc. Hamoa IoT EVK:
    DSP_LIBRARY_PATH: x1e80100/Qualcomm/Hamoa-IoT-EVK/dsp
# SPDX-License-Identifier: MIT
# Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
# yaml-language-server: $schema=schema.json
machines:
  Qualcomm Technologies, Inc. Hawi MTP:
    DSP_LIBRARY_PATH: hawi/Qualcomm/Hawi-MTP/dsp
# SPDX-License-Identifier: MIT
# Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
# yaml-language-server: $schema=schema.json
machines:
  Qualcomm Technologies, Inc. Monaco EVK:
    DSP_LIBRARY_PATH: qcs8300/Qualcomm/IQ8275-EVK/dsp
# SPDX-License-Identifier: MIT
# Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
# yaml-language-server: $schema=schema.json
machines:
  Qualcomm Technologies, Inc. Lemans EVK:
    DSP_LIBRARY_PATH: sa8775p/Qualcomm/IQ9075-EVK/dsp
# SPDX-License-Identifier: MIT
# Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
# yaml-language-server: $schema=schema.json
machines:
  Qualcomm Technologies, Inc. Kaanapali MTP:
    DSP_LIBRARY_PATH: kaanapali/Qualcomm/Kaanapali-MTP/dsp
# SPDX-License-Identifier: MIT
# Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
# yaml-language-server: $schema=schema.json
machines:
  Qualcomm Technologies, Inc. Lemans Draco EVK:
    DSP_LIBRARY_PATH: sa8775p/Qualcomm/Lemans-Draco-EVK/dsp
# SPDX-License-Identifier: MIT
```

关键点：
- `/usr/bin/fastcv_simple_test64` 的 NEEDED：`libfastcvopt.so.1`、`libc.so.6`；
  `libfastcvopt.so.1.8.0` NEEDED `libglib-2.0.so.0`、`libfastcvdsp_stub.so.1`、`libcdsprpc.so.1`、`libm`、`libc`、`ld-linux`。
- `/usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/{adsp,cdsp}` 是指向
  `../../../Thundercomm/RB3gen2/dsp/{adsp,cdsp}` 的软链。
- 新装的 FastCV DSP 文件（qcm6490）：
  `.../Thundercomm/RB3gen2/dsp/cdsp/{libdspCV_skel.so,libfastcvadsp.so,libfastcvdsp_skel.so}`，
  另有 `libcvpdsp_2_1.so`、`libcvpdsp_2_1_intermediate.so`、`fastrpc_shell_3`、`fastrpc_shell_unsigned_3` 等。
- `conf.d/hexagon-dsp-binaries-qualcomm-qcm6490-idp.yaml` 的 machine 键是
  `Qualcomm Technologies, Inc. QCM6490 IDP`，DSP_LIBRARY_PATH 为 `qcm6490/Qualcomm/QCM6490-IDP/dsp`；
  没有 `Quectel Pi H1` 条目（后续 syslog 告警即由此而来）。

---

## 4) 直接运行 fastcv_simple_test64 与 strace 定位

命令：
```bash
adb -s ebaf82c6 shell 'cd /tmp && timeout 30 /usr/bin/fastcv_simple_test64; echo "EXIT=$?"'
```

完整 stdout/stderr（RC=0 / EXIT=0）：
```text

 ---------------- test start--------------------- 


 ******* Starting Deinterleave function 
srcWidth: 3840 srcHeight: 2160 srcStride: 7680  

dst0_f: 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 

dst1_f: 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 

 ******* Exited Deinterleave function and calling color function 
srcWidth: 3840 srcHeight: 2160 


 ******* Exited color function 

 ******* Checking the results 

 ******* Results match, Deinterleave Test passed 

 ******* Starting Deinterleave function 
srcWidth: 3840 srcHeight: 2160 srcStride: 7680  

dst0_f: 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 
FF 

dst1_f: 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 
88 

 ******* Exited Deinterleave function and calling color function 
srcWidth: 3840 srcHeight: 2160 


 ******* Exited color function 

 ******* Checking the results 

 ******* Results match, Deinterleave Test passed 

 --------------------test end--------------------------
EXIT=0
```

strace 定位（第一次运行在 18:51，安装后未做软链）：
```bash
adb -s ebaf82c6 shell 'cd /tmp && strace -f -tt -e trace=openat,ioctl,write -o /tmp/fastcv.strace /usr/bin/fastcv_simple_test64 > /tmp/fastcv.run 2>&1; echo RUN_RC=$?'
```

strace 完整内容（已去除重复的 ld.so/lib 常规加载，保留下述原始行）：
```text
5436  18:51:14.830428 openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 3
5436  18:51:14.831900 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = 3
5436  18:51:14.833173 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libc.so.6", O_RDONLY|O_CLOEXEC) = 3
5436  18:51:14.834501 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/fastcv/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
5436  18:51:14.834949 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = 3
5436  18:51:14.836219 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1", O_RDONLY|O_CLOEXEC) = 3
5436  18:51:14.837369 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/fastcv/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
5436  18:51:14.837547 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = 3
5436  18:51:14.838911 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/fastcv/libm.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
5436  18:51:14.839087 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libm.so.6", O_RDONLY|O_CLOEXEC) = 3
5436  18:51:14.840337 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libatomic.so.1", O_RDONLY|O_CLOEXEC) = 3
5436  18:51:14.841929 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libpcre2-8.so.0", O_RDONLY|O_CLOEXEC) = 3
5436  18:51:14.843237 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libyaml-0.so.2", O_RDONLY|O_CLOEXEC) = 3
5436  18:51:14.844652 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libbsd.so.0", O_RDONLY|O_CLOEXEC) = 3
5436  18:51:14.846221 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libmd.so.0", O_RDONLY|O_CLOEXEC) = 3
5436  18:51:14.854447 openat(AT_FDCWD, "/dev/dma_heap/system", O_RDONLY|O_CLOEXEC) = 3
5436  18:51:14.855085 openat(AT_FDCWD, "/sys/firmware/devicetree/base/model", O_RDONLY) = 4
5436  18:51:14.855794 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 4
5436  18:51:14.856657 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-imola.yaml", O_RDONLY) = 4
5436  18:51:14.857595 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-monza.yaml", O_RDONLY) = 4
5436  18:51:14.858369 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db410c.yaml", O_RDONLY) = 4
5436  18:51:14.859155 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db820c.yaml", O_RDONLY) = 4
5436  18:51:14.859927 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-cqs-evk.yaml", O_RDONLY) = 4
5436  18:51:14.860706 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-mtp.yaml", O_RDONLY) = 4
5436  18:51:14.861517 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-glymur-crd.yaml", O_RDONLY) = 4
5436  18:51:14.862391 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hamoa-iot-evk.yaml", O_RDONLY) = 4
5436  18:51:14.863170 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hawi-mtp.yaml", O_RDONLY) = 4
5436  18:51:14.863951 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq8275-evk.yaml", O_RDONLY) = 4
5436  18:51:14.864735 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq9075-evk.yaml", O_RDONLY) = 4
5436  18:51:14.865549 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-kaanapali-mtp.yaml", O_RDONLY) = 4
5436  18:51:14.866328 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-lemans-draco-evk.yaml", O_RDONLY) = 4
5436  18:51:14.867107 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-mahua-crd.yaml", O_RDONLY) = 4
5436  18:51:14.867873 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-maili-mtp.yaml", O_RDONLY) = 4
5436  18:51:14.868647 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-monaco-draco-evk.yaml", O_RDONLY) = 4
5436  18:51:14.869500 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-purwa-iot-evk.yaml", O_RDONLY) = 4
5436  18:51:14.870305 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcm6490-idp.yaml", O_RDONLY) = 4
5436  18:51:14.871082 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs615-ride.yaml", O_RDONLY) = 4
5436  18:51:14.871892 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs8300-ride.yaml", O_RDONLY) = 4
5436  18:51:14.872665 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8775p-ride.yaml", O_RDONLY) = 4
5436  18:51:14.873529 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8797p-ride-embedded.yaml", O_RDONLY) = 4
5436  18:51:14.874310 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sdm845-hdk.yaml", O_RDONLY) = 4
5436  18:51:14.875082 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqm-evk.yaml", O_RDONLY) = 4
5436  18:51:14.875854 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqs-evk.yaml", O_RDONLY) = 4
5436  18:51:14.876626 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-iqs-evk.yaml", O_RDONLY) = 4
5436  18:51:14.877450 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sm8750-mtp.yaml", O_RDONLY) = 4
5436  18:51:14.878224 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-radxa-dragon-q6a.yaml", O_RDONLY) = 4
5436  18:51:14.879005 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-db845c.yaml", O_RDONLY) = 4
5436  18:51:14.880013 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb1.yaml", O_RDONLY) = 4
5436  18:51:14.880913 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb2.yaml", O_RDONLY) = 4
5436  18:51:14.881712 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb3gen2.yaml", O_RDONLY) = 4
5436  18:51:14.882479 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb5.yaml", O_RDONLY) = 4
5436  18:51:14.883248 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rubikpi3.yaml", O_RDONLY) = 4
5436  18:51:14.884042 openat(AT_FDCWD, "/etc/localtime", O_RDONLY|O_CLOEXEC) = 4
5436  18:51:14.890274 openat(AT_FDCWD, "/dev", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 8
5436  18:51:14.891178 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
5436  18:51:14.891431 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
5436  18:51:14.891674 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xfffffe39e988) = 0
5436  18:51:14.891915 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xfffffe39e988) = 0
5436  18:51:14.892106 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xfffffe39e988) = 0
5436  18:51:14.894818 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
5436  18:51:14.895170 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/charset.alias", O_RDONLY) = -1 ENOENT (No such file or directory)
5436  18:51:14.895423 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/gconv/gconv-modules.cache", O_RDONLY|O_CLOEXEC) = 8
5436  18:51:14.896778 openat(AT_FDCWD, "/proc/cpuinfo", O_RDONLY) = 8
5436  18:51:14.897639 openat(AT_FDCWD, "/sys/devices/system/cpu/online", O_RDONLY|O_CLOEXEC) = 8
5436  18:51:14.898182 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
5436  18:51:14.898423 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
5436  18:51:14.984131 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
5436  18:51:14.984955 openat(AT_FDCWD, "/sys/devices/system/cpu/online", O_RDONLY|O_CLOEXEC) = 8
5436  18:51:14.986263 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
5436  18:51:14.987123 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
5436  18:51:15.038010 write(7, "x", 1)  = 1
5437  18:51:15.039322 +++ exited with 0 +++
5436  18:51:15.040577 write(1, "\n ---------------- test start---"..., 1564) = 1564
5436  18:51:15.041447 +++ exited with 0 +++
```

观察：整个进程只打开了 `/dev/fastrpc-adsp` 并调用 3 次 `FASTRPC_IOCTL_GET_DSP_INFO`；
没有打开 `/dev/fastrpc-cdsp`、没有 `FASTRPC_IOCTL_INIT_CREATE`、没有打开 skel/shell 文件，
也没有 `dlopen` 任何 FastCV DSP 库（`libfastcvdsp_stub.so.1` 由 DT_NEEDED 在启动时加载）。
测试仍打印 `Results match, Deinterleave Test passed`，说明走的是 CPU 实现。

---

## 5) `/tmp/fcdsp` 软链目录与重跑

创建命令：
```bash
adb -s ebaf82c6 shell '
  rm -rf /tmp/fcdsp; mkdir -p /tmp/fcdsp
  ln -sf /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/* /tmp/fcdsp/
  ln -sf /usr/lib/aarch64-linux-gnu/fastcv/* /tmp/fcdsp/
  ln -sf /usr/lib/aarch64-linux-gnu/libfastcvopt.so* /tmp/fcdsp/
  ln -sf /usr/lib/aarch64-linux-gnu/fastrpc_test/* /tmp/fcdsp/
  ls -la /tmp/fcdsp'
```

创建输出（首次 18:52；重启后按相同命令重建，仍是 27 个软链）：
```text
== fastrpc_test dir
total 128
drwxr-xr-x  2 root root  4096 Dec 22 15:20 .
drwxr-xr-x 88 root root 69632 Dec 23 18:50 ..
-rw-r--r--  1 root root 20336 Dec  1 00:30 libcalculator.so
-rw-r--r--  1 root root 18376 Dec  1 00:30 libhap_example.so
-rw-r--r--  1 root root 11568 Dec  1 00:30 libmultithreading.so
== RB3gen2 adsp dir
total 1992
drwxr-xr-x 2 root root   4096 Dec 22 15:16 .
drwxr-xr-x 4 root root   4096 Dec 22 15:16 ..
-rw-r--r-- 1 root root  29552 Oct 29 02:00 CFCM.so.1
-rw-r--r-- 1 root root 845632 Oct 29 02:00 fastrpc_shell_0
-rw-r--r-- 1 root root  18152 Oct 29 02:00 libsns_device_mode_skel.so
-rw-r--r-- 1 root root  16672 Oct 29 02:00 libsns_direct_channel_skel.so
-rw-r--r-- 1 root root  19840 Oct 29 02:00 libsns_dynamic_loader_skel.so
-rw-r--r-- 1 root root  18024 Oct 29 02:00 libsns_remote_proc_state_skel.so
-rw-r--r-- 1 root root  90992 Oct 29 02:00 libstabilitydomain_skel.so
-rw-r--r-- 1 root root 265328 Oct 29 02:00 libsysmondomain_skel.so
-rw-r--r-- 1 root root  38664 Oct 29 02:00 libsysmonquery_skel.so
-rw-r--r-- 1 root root 185488 Oct 29 02:00 libsysmon_skel.so
-rw-r--r-- 1 root root 123352 Oct 29 02:00 SAPlusCmnModule.so.1
-rw-r--r-- 1 root root  44976 Oct 29 02:00 sbc_dec_module.so.1
-rw-r--r-- 1 root root  38176 Oct 29 02:00 sbc_enc_module.so.1
-rw-r--r-- 1 root root 269216 Oct 29 02:00 smecns_v2_module_fvxiii.so.1
== /sys soc_id
498
QCS6490
== create /tmp/fcdsp
total 0
drwxrwxrwx  2 root root 580 Dec 23 18:52 .
drwxrwxrwt 15 root root 440 Dec 23 18:52 ..
lrwxrwxrwx  1 root root  76 Dec 23 18:52 example_image.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/example_image.so
lrwxrwxrwx  1 root root  75 Dec 23 18:52 fastrpc_shell_3 -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/fastrpc_shell_3
lrwxrwxrwx  1 root root  84 Dec 23 18:52 fastrpc_shell_unsigned_3 -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/fastrpc_shell_unsigned_3
lrwxrwxrwx  1 root root  80 Dec 23 18:52 libbenchmark_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libbenchmark_skel.so
lrwxrwxrwx  1 root root  74 Dec 23 18:52 libc++abi.so.1 -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libc++abi.so.1
lrwxrwxrwx  1 root root  56 Dec 23 18:52 libcalculator.so -> /usr/lib/aarch64-linux-gnu/fastrpc_test/libcalculator.so
lrwxrwxrwx  1 root root  71 Dec 23 18:52 libc++.so.1 -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libc++.so.1
lrwxrwxrwx  1 root root  89 Dec 23 18:52 libcvpdsp_2_1_intermediate.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libcvpdsp_2_1_intermediate.so
lrwxrwxrwx  1 root root  76 Dec 23 18:52 libcvpdsp_2_1.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libcvpdsp_2_1.so
lrwxrwxrwx  1 root root  76 Dec 23 18:52 libdspCV_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libdspCV_skel.so
lrwxrwxrwx  1 root root  76 Dec 23 18:52 libfastcvadsp.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvadsp.so
lrwxrwxrwx  1 root root  80 Dec 23 18:52 libfastcvdsp_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvdsp_skel.so
lrwxrwxrwx  1 root root  56 Dec 23 18:52 libfastcvdsp_stub.so.1 -> /usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1
lrwxrwxrwx  1 root root  60 Dec 23 18:52 libfastcvdsp_stub.so.1.8.0 -> /usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1.8.0
lrwxrwxrwx  1 root root  44 Dec 23 18:52 libfastcvopt.so.1 -> /usr/lib/aarch64-linux-gnu/libfastcvopt.so.1
lrwxrwxrwx  1 root root  48 Dec 23 18:52 libfastcvopt.so.1.8.0 -> /usr/lib/aarch64-linux-gnu/libfastcvopt.so.1.8.0
lrwxrwxrwx  1 root root  57 Dec 23 18:52 libhap_example.so -> /usr/lib/aarch64-linux-gnu/fastrpc_test/libhap_example.so
lrwxrwxrwx  1 root root  78 Dec 23 18:52 libhcp_rpc_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libhcp_rpc_skel.so
lrwxrwxrwx  1 root root  79 Dec 23 18:52 libloadalgo_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libloadalgo_skel.so
lrwxrwxrwx  1 root root  60 Dec 23 18:52 libmultithreading.so -> /usr/lib/aarch64-linux-gnu/fastrpc_test/libmultithreading.so
lrwxrwxrwx  1 root root  86 Dec 23 18:52 libstabilitydomain_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libstabilitydomain_skel.so
lrwxrwxrwx  1 root root  83 Dec 23 18:52 libsysmondomain_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmondomain_skel.so
lrwxrwxrwx  1 root root  88 Dec 23 18:52 libsysmonhvxthrottle_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmonhvxthrottle_skel.so
lrwxrwxrwx  1 root root  82 Dec 23 18:52 libsysmonquery_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmonquery_skel.so
lrwxrwxrwx  1 root root  77 Dec 23 18:52 libsysmon_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmon_skel.so
lrwxrwxrwx  1 root root  78 Dec 23 18:52 libvpp_svc_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libvpp_svc_skel.so
lrwxrwxrwx  1 root root  77 Dec 23 18:52 ubwcdma_dynlib.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/ubwcdma_dynlib.so
== count 27
```

重跑原始输出（重启前 18:52，A/B/C 三次）：
```text
# A: cd /tmp/fcdsp && /usr/bin/fastcv_simple_test64
# B: cd /tmp/fcdsp && DSP_LIBRARY_PATH=/tmp/fcdsp ADSP_LIBRARY_PATH=/tmp/fcdsp /usr/bin/fastcv_simple_test64
# C: cd /tmp && ADSP_LIBRARY_PATH=/tmp/fcdsp /usr/bin/fastcv_simple_test64
=== BEFORE journal lines: 218  dmesg count: 20
=== A: cwd=/tmp/fcdsp
RUN_A_RC=0

 ******* Exited color function 

 ******* Checking the results 

 ******* Results match, Deinterleave Test passed 

 --------------------test end--------------------------
journal lines now: 218  dmesg count: 20
=== B: env DSP_LIBRARY_PATH + ADSP_LIBRARY_PATH=/tmp/fcdsp cwd=/tmp/fcdsp
RUN_B_RC=0

 ******* Exited color function 

 ******* Checking the results 

 ******* Results match, Deinterleave Test passed 

 --------------------test end--------------------------
journal lines now: 218  dmesg count: 20
=== C: cwd=/tmp env ADSP_LIBRARY_PATH=/tmp/fcdsp
RUN_C_RC=0

 ******* Exited color function 

 ******* Checking the results 

 ******* Results match, Deinterleave Test passed 

 --------------------test end--------------------------
journal lines now: 218  dmesg count: 20
=== new journal entries tail
Dec 23 18:38:13 debian cdsprpcd[617]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
Dec 23 18:38:13 debian cdsprpcd[617]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0xa32ec360, sc:0x13050100
Dec 23 18:38:13 debian cdsprpcd[617]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
Dec 23 18:38:13 debian cdsprpcd[617]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0xa32ec360, sc:0x13050100
Dec 23 18:38:13 debian cdsprpcd[617]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
Dec 23 18:38:13 debian cdsprpcd[617]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0xa32ec360, sc:0x13050100
Dec 23 18:38:13 debian cdsprpcd[617]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
Dec 23 18:38:13 debian cdsprpcd[617]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0xa32ec360, sc:0x13050100
```

重启后 18:55 再次重跑（同样 A/B/C/D 全部 RC=0，cdsprpcd 行数 243 与 dmesg 计数 22 均未变）：
```text
# 每段先打印 cwd/env 与 RC/tail，再打印该次运行触发的客户端 journal；末尾打印 cdsprpcd 行数与 dmesg 匹配数
== B cwd=/tmp/fcdsp
RC=0

 ******* Results match, Deinterleave Test passed 

 --------------------test end--------------------------
Dec 23 18:55:19 debian fastcv_simple_test64[3745]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 18:55:19 debian fastcv_simple_test64[3745]: fastrpc_apps_user.c:4788: fastrpc_apps_user_init done. default domain:3 and &fastrpc_trace:0xffffa8752820
Dec 23 18:55:19 debian fastcv_simple_test64[3745]: fastrpc_apps_user.c:4909: multidsplib_env_init: libcdsprpc.so loaded
Dec 23 18:55:19 debian fastcv_simple_test64[3745]: fastcv_lib_log: ro.vendor.qti.soc_id Value 0
Dec 23 18:55:19 debian fastcv_simple_test64[3745]: fastcv_lib_log: CDSP is available
Dec 23 18:55:19 debian fastcv_simple_test64[3745]: fastcv_lib_log: GPU is available
Dec 23 18:55:19 debian fastcv_simple_test64[3745]: fastcv_lib_log: QCVAQ6_deinit
Dec 23 18:55:19 debian fastcv_simple_test64[3745]: fastcv_lib_log: ro.vendor.qti.soc_id Value 0
Dec 23 18:55:19 debian fastcv_simple_test64[3745]: fastcv_lib_log: CDSP is available
Dec 23 18:55:19 debian fastcv_simple_test64[3745]: fastcv_lib_log: GPU is available
Dec 23 18:55:20 debian fastcv_simple_test64[3745]: fastcv_lib_log: QCVAQ6_deinit
Dec 23 18:55:20 debian fastcv_simple_test64[3745]: fastrpc_apps_user.c:4667: fastrpc_apps_user_deinit done
cdsprpcd_lines=243 dmesg=22
== C cwd=/tmp/fcdsp DSP_LIBRARY_PATH+ADSP_LIBRARY_PATH=/tmp/fcdsp
RC=0

 ******* Results match, Deinterleave Test passed 

 --------------------test end--------------------------
Dec 23 18:55:20 debian fastcv_simple_test64[3745]: fastcv_lib_log: QCVAQ6_deinit
Dec 23 18:55:20 debian fastcv_simple_test64[3745]: fastrpc_apps_user.c:4667: fastrpc_apps_user_deinit done
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastrpc_apps_user.c:4788: fastrpc_apps_user_init done. default domain:3 and &fastrpc_trace:0xffffa1eb2820
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastrpc_apps_user.c:4909: multidsplib_env_init: libcdsprpc.so loaded
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastcv_lib_log: ro.vendor.qti.soc_id Value 0
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastcv_lib_log: CDSP is available
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastcv_lib_log: GPU is available
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastcv_lib_log: QCVAQ6_deinit
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastcv_lib_log: ro.vendor.qti.soc_id Value 0
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastcv_lib_log: CDSP is available
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastcv_lib_log: GPU is available
cdsprpcd_lines=243 dmesg=22
== D cwd=/tmp DSP_LIBRARY_PATH+ADSP_LIBRARY_PATH=/tmp/fcdsp
RC=0

 ******* Results match, Deinterleave Test passed 

 --------------------test end--------------------------
Dec 23 18:55:20 debian fastcv_simple_test64[3745]: fastcv_lib_log: QCVAQ6_deinit
Dec 23 18:55:20 debian fastcv_simple_test64[3745]: fastrpc_apps_user.c:4667: fastrpc_apps_user_deinit done
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastrpc_apps_user.c:4788: fastrpc_apps_user_init done. default domain:3 and &fastrpc_trace:0xffffa1eb2820
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastrpc_apps_user.c:4909: multidsplib_env_init: libcdsprpc.so loaded
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastcv_lib_log: ro.vendor.qti.soc_id Value 0
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastcv_lib_log: CDSP is available
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastcv_lib_log: GPU is available
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastcv_lib_log: QCVAQ6_deinit
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastcv_lib_log: ro.vendor.qti.soc_id Value 0
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastcv_lib_log: CDSP is available
Dec 23 18:55:20 debian fastcv_simple_test64[3759]: fastcv_lib_log: GPU is available
cdsprpcd_lines=243 dmesg=22
```

在 `/tmp/fcdsp` 下带 `ADSP_LIBRARY_PATH`/`DSP_LIBRARY_PATH` 的 strace（重启后）：
```bash
adb -s ebaf82c6 shell 'cd /tmp/fcdsp && ADSP_LIBRARY_PATH=/tmp/fcdsp DSP_LIBRARY_PATH=/tmp/fcdsp \
  timeout 60 strace -f -e trace=openat,ioctl -o /tmp/fc2.strace /usr/bin/fastcv_simple_test64 >/dev/null 2>&1; echo RC=$?'
```

strace 中与 FastRPC 相关的打开项（前面都是遍历 `conf.d/*.yaml`）：
```text
== strace ioctl/open on /dev/fastrpc at cwd=/tmp/fcdsp
RC=0
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-imola.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-monza.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db410c.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db820c.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-cqs-evk.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-mtp.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-glymur-crd.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hamoa-iot-evk.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hawi-mtp.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq8275-evk.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq9075-evk.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-kaanapali-mtp.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-lemans-draco-evk.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-mahua-crd.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-maili-mtp.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-monaco-draco-evk.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-purwa-iot-evk.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcm6490-idp.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs615-ride.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs8300-ride.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8775p-ride.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8797p-ride-embedded.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sdm845-hdk.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqm-evk.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqs-evk.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-iqs-evk.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sm8750-mtp.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-radxa-dragon-q6a.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-db845c.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb1.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb2.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb3gen2.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb5.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rubikpi3.yaml", O_RDONLY) = 4
3834  openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
3834  openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
ioctl_count=4
```

该次 strace 的全部 ioctl 行：
```text
3834  ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffdcc4f2f8) = 0
3834  ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffdcc4f2f8) = 0
3834  ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffdcc4f2f8) = 0
3834  ioctl(1, TCGETS, 0xffffdcc50b30)  = -1 ENOTTY (Inappropriate ioctl for device)
```

结论：即使 cwd 与 env 都指向 `/tmp/fcdsp`，仍未打开 skel、未打开 `/dev/fastrpc-cdsp`，
也未调用 `FASTRPC_IOCTL_INIT_CREATE`；只多了候选目录 stat 检查（`/tmp/fcdsp/cdsp`、`/tmp/fcdsp` 存在）。

---

## 6) 是否真走 CDSP：dmesg / cdsprpcd / 客户端日志 / 头文件模式

最终复测（18:56，cwd=/tmp/fcdsp + 两个 env）完整命令与原始输出：
```bash
adb -s ebaf82c6 shell '
  dmesg | grep -iE "cdsp|adsp|fastrpc" > /tmp/dmesg_before.txt; wc -l /tmp/dmesg_before.txt
  journalctl -u cdsprpcd --no-pager -n 30 > /tmp/cdsprpcd_before.txt; wc -l /tmp/cdsprpcd_before.txt
  t=$(date +%s); cd /tmp/fcdsp && DSP_LIBRARY_PATH=/tmp/fcdsp ADSP_LIBRARY_PATH=/tmp/fcdsp \
    timeout 30 /usr/bin/fastcv_simple_test64 > /tmp/step6_run.out 2>&1; echo "RUN_RC=$?"
  dmesg | grep -iE "cdsp|adsp|fastrpc" > /tmp/dmesg_after.txt
  journalctl -u cdsprpcd --no-pager -n 30 > /tmp/cdsprpcd_after.txt
  diff /tmp/dmesg_before.txt /tmp/dmesg_after.txt; diff /tmp/cdsprpcd_before.txt /tmp/cdsprpcd_after.txt
  journalctl --since "@$t" --no-pager | grep fastcv_simple_test64
  cat /tmp/cdsprpcd_after.txt'
```

原始输出：
```text
== STEP6 BEFORE ==
31 /tmp/dmesg_before.txt
[   10.696292] platform a300000.remoteproc:glink-edge:fastrpc:compute-cb@8: Adding to iommu group 31
[   10.696618] platform a300000.remoteproc:glink-edge:fastrpc:compute-cb@11: Adding to iommu group 32
[   10.696943] platform a300000.remoteproc:glink-edge:fastrpc:compute-cb@12: Adding to iommu group 33
[   10.697228] platform a300000.remoteproc:glink-edge:fastrpc:compute-cb@13: Adding to iommu group 34
[   10.697536] platform a300000.remoteproc:glink-edge:fastrpc:compute-cb@14: Adding to iommu group 35
31 /tmp/cdsprpcd_before.txt
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_apps_user.c:1919: Warning 0x80000600: remote_handle_open_domain: remotectl1 domains not supported for domain 100000
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_apps_user.c:1992: remote_handle_open: Successfully opened handle 0xf05ac790 for adsp_default_listener on domain 100000 (spawn time 28754 us, load time 4712 us)
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_apps_user.c:1992: remote_handle_open: Successfully opened handle 0xf05ac9f0 for adsp_default_listener on domain 100000 (spawn time 2 us, load time 2160 us)
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_apps_user.c:1992: remote_handle_open: Successfully opened handle 0xb for '":;./\geteventfd on domain 100000 (spawn time 0 us, load time 0 us)
Dec 23 18:53:04 debian systemd[1]: Started cdsprpcd.service - cDSP RPC daemon.
== RUN (cwd=/tmp/fcdsp with ADSP_LIBRARY_PATH) ==
RUN_RC=0
 ******* Checking the results 

 ******* Results match, Deinterleave Test passed 

 --------------------test end--------------------------
== STEP6 AFTER ==
31 /tmp/dmesg_after.txt
diff lines: 0
31 /tmp/cdsprpcd_after.txt
diff lines: 0
== client journal for this run ==
Dec 23 18:56:41 debian fastcv_simple_test64[3854]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 18:56:41 debian fastcv_simple_test64[3854]: fastrpc_apps_user.c:4788: fastrpc_apps_user_init done. default domain:3 and &fastrpc_trace:0xffffa4152820
Dec 23 18:56:41 debian fastcv_simple_test64[3854]: fastrpc_apps_user.c:4909: multidsplib_env_init: libcdsprpc.so loaded
Dec 23 18:56:41 debian fastcv_simple_test64[3854]: fastcv_lib_log: ro.vendor.qti.soc_id Value 0
Dec 23 18:56:41 debian fastcv_simple_test64[3854]: fastcv_lib_log: CDSP is available
Dec 23 18:56:41 debian fastcv_simple_test64[3854]: fastcv_lib_log: GPU is available
Dec 23 18:56:41 debian fastcv_simple_test64[3854]: fastcv_lib_log: QCVAQ6_deinit
Dec 23 18:56:41 debian fastcv_simple_test64[3854]: fastcv_lib_log: ro.vendor.qti.soc_id Value 0
Dec 23 18:56:41 debian fastcv_simple_test64[3854]: fastcv_lib_log: CDSP is available
Dec 23 18:56:41 debian fastcv_simple_test64[3854]: fastcv_lib_log: GPU is available
Dec 23 18:56:41 debian fastcv_simple_test64[3854]: fastcv_lib_log: QCVAQ6_deinit
Dec 23 18:56:41 debian fastcv_simple_test64[3854]: fastrpc_apps_user.c:4667: fastrpc_apps_user_deinit done
== cdsprpcd last 30 (after) ==
Dec 23 18:38:13 debian cdsprpcd[617]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
Dec 23 18:38:13 debian cdsprpcd[617]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0xa32ec360, sc:0x13050100
Dec 23 18:38:13 debian cdsprpcd[617]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
Dec 23 18:38:13 debian cdsprpcd[617]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0xa32ec360, sc:0x13050100
Dec 23 18:38:13 debian cdsprpcd[617]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
Dec 23 18:38:13 debian cdsprpcd[617]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0xa32ec360, sc:0x13050100
Dec 23 18:52:56 debian systemd[1]: Stopping cdsprpcd.service - cDSP RPC daemon...
Dec 23 18:52:56 debian systemd[1]: cdsprpcd.service: Deactivated successfully.
Dec 23 18:52:56 debian systemd[1]: Stopped cdsprpcd.service - cDSP RPC daemon.
-- Boot 9c2a342640ff44768c356c05958ed070 --
Dec 23 18:53:04 debian systemd[1]: Starting cdsprpcd.service - cDSP RPC daemon...
Dec 23 18:53:04 debian cdsprpcd[599]: dsprpcd.c:176:CDSP daemon starting
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_apps_user.c:4788: fastrpc_apps_user_init done. default domain:3 and &fastrpc_trace:0xffffa12c2820
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_apps_user.c:4909: multidsplib_env_init: libcdsprpc.so loaded
Dec 23 18:53:04 debian cdsprpcd[599]: dsprpcd.c:183:adsp_default_listener_start called
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_apps_user.c:1992: remote_handle_open: Successfully opened handle 0x103 for '":;./\attachguestos on domain 100000 (spawn time 0 us, load time 0 us)
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_perf.c:323: fastrpc_perf_init: enabled systrace 0x0 and RPC traces (kernel 0, dsp 0) with frequency 1000
Dec 23 18:53:04 debian cdsprpcd[599]: log_config.c:448: file_watcher_thread starting for domain 100000
Dec 23 18:53:04 debian cdsprpcd[599]: log_config.c:472:file_watcher_thread: Couldn't find file cdsprpcd.farf, errno (No such file or directory) at /usr/share/hexagon-dsp/hexagon/v68;;/usr/lib/rfsa/adsp;/usr/lib/dsp;
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_apps_user.c:1803: Error 0x80000600: remote_handle64_invoke failed for module (null), handle 0xffff9c000b70, method 5 on domain 100000 (sc 0x5000000) (errno Success)
Dec 23 18:53:04 debian cdsprpcd[599]: listener_android.c:363: Warning: listener_start_thread domain support is unavailable on DSP in listener
Dec 23 18:53:04 debian cdsprpcd[599]: listener_android.c:132: listener thread starting
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_apps_user.c:1803: Error 0x80000600: remote_handle64_invoke failed for module (null), handle 0xaaaac4d92fc0, method 2 on domain 100000 (sc 0x2020200) (errno Success)
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_apps_user.c:1919: Warning 0x80000600: remote_handle_open_domain: remotectl1 domains not supported for domain 100000
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_apps_user.c:1992: remote_handle_open: Successfully opened handle 0xf05ac790 for adsp_default_listener on domain 100000 (spawn time 28754 us, load time 4712 us)
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_apps_user.c:1992: remote_handle_open: Successfully opened handle 0xf05ac9f0 for adsp_default_listener on domain 100000 (spawn time 2 us, load time 2160 us)
Dec 23 18:53:04 debian cdsprpcd[599]: fastrpc_apps_user.c:1992: remote_handle_open: Successfully opened handle 0xb for '":;./\geteventfd on domain 100000 (spawn time 0 us, load time 0 us)
Dec 23 18:53:04 debian systemd[1]: Started cdsprpcd.service - cDSP RPC daemon.
```

关键实测点：
- `dmesg | grep -iE "cdsp|adsp|fastrpc"`：运行前 31 行，运行后 31 行，`diff` 0 行。
- `journalctl -u cdsprpcd --no-pager -n 30`：运行前 31 行（含跨 boot 标记），运行后相同，`diff` 0 行；
  最后一条仍是 18:53:04 开机时的 `Started cdsprpcd.service`，本任务运行期间零新增
  （输出里 18:38:13 的历史行属于本任务前的既有日志，不是本任务触发）。
- 客户端日志（tag `fastcv_simple_test64`）只有：
  `No DSP library path found for machine [Quectel Pi H1] in any configuration file`、
  `fastrpc_apps_user_init done. default domain:3`、`multidsplib_env_init: libcdsprpc.so loaded`、
  `ro.vendor.qti.soc_id Value 0`、`CDSP is available`、`GPU is available`、`QCVAQ6_deinit`、
  `fastrpc_apps_user_deinit done`；**没有 remote_handle_open/invoke，也没有 skel 加载**。
- `ro.vendor.qti.soc_id Value 0`：库通过 GLib key file `/etc/test.conf`（group default，不存在）读该键，
  缺失时取默认 0；不影响 CPU PASS，但说明 DSP 选型/映射没有按本板配置生效。

### 为什么 test PASS 仍不算走 CDSP：枚举确认

为确认 `fastcv_simple_test64` 请求的操作模式，在板端 `/tmp/devhdr` 下载并解包
`libfastcvopt-dev`（`apt-get download`，**未安装**，随后删除该目录）查头文件：
```bash
adb -s ebaf82c6 shell 'mkdir -p /tmp/devhdr; cd /tmp/devhdr; apt-get download libfastcvopt-dev; \
  dpkg-deb -x libfastcvopt-dev_*.deb x; sed -n "155,185p" x/usr/include/fastcv/fastcv.h; \
  sed -n "585,620p" x/usr/include/fastcv/fastcvExt.h'
```

原始输出：
```text
//==============================================================================


//------------------------------------------------------------------------------
/// @brief
///    Defines operational mode of interface to allow the end developer to
///    dictate how the target optimized implementation should behave.
//------------------------------------------------------------------------------
typedef enum
{
   /// Target-optimized implementation uses lowest power consuming
   /// implementation.
   FASTCV_OP_LOW_POWER       = 0,

   /// Target-optimized implementation uses highest performance implementation.
   FASTCV_OP_PERFORMANCE     = 1,

   /// Target-optimized implementation offloads as much of the CPU as possible.
   FASTCV_OP_CPU_OFFLOAD     = 2,

   /// Target-optimized implementation uses CPU highest performance implementation.
   FASTCV_OP_CPU_PERFORMANCE = 3,

   /// Values >= 0x80000000 are reserved
   FASTCV_OP_RESERVED        = 0x80000000

} fcvOperationMode;

//------------------------------------------------------------------------------
/// @brief
///    Defines the flip directions for matrix flip functions.
---
// Declarations
//==============================================================================

//------------------------------------------------------------------------------
/// @brief
///    Defines operational mode of interface to allow the end developer to
///    dictate how the target optimized implementation should behave.
//------------------------------------------------------------------------------
typedef enum
{
   /// Target-optimized implementation uses as much QDSP Unit as possible
   /// For general DSP offloading, FASTCV_OP_EXT_QDSP is recommended
   /// For mobile targets, use FASTCV_OP_EXT_QDSP option
   FASTCV_OP_EXT_QDSP,

   /// Target-optimized implementation uses as much Graphics Processing Unit as possible
   FASTCV_OP_EXT_GPU,

   /// Target-optimized implementation uses as much ADSP Unit as possible on supported targets
   /// This mode is supported on IOT target only
   FASTCV_OP_EXT_ADSP,

   /// Target-optimized implementation uses as much CDSP Unit as possible on supported targets
   /// This mode is supported on IOT target only
   FASTCV_OP_EXT_CDSP,

   /// Target-optimized implementation uses as much MDSP Unit as possible on supported targets
   /// This mode is supported on IOT target only
   FASTCV_OP_EXT_MDSP

} fcvOperationModeExt;

//---------------------------------------------------------------------------
/// @brief
///   Selects HW units for all routines at run-time.  Can be called anytime to
///   update choice.
```

结合二进制反汇编：`fastcv_simple_test64` 在启动时 `mov w0, #3; bl fcvSetOperationMode`，
其中 3 即 `FASTCV_OP_CPU_PERFORMANCE`。因此该测试本身请求 CPU 高性能路径，
“PASS”不能作为 FastCV 在 CDSP 上执行的证据；若要验证 CDSP 需另写客户端使用
`FASTCV_OP_EXT_CDSP`（以及处理 `Quectel Pi H1` 的 machine 映射）。

---

## 7) 保留安装的包与板端遗留文件

当前板端已安装（**保留不卸**）：
```text
ii  libfastcvopt1        1.8.12-0qli1~bpo13+1 arm64  Qualcomm FastCV - shared libraries
ii  qcom-fastcv-binaries 1.8.12-0qli1~bpo13+1 all    Qualcomm FastCV - DSP binaries
ii  qcom-fastcv-utils    1.8.12-0qli1~bpo13+1 arm64  Qualcomm FastCV - utilities
```

apt 安装输出显示 `0 upgraded, 3 newly installed, 0 to remove`；仅新装上述三个包，
依赖 `libfastrpc1 (>= 1.0.9)`、`libglib2.0-0t64`、`libc6` 已满足，未拉入其它新包。

板端临时文件（均曾在 `/tmp`，18:57 外部重启后已随 tmpfs 清空）：
- `/tmp/fcdsp/`：按任务要求建立的 27 个软链目录（18:52 与 18:55 两次创建并测试）
- `/tmp/fastcv.strace`、`/tmp/fc2.strace`、`/tmp/fcdsp.strace.run`、`/tmp/out*.txt` 等探针/输出文件
- `/tmp/devhdr` 已主动删除（只是查询 dev 头文件的临时解包）

说明：测试结束时（18:56）3 个包仍为已安装状态；18:57 外部重启后复核 `dpkg -l` 仍为已安装。
未改动任何系统配置文件（未创建 `/etc/test.conf`，未编辑 conf.d yaml，未改 `/usr/share/hexagon-dsp` 实体文件）。
注：后续其他任务后来又安装了 `libfastcvopt-dev`（1.8.12-0qli1~bpo13+1），非本任务安装；本任务新装的仍是上述 3 个包。

---

## 8) 补充验证：用法/无参数行为、`/dev/fastrpc-*`、`dmesg | tail` 对比

用法/参数行为检查：`fastcv_simple_test64` 不打印 usage，也不解析参数；`--help` 与任意参数
都会直接跑完整测试（与无参数行为一致），均 `RC=0` PASS。

命令：
```bash
adb -s ebaf82c6 shell 'cd /tmp && timeout 15 /usr/bin/fastcv_simple_test64 --help > /tmp/help.out 2>&1; echo "RC=$?"; head -4 /tmp/help.out; echo ...; tail -5 /tmp/help.out'
adb -s ebaf82c6 shell 'cd /tmp && timeout 15 /usr/bin/fastcv_simple_test64 foo bar > /tmp/arg.out 2>&1; echo "RC=$?"; tail -4 /tmp/arg.out'
```

原始输出：
```text
== --help behavior
RC=0

 ---------------- test start--------------------- 


...
 ******* Checking the results 

 ******* Results match, Deinterleave Test passed 

 --------------------test end--------------------------
== bash arg behavior (arbitrary arg)
RC=0

 ******* Results match, Deinterleave Test passed 

 --------------------test end--------------------------
```

18:57 重启后的设备节点、`dmesg | tail` 运行前后对比与 `/tmp/fcdsp` 重跑：
命令：
```bash
adb -s ebaf82c6 shell 'dpkg -l qcom-fastcv-binaries qcom-fastcv-utils libfastcvopt1 | tail -3; \
  ls -l /dev/fastrpc-*; dmesg | tail -10; \
  rm -rf /tmp/fcdsp; mkdir -p /tmp/fcdsp; \
  ln -sf /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/* /tmp/fcdsp/; \
  ln -sf /usr/lib/aarch64-linux-gnu/fastcv/* /tmp/fcdsp/; \
  ln -sf /usr/lib/aarch64-linux-gnu/libfastcvopt.so* /tmp/fcdsp/; \
  ln -sf /usr/lib/aarch64-linux-gnu/fastrpc_test/* /tmp/fcdsp/; \
  cd /tmp/fcdsp && DSP_LIBRARY_PATH=/tmp/fcdsp ADSP_LIBRARY_PATH=/tmp/fcdsp \
    timeout 30 /usr/bin/fastcv_simple_test64 > /tmp/rerun.out 2>&1; echo RC=$?; tail -5 /tmp/rerun.out; \
  dmesg | tail -10; ls -l /dev/fastrpc-*'
```

原始输出（`dmesg | tail -10` 运行前后逐行一致；`/dev/fastrpc-*` 三个节点存在但本次仍未被 CDSP 会话打开，
strace 结论同第 4/5/6 节）：
```text
ii  libfastcvopt1        1.8.12-0qli1~bpo13+1 arm64        Qualcomm FastCV - shared libraries
ii  qcom-fastcv-binaries 1.8.12-0qli1~bpo13+1 all          Qualcomm FastCV - DSP binaries
ii  qcom-fastcv-utils    1.8.12-0qli1~bpo13+1 arm64        Qualcomm FastCV - utilities
== /dev/fastrpc-*
crw-r----- 1 root fastrpc 10, 264 Dec 23 18:57 /dev/fastrpc-adsp
crw-r----- 1 root fastrpc 10, 263 Dec 23 18:57 /dev/fastrpc-cdsp
crw------- 1 root root    10, 262 Dec 23 18:57 /dev/fastrpc-cdsp-secure
== dmesg tail BEFORE
[   32.369375] gcc-sc7280 100000.clock-controller: sync_state() pending due to 98c000.spi
[   33.665193] CAM_INFO: CAM-ISP: cam_isp_subdev_open: 72: ISP subdev is already opened 
[   33.665296] CAM_INFO: CAM-ICP: cam_icp_subdev_open: 83: ICP subdev is already opened 
[   33.862531] rfkill: input handler disabled
[  483.235937] hdmi-audio-codec hdmi-audio-codec.3.auto: HDMI: Unknown ELD version 0
[  483.240977] hdmi-audio-codec hdmi-audio-codec.2.auto: HDMI: Unknown ELD version 0
[  483.282041] hdmi-audio-codec hdmi-audio-codec.3.auto: HDMI: Unknown ELD version 0
[  483.284180] hdmi-audio-codec hdmi-audio-codec.3.auto: HDMI: Unknown ELD version 0
[  483.286953] hdmi-audio-codec hdmi-audio-codec.2.auto: HDMI: Unknown ELD version 0
[  483.289499] hdmi-audio-codec hdmi-audio-codec.2.auto: HDMI: Unknown ELD version 0
== create /tmp/fcdsp
fcdsp_count=28
== run with env
RC=0
 ******* Checking the results 

 ******* Results match, Deinterleave Test passed 

 --------------------test end--------------------------
== dmesg tail AFTER
[   32.369375] gcc-sc7280 100000.clock-controller: sync_state() pending due to 98c000.spi
[   33.665193] CAM_INFO: CAM-ISP: cam_isp_subdev_open: 72: ISP subdev is already opened 
[   33.665296] CAM_INFO: CAM-ICP: cam_icp_subdev_open: 83: ICP subdev is already opened 
[   33.862531] rfkill: input handler disabled
[  483.235937] hdmi-audio-codec hdmi-audio-codec.3.auto: HDMI: Unknown ELD version 0
[  483.240977] hdmi-audio-codec hdmi-audio-codec.2.auto: HDMI: Unknown ELD version 0
[  483.282041] hdmi-audio-codec hdmi-audio-codec.3.auto: HDMI: Unknown ELD version 0
[  483.284180] hdmi-audio-codec hdmi-audio-codec.3.auto: HDMI: Unknown ELD version 0
[  483.286953] hdmi-audio-codec hdmi-audio-codec.2.auto: HDMI: Unknown ELD version 0
[  483.289499] hdmi-audio-codec hdmi-audio-codec.2.auto: HDMI: Unknown ELD version 0
== /dev/fastrpc-* after
crw-r----- 1 root fastrpc 10, 264 Dec 23 18:57 /dev/fastrpc-adsp
crw-r----- 1 root fastrpc 10, 263 Dec 23 18:57 /dev/fastrpc-cdsp
crw------- 1 root root    10, 262 Dec 23 18:57 /dev/fastrpc-cdsp-secure
```

补充说明：本次重跑时 `/tmp/fcdsp` 为 28 个软链（比 18:52 首次的 27 个多 `libfastcvopt.so`，
因后续其他任务安装了 `libfastcvopt-dev`；不影响本任务结论）。

---

## 9) 2026-12-25 复查（worker3，未能重跑板端）

本次接手 task1 时尝试重新上板，板端当前不在 adb 模式：

```bash
$ adb devices -l
List of devices attached

$ lsusb | grep -iE '05c6|quectel|qualcomm'
Bus 004 Device 093: ID 05c6:9008 Qualcomm, Inc. Gobi Wireless Modem (QDL mode)
```

`/dev/ttyUSB0` 无串口输出，板子处于 QDL/EDL（`05c6:9008`），adb 无设备；
未执行任何 flash/重启操作，也未触碰其它设备。因此本次无法在板端重新执行
apt/安装/fastcv_simple_test64 验证；以上第 0~8 节为 2026-12-23 在 `ebaf82c6`
上的原始实测记录（3 个包已安装保留，未卸载）。待板子恢复 Debian adb 后可再复核
`dpkg -l qcom-fastcv-binaries qcom-fastcv-utils libfastcvopt1`。
