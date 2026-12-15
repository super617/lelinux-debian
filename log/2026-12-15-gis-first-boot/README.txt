2026-12-15  GIS 首启向导建号：失败复现与根因（含 Debian 侧漏掉的文件）

================================================================================
一、目标
================================================================================
首次开机由 gnome-initial-setup(GIS) 向导引导用户创建第一个账户，镜像不预置账号。

================================================================================
二、结论先说
================================================================================
GIS 本身的两个缺陷（包没装、AccountsService 配置被截断）只是表层。
真正让向导起不来的是三重叠加：

  1. Debian 构建用的 QLI 预编译内核包里没有 LT9611UXD 驱动
     => 没有 /dev/dri/card0
  2. rootfs 里没有 /lib/firmware/LT9611UXD.bin
  3. 内核里 CONFIG_DRM_LONTIUM_LT9611C=m，会抢 i2c0 0x41，把 UXD 挤掉

没有 DRM -> logind 判定 seat0 CanGraphical=no -> gdm 无法创建图形会话
-> pam 会话开了又关 -> GIS 永远不出现。

补充坑（排查中被引入/掩盖真相的）：
  - 装 xserver-xorg-core 后，Xorg 打不开 VT，崩溃写 core 到 cwd
    (/run/gnome-initial-setup)，450 个 core 填满 735M tmpfs /run，
    导致 logind 连 seat 数据都写不进去，所有会话失败，症状被放大。
  - /tmp/.X11-unix 被 gnome-initial-setup 用户创建，属主不是 root，
    gnome-shell 报 "Wrong ownership for directory"，随后 SIGTRAP 退出。

================================================================================
三、证据（按层，可复现）
================================================================================
1) GNOME 包未安装（表层，已修）
   $ dpkg -l gnome-initial-setup
   un  gnome-initial-setup <none> (no description available)
   $ ls /usr/libexec/gnome-initial-setup
   No such file or directory

2) AccountsService 配置被截断为 0 字节（表层，已修）
   recipe 里写成一行：
     mkdir -p /var/lib/AccountsService/users      cat > .../gnome-initial-setup <<'EOF'
   shell 解析成 `mkdir -p A cat` + 重定向，heredoc 被丢弃。
   构建产物：-rw------- 0 bytes /var/lib/AccountsService/users/gnome-initial-setup

3) 没有 DRM 设备（根因层）
   $ ls /sys/class/drm/
   version
   $ ls /dev/dri
   No such file or directory
   $ loginctl show-seat seat0 | grep CanGraphical
   CanGraphical=no
   $ dmesg | grep lt9611
   lt9611c 0-0041: failed to read chip id.
   lt9611uxc 0-002b: failed to read revision: -6

4) LT9611UXD 驱动不在 QLI 内核包里
   $ dpkg -L linux-image-7.2.0-qcom-next-20260826 | grep lt9611
   .../bridge/lontium-lt9611.ko
   .../bridge/lontium-lt9611c.ko
   .../bridge/lontium-lt9611uxc.ko
   （没有 lontium-lt9611uxd.ko）

5) Le/QLI 内核树里其实编出来了，但 Debian 构建从不拷贝
   le2.1/kernel/drivers/gpu/drm/bridge/lontium-lt9611uxd.ko   (758320 B, 12-15 13:01)
   与板上内核 vermagic 一致：
     7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64

6) firmware 在仓库里，但 Debian rootfs 没有
   le2.1/meta-quectel/recipes-quectel/gpu-drm/files/lt9611uxd-firmware/LT9611UXD.bin
   (34697 B, git 跟踪)
   板上/构建产物：/lib/firmware/LT9611UXD.bin 不存在

7) 补上驱动+firmware 后 DRM 立即恢复（验证根因）
   $ insmod lt9611uxd-nobtf.ko
   lt9611uxd 0-0041: HDMI connected
   lt9611uxd 0-0041: MCU HPD ready (retry 0)
   lt9611uxd 0-0041: hactive=2560, vactive=1440
   $ ls /dev/dri
   card0 renderD128
   $ loginctl show-seat seat0 | grep CanGraphical
   CanGraphical=yes

8) 有 DRM 后 wayland 会话起来，greeter 正常
   gnome-shell: Running GNOME Shell (using mutter 48.7) as a Wayland display server
   gnome-shell: Added device '/dev/dri/card0' (msm) using atomic mode setting.
   gnome-shell: Registering session with GDM

9) 残留两个 mirrored 问题
   - /tmp/.X11-unix 属主为 gnome-initial-setup:nogroup
     gnome-shell: Failed to start X Wayland: Wrong ownership for directory "/tmp/.X11-unix"
     chown root:root 之后 greeter 会话不再 SIGTRAP
   - le2.1 编译的 .ko 带 .BTF 段，QLI 内核拒绝：
     failed to validate module [lontium_lt9611uxd] BTF: -22
     objcopy --remove-section .BTF 后可加载（正式做法应在 QLI 内核配置下重编）

================================================================================
四、Debian 侧漏掉的文件清单（本次要固化的）
================================================================================
  1. /lib/firmware/LT9611UXD.bin
     来源：le2.1/meta-quectel/recipes-quectel/gpu-drm/files/lt9611uxd-firmware/
  2. /lib/modules/7.2.0-qcom-next-20260826/kernel/drivers/gpu/drm/bridge/lontium-lt9611uxd.ko
     来源：le2.1/kernel/drivers/gpu/drm/bridge/（需去 BTF 或按 QLI 配置重编）
  3. gnome-initial-setup 包（variant yaml，已加）
  4. /tmp/.X11-unix 属主 root:root（tmpfiles）
  5. lt9611c 驱动不得抢 0x41（board README 要求 CONFIG_DRM_LONTIUM_LT9611C=n）

================================================================================
五、复现步骤（当前板子，临时验证用）
================================================================================
  adb push le2.1/.../LT9611UXD.bin /tmp/ && adb shell cp /tmp/LT9611UXD.bin /lib/firmware/
  objcopy 去掉 .BTF 后 push .ko，insmod
  chown root:root /tmp/.X11-unix
  systemctl restart gdm3
  # 期望：/dev/dri/card0 出现，gnome-shell 有 wayland 会话

================================================================================
六、固化方案（待实施）
================================================================================
  见本轮代码改动：
  - build-firmware.sh：rootfs.tar 产出后，注入 firmware 与 lt9611uxd.ko（去 BTF）
  - rootfs yaml：tmpfiles 增加 /tmp/.X11-unix 1777 root root
  - variant yaml：gnome-initial-setup 包（已完成）
  - 长期：QLI 内核配置禁用 LT9611C，并在目标内核配置下重编 lt9611uxd，
          避免 BTF/strip 这种绕法
