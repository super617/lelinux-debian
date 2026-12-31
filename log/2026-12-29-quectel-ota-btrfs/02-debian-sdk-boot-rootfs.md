# 02 — Debian SDK：rootfs / 启动 / 镜像 / 升级链路现状与 btrfs 快照 OTA 落点评估

- 日期：2026-12-29（调研执行时间以此为准）
- 范围：只读调研，未修改任何 SDK 代码，未编译 / debos / 烧录
- 仓库根：`/home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK`
- 方法：读取 `skills/`、构建脚本、`boards/quectel-pi-h1/`、`debian/recipes/`，用只读命令检查现有 `out/quectel-pi-h1/` 产物（`tar tf/xO`、`ls`、`grep`）。行号以调研当天文件内容为准。

---

## 0. 结论摘要

- 当前镜像是**单槽 ext4 rootfs + 单一 ESP 上的单一 UKI**，只写 `efi` 和 `system` 两个分区，**不写 GPT、不碰签名启动链**。
- rootfs 由 `debos` 经 `aptlocalrepo` 安装本地 deb 后打成 `rootfs.tar`；`make-flash-image.sh` 在 `fakeroot` 中把 tar 解包、写死 `/etc/fstab`（根 ext4）、用 `mke2fs -t ext4` 生成 8 GiB `system-small.img`，用 `mkfs.vfat` 生成 512 MiB `efi.img`。
- 启动：板载 UEFI 从 ESP 加载 UKI（`EFI/Linux/linux-qcm6490-idp.efi`，内含 kernel+initrd+板级 DTB+cmdline），cmdline 用 `root=/dev/disk/by-partlabel/system`；root 由 Debian `initramfs-tools` 挂载并交接 `/sbin/init`。
- 现有仓库里**没有**任何 A/B、btrfs、snapshot、rollback、OTA、fallback、growpart、overlay 的现成机制；只有：
  - 板级 `grow-rootfs` systemd 服务（对 `/dev/disk/by-partlabel/system` 执行 `resize2fs`，一次性）
  - EDL 全量重刷（`efi.img` + `system-small.img`）
  - vendor recovery / 备份恢复（`skills/flash/SKILL.md` §8，需可启动系统或 EDL + vendor 包）
- 镜像内**没有** `btrfs-progs` / `mkfs.btrfs` / `btrfs` 用户态工具（仅有内核模块 `btrfs.ko`、内核头文件、udev `64-btrfs.rules` 和未安装的 swcatalog 图标）。
- 关键约束：`system` 分区在板上已扩到 **114G**（实测 `df -h /` 114G），但文件系统上线只有 8 GiB（`SYSTEM_GIB=8`），由 `resize2fs` 首启扩容；因此**直接在现有单 `system` 分区里做 btrfs 快照（btrfs subvolume）在容量上空间充足，但要改 rootfs 文件系统类型、fstab、mkfs、grow 逻辑**；真正 A/B 双 rootfs 分区则需要改 GPT（高风险，见 §6）。

---

## 1. 当前镜像制造流程（文本图）

```
versions.env (DEBIAN_MODE/SNAPSHOT/META_QCOM_TAG/QCOM_DEB_IMAGES_COMMIT)
boards/quectel-pi-h1/board.env (KVER/DTB/CMDLINE/UKI_NAME/ESP_UKI_NAME/SYSTEM_GIB/RAWPROGRAM/FSTAB_EXTRA...)
                    │
                    ▼
./build-firmware.sh quectel-pi-h1
  1/7 tools/build-kernel-deb.sh   → out/.../local-repo/linux-image-$KVER_$KDEBVER_arm64.deb
                                     + linux-headers-$KVER_$KDEBVER_arm64.deb
  2/7 tools/build-kmods.sh        → out/.../local-repo/quectel-pi-h1-kmod-*.deb
  3/7 tools/build-vendor-debs.sh  → out/.../local-repo/quectel-pi-h1-vendor_<ver>_arm64.deb
                                     (FIRMWARE_FILES + boards/quectel-pi-h1/rootfs/ + PREBUILT_DEBS_DIR)
  4/7 tools/build-source-debs.sh  → boards/quectel-pi-h1/sources/* 的 deb
  5/7 repo_index                  → out/.../local-repo/Packages(.gz)
  6/7 debos rootfs（或工具 update-rootfs.sh 增量）
        debian/recipes/rootfs.yaml
          mmdebstrap Debian trixie
          bind mount out/.../local-repo → /media/apt-local-repo
          写 local-kernel.pref (Pin-Priority: -1)
          QLI / Debian backports apt 源
          apt-get full-upgrade --update
          install 基础包 + variant 包 + $kernelpackages(所有本地 deb)
          生成 initramfs (dpkg-divert 阻止中间生成 → 最后 update-initramfs -c -k all)
          action: pack → out/quectel-pi-h1/rootfs.tar
  7/7 tools/make-uki.sh + tools/make-flash-image.sh
        make-uki.sh:
          rootfs-x 里取 boot/vmlinuz-$KVER, boot/initrd.img-$KVER,
                     usr/lib/linux-image-$KVER/qcom/qcs6490-quectel-pi-h1.dtb
          ukify --stub debian/<board>/hw/linuxaa64.efi.stub
                --linux --initrd --devicetree --cmdline --os-release
          → out/quectel-pi-h1/linux-quectel-pi-h1.efi
        make-flash-image.sh (fakeroot):
          tar xf rootfs.tar → 写 /etc/fstab (system ext4 + efi vfat nofail + fstab.extra persist)
          改 root/debian 口令
          truncate 8G + mke2fs -t ext4 -L system -d rootfs → system-small.img
          truncate 512M + mkfs.vfat -F 32 -n efi，放 UKI/BOOTAA64/loader.conf → efi.img
          复制 rawprogram0.xml + patch0.xml（no-op）
```

证据：
- `build-firmware.sh:232`（1/7 kernel）、`:247`（2/7 drivers）、`:273`（3/7 vendor）、`:285`（4/7 source）、`:300`（5/7 index）、`:318`（6/7 rootfs）、`:372`（7/7 UKI+flash）；`:341-351` 组装 debos 参数（`-t aptlocalrepo:`、pinned 时 `-t snapshot:`）。
- `tools/make-uki.sh:24-30` 取 vmlinuz/initrd/DTB；`:56-79` 调用 `ukify build`（含 `--devicetree`、`--cmdline`）；`:88-103` 校验 PE machine `aa64` 和 `.dtb` 段。
- `tools/make-flash-image.sh:51-70` 写 fstab/改口令；`:90-96` `mke2fs -q -F -t ext4 -b 4096 -L system -d "$R"`；`:106-123` 生成 `efi.img` 并放入 `EFI/Linux/$ESP_UKI_NAME`、`EFI/BOOT/bootaa64.efi` 和 loader 配置；`:126-132` 复制 `rawprogram0.xml` 与 `patch0.xml`。

---

## 2. 当前启动链（文本图）

```
上电
  │
  ▼
板载 UEFI（签名 boot 链，SDK 不改）
  │  从 UFS 分区 `efi`（FAT32，GPT 内 label=efi，sector 6 起 512MiB）
  │  查找 ESP 上的 EFI 应用/UKI：
  │    /EFI/BOOT/bootaa64.efi（若存在，debian/<board>/hw/bootaa64.efi）
  │    /EFI/Linux/linux-qcm6490-idp.efi  ← 实际加载的 UKI（ESP_UKI_NAME）
  ▼
UKI（linux-quectel-pi-h1.efi，AArch64 PE，内含）
  - linux  : boot/vmlinuz-7.2.0-qcom-next-20260826
  - initrd : boot/initrd.img-7.2.0-qcom-next-20260826
  - dtb    : .dtb 段 = qcom/qcs6490-quectel-pi-h1.dtb（覆盖 dtb_a 分区里的 vendor 6.6 DTB）
  - cmdline: root=/dev/disk/by-partlabel/system rw rootwait
             console=tty0 console=ttyMSM0,115200n8 earlycon ...
  ▼
内核启动，运行 initramfs-tools 生成的 initramfs
  - initramfs 由 rootfs 构建末尾 `update-initramfs -c -k all` 生成（独立于内核包）
  - initramfs 内 /usr/share/initramfs-tools/scripts/local 的 mountroot()
    按 kernel cmdline `root=`（/dev/disk/by-partlabel/system，PARTLABEL=system）解析根设备
    挂载到 ${rootmnt}（默认 ext4）
  - 之后由 initramfs 的 run-init/switch_root 执行真实根上的 /sbin/init（systemd）
  ▼
systemd 读取 rootfs 的 /etc/fstab：
  /dev/disk/by-partlabel/system  /          ext4  rw,errors=remount-ro  0 1
  PARTLABEL=efi                  /boot/efi   vfat  ...,nofail,noauto     0 0
  PARTLABEL=persist              /var/persist ext4 defaults,nofail      0 2
  - quectel-pi-h1-grow-rootfs.service：oneshot，ExecStart=-/usr/sbin/resize2fs /dev/disk/by-partlabel/system
    （/var/lib/.rootfs-grown 不存在时执行；只扩文件系统，不扩分区）
```

证据：
- `boards/quectel-pi-h1/board.env:56` `UKI_NAME=linux-quectel-pi-h1.efi`；`:58` `ESP_UKI_NAME=linux-qcm6490-idp.efi`；`:61` 完整 `CMDLINE`（`root=/dev/disk/by-partlabel/system`）；`:31` DTB; `:67` `SYSTEM_GIB=8`。
- `tools/make-uki.sh:9-11` 注释说明 DTB 嵌入 UKI 的原因（dtb_a 是 vendor 6.6 DTB，7.2 内核优先用 UKI 内 DTB）；`:58-65` / `:74-79` 调用 `ukify build`。
- `tools/make-flash-image.sh:108-123` 把 UKI 拷入 ESP 的 `EFI/Linux/$ESP_UKI_NAME`。
- 生成的镜像内 fstab 证据：`out/quectel-pi-h1/flash/rootfs/etc/fstab`（与 `make-flash-image.sh:52-58` 一致）。
- 开机实测：`log/2026-12-30-camx-v4l2-in-driver/verify-evidence.txt:91`：`/dev/disk/by-partlabel/system  114G  6.2G  103G  6% /`（证明 `grow-rootfs` 已执行，system 分区实际 ~114G）。
- rootfs 内 initramfs-tools 存在：`tar tf out/quectel-pi-h1/rootfs.tar` 列出 `./usr/share/initramfs-tools/scripts/local` 及 `./etc/initramfs-tools/{hooks,scripts}/`；`tar xOf ... ./usr/share/initramfs-tools/scripts/local` 含 `mountroot()` → `local_mount_root`。
- `grow-rootfs` 服务：`boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-pi-h1-grow-rootfs.service` 全文（`ExecStart=-/usr/sbin/resize2fs /dev/disk/by-partlabel/system`、`ConditionPathExists=!/var/lib/.rootfs-grown`），并由 `multi-user.target.wants` 启用。

---

## 3. 分区表与文件系统事实

| 分区/区域 | GPT/位置（已知） | 大小 | 文件系统/内容 | 当前 SDK 是否写入 |
|---|---|---|---|---|
| `efi` | 起始 sector 6（4096B） | 131072 sectors = 512 MiB | FAT32（label `efi`）：`EFI/Linux/linux-qcm6490-idp.efi`、可选 `EFI/BOOT/bootaa64.efi`、`boot/loader/*` | **是**（`efi.img`） |
| `system` | 起始 sector 138758 | 初始镜像 2097152 sectors = 8 GiB；板上分区实际约 114 GiB（见启动日志/df 实测） | ext4（label `system`，PARTLABEL=system），`mke2fs -d` 写入整棵 rootfs；首启 `resize2fs` 扩到分区大小 | **是**（`system-small.img`） |
| `persist` | 起始 sector 131078（见 skill） | 未确认（GPT 未在仓库中） | ext4：工厂数据（含 MAC），挂 `/var/persist`（nofail） | **否**（只读挂载） |
| 签名启动链（`xbl*`, `uefi`, `tz`, `hyp`, `devcfg`, `aop`, `cdt`, `dtb_a` 等） | 由 vendor GPT 定义 | 未确认 | vendor 签名固件/分区 | **否** |
| GPT 主/备份 | — | — | 分区表 | **否** |

证据：
- `boards/quectel-pi-h1/flash/rawprogram0.xml:3-4`：两条 `<program>`，`label="efi"` start_sector 6 size_in_KB 524288.0（=512MiB，131072 sectors）；`label="system"` start_sector 138758 size_in_KB 8388608.0（=8GiB，2097152 sectors）。
- `skills/flash/SKILL.md:34-38` 分区表（`efi` 6、`persist` 131078、`system` 138758；`xbl*`/`uefi`/.../GPT 不写）；`:42` 说明 vendor `patch0.xml` 改写 GPT，SDK 不用。
- `boards/quectel-pi-h1/flash/patch0.xml` 内容为单字节 no-op（重写 EFI boot-sector 原始值 0xeb），不改 GPT。
- `tools/make-flash-image.sh:93-95` 镜像初始 8G + `mke2fs`；`:108-109` `efi.img` 512MiB + `mkfs.vfat -F 32 -n efi`。
- `boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-pi-h1-grow-rootfs.service:8` 只是 `resize2fs /dev/disk/by-partlabel/system` → 说明 `system` 分区本身大于 8 GiB，扩容不依赖 growpart/改 GPT。
- 实际分区总容量表（GPT 原始数据 / `qcom-ptool` 的 partitions.conf）**不在本仓库**（`debian/qcom-deb-images/rawprogram-ufs.xml` 只有一条 `label="image" start_sector="0"` 占位；SDK 仅复制 vendor 提供的 `rawprogram0.xml`），所以除 `df` 实测 114G 外，“精确 GPT 各分区大小 / 剩余未分配空间”标为**未确认**。
- rootfs 文件系统类型写死 ext4：`tools/make-flash-image.sh:52-55` fstab；`:94` `mke2fs -t ext4`。

---

## 4. 六问逐条回答

### Q1 当前 flash 镜像/分区是怎么生成的？写入哪些分区（哪些不动）？rootfs 现在是什么文件系统（谁 mkfs、何时、多大分区/grow 逻辑）？

1. **efi.img**：
   - `tools/make-flash-image.sh:106-123`：`truncate -s 524288K`（512 MiB）→ `mkfs.vfat -F 32 -n efi` → 建 `EFI/Linux`、`EFI/BOOT`、`boot/loader/entries`，拷入 `$UKI` 为 `EFI/Linux/$ESP_UKI_NAME`、可选 `debian/<board>/hw/bootaa64.efi` 到 `EFI/BOOT/`，写 `loader.conf` 与 `boot.conf`（`linux /EFI/Linux/<ESP_UKI_NAME>`）→ `mcopy`。
   - 输出：`out/quectel-pi-h1/flash/efi.img`（实测 536870912 字节 = 512 MiB）。
2. **system-small.img**：
   - 同一脚本在单个 `fakeroot -- bash -s` 会话中（`:47-45` 起）解包 `rootfs.tar`（`:39-40`，保留 root:root 与 setuid）、生成 `/etc/fstab`（`:51-58`，根 ext4、ESP vfat nofail+noauto）、追加 `boards/quectel-pi-h1/flash/fstab.extra`（persist，nofail，`:60-68`）、改 root/debian 口令（`:72-88`）、`truncate -s "${GIB}G"` + `mke2fs -q -F -t ext4 -b 4096 -L system -d "$R"`（`:90-96`），最后 `debugfs -R "stat ..."` 校验属主（`:98-100`）。
   - `SYSTEM_GIB=8`：`boards/quectel-pi-h1/board.env:67`。
3. **写入哪些分区**：
   - `boards/quectel-pi-h1/flash/rawprogram0.xml:3-4` 只写 `efi`（sector 6）和 `system`（sector 138758）。
   - `tools/make-flash-image.sh:126-132` 原样复制 `RAWPROGRAM` 与 `patch0.xml`；生成目录里的 `patch0.xml` 是单字节 no-op。
   - **不动**：GPT 主/备份、签名启动链（xbl/uefi/tz/hyp/devcfg/aop/cdt/dtb_a）、`persist`（只读挂载）。证据：`skills/flash/SKILL.md:34-42`；`skills/flash/SKILL.md` §1 “we only swap contents — no `patch*.xml`, no GPT rewrite”。
4. **rootfs 文件系统**：
   - 类型 **ext4**，由 `mke2fs`（e2fsprogs，宿主 `mke2fs-tools`）在 `tools/make-flash-image.sh:93-95` 的 fakeroot 会话中、rootfs 解包+改 fstab 之后生成镜像文件时创建；镜像文件初始 8 GiB。
   - 设备上的 `system` 分区比 8 GiB 大（实测挂载后 114G）：`boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-pi-h1-grow-rootfs.service:6-12` 首启执行 `resize2fs /dev/disk/by-partlabel/system`（标记文件 `/var/lib/.rootfs-grown` 防重入）。它只是**扩展文件系统**，不修改 GPT/分区表；证据：`log/2026-12-30-camx-v4l2-in-driver/verify-evidence.txt:91` `114G`。
   - `grow-rootfs` 服务由 `boards/quectel-pi-h1/rootfs/` 经 vendor deb 装入镜像（见 Q5）。

### Q2 启动链：UKI 怎么生成（工具戳/嵌入 DTB）？UEFI 从 ESP 加载 UKI？cmdline/root=？root 分区按什么标识挂载？initramfs 自带还是独立生成？谁 mount root 并 exec /sbin/init？

1. **UKI 生成**：`tools/make-uki.sh`（由 `build-firmware.sh:385` 在 7/7 阶段调用）。
   - 输入：`rootfs-x/boot/vmlinuz-$KVER`、`rootfs-x/boot/initrd.img-$KVER`、`rootfs-x/usr/lib/linux-image-$KVER/$DTB`（`board.env:31` → `qcom/qcs6490-quectel-pi-h1.dtb`）；`:24-30`。
   - **工具戳**：`STUB=${STUB:-$SDK/debian/$BOARD/hw/linuxaa64.efi.stub}`（`:36`），缺失时从 Debian `systemd-boot-efi` deb 下载（`:38-52`）。必须用 arm64 PE stub，因为容器是 amd64，ukify 默认 `linuxx64.efi.stub` 会生成 PE 0x8664 导致板子无限重启（`tools/make-uki.sh:34-35`，`skills/build/SKILL.md` Pitfall 2）；构建后脚本按 PE machine 字节校验等于 `aa64`（`tools/make-uki.sh:88-92`）。
   - **嵌入 DTB**：`--devicetree="$DTB_FILE"`（native `:62`；容器内 `:78`），构建后用 Python 检查 ELF section 名含 `.dtb`（`:94-103`）。原因：`dtb_a` 分区里是 vendor 6.6 DTB，与 7.2 内核寄存器布局不匹配，UKI 内 DTB 被内核优先采用（`tools/make-uki.sh:9-11`、`skills/build/SKILL.md` Pitfall 4）。
   - os-release：`--os-release=@$ROOTFS/usr/lib/os-release`（`:64` / `:80`）。
2. **UEFI 加载 UKI**：板载签名 UEFI 从 ESP 分区（FAT32，label `efi`）加载固定文件名 `EFI/Linux/linux-qcm6490-idp.efi`（`board.env:58` `ESP_UKI_NAME`；`tools/make-flash-image.sh:113` 把 `$UKI` 拷到该路径）。`EFI/BOOT/bootaa64.efi` 若 `debian/<board>/hw/bootaa64.efi` 存在也会拷入 ESP（`make-flash-image.sh:114-119`），否则依赖板载加载器。`skills/flash/SKILL.md:34` 记录该路径。
3. **cmdline / root=**：`board.env:61` 的 `CMDLINE` 通过 `ukify --cmdline` 嵌入 UKI；关键片段：`root=/dev/disk/by-partlabel/system rw rootwait console=tty0 console=ttyMSM0,115200n8 ...`（`console=` 顺序为串口最后，见 `skills/build/SKILL.md` Pitfall 5）。
4. **root 分区标识**：按 **PARTLABEL**（`/dev/disk/by-partlabel/system`）挂载，不是 PARTUUID。使用了：
   - cmdline：`root=/dev/disk/by-partlabel/system`（`board.env:61`）
   - fstab：`/dev/disk/by-partlabel/system / ext4 ...`（`tools/make-flash-image.sh:52-55`；`out/quectel-pi-h1/flash/rootfs/etc/fstab`）
   - grow 服务：`resize2fs /dev/disk/by-partlabel/system`
   - ESP 和 persist 在 fstab 用 `PARTLABEL=efi` / `PARTLABEL=persist`（`make-flash-image.sh:56-58`；`boards/quectel-pi-h1/flash/fstab.extra`）。
5. **initramfs 来源**：**独立生成**，不是内核包自带。
   - `debian/recipes/rootfs.yaml:640-650`（约）在构建中段用 `dpkg-divert --local --rename --add /usr/sbin/update-initramfs` 把 `update-initramfs` 指向 `/usr/bin/true`，暂停所有中途触发；
   - 收尾阶段 `debian/recipes/rootfs.yaml:881-883` 恢复 divert 并 `update-initramfs -c -k all` 生成 `/boot/initrd.img-$KVER`；
   - 增量路径 `tools/update-rootfs.sh:178-183` 做同样的恢复 + `update-initramfs -c -k all` 并断言 `/boot/initrd.img-$KVER` 存在；
   - `rootfs.tar` 内实测有 `./boot/initrd.img-7.2.0-qcom-next-20260826`；`tools/make-uki.sh:25` 把它打进 UKI；`:18-19` 注释直接称独立 initrd。
6. **谁 mount root 并 exec `/sbin/init`**：
   - Debian `initramfs-tools`（`initramfs-tools` / `initramfs-tools-core` 已在 rootfs dpkg status 中）生成 initramfs；其 `/usr/share/initramfs-tools/scripts/local` 的 `mountroot()` → `local_mount_root` 在 initramfs 阶段按 `root=` 解析 `/dev/disk/by-partlabel/system`、按 fstab/默认 ext4 挂载到 `${rootmnt}`；
   - 随后 `initramfs-tools` 的 init 脚本执行 `run-init`/switch_root 进入真实根并 `exec /sbin/init`（systemd）；rootfs 内 systemd 启动后按 fstab 处理 `/boot/efi`（noauto,nofail）与 `/var/persist`（nofail）。
   - 证据：`tar xOf out/quectel-pi-h1/rootfs.tar ./usr/share/initramfs-tools/scripts/local`（`mountroot()`）；`debian/recipes/rootfs.yaml:881-883`；`out/quectel-pi-h1/rootfs.tar` 存在 `./usr/share/initramfs-tools/scripts/local` 与 `./etc/initramfs-tools/{hooks,scripts}/`。

### Q3 根文件系统内容由谁产出：debos 配方层次、aptlocalrepo 机制、rolling/pinned、apt upgrade 对 rootfs 的影响（内核为何锁版本 `local-kernel.pref`）

1. **debos 配方层次**：
   - 主配方 `debian/recipes/rootfs.yaml`（`build-firmware.sh:333-351` 每次全量构建时拷贝到 `debian/qcom-deb-images/debos-recipes/` 并运行 `rootfs.yaml`，因为 debos overlay 路径相对 recipe 目录）；调用 `variant.yaml` 装桌面/精简包（`rootfs.yaml:735` 附近 `action: recipe` + `$variantfile`）。
   - 动作顺序：`mmdebstrap` 基础 Debian trixie（`:84-102`）→ 若 pinned 则删 mmdebstrap apt.conf → bind mount 本地 repo（`:128-146`）→ 写 `local-kernel.pref`（`:148-155`）→ 写 `/etc/buildinfo` → 写 Debian/backports/QLI apt sources（`:211-350`）→ pinned 时派生 snapshot sources → `apt-get -y full-upgrade --update`（`:407`）→ 装基础包、variant 包、内核依赖（`initramfs-tools`/`kmod`/`linux-base`）与 `$kernelpackages`（内含所有 local-repo deb）→ 最后生成 initramfs（`:881-883`）→ 解挂并删除 local repo source（`:890-905`）→ `action: pack` 输出 `rootfs.tar`（`:938-940`）。
2. **aptlocalrepo 机制**：
   - `build-firmware.sh:335-336` 设置 `APTLOCALREPO`（容器模式 `/recipes/out/<board>/local-repo`，`USE_NATIVE=1` 时宿主绝对路径），`:341-345` 传给 debos `-t aptlocalrepo:...`；所有 local-repo 包名由 `repo_packages` 汇总进 `-t kernelpackages:`（`build-firmware.sh:308-316`）。
   - `debian/recipes/rootfs.yaml:128-146`：`mount --bind {{$aptlocalrepo}} ${ROOTDIR}/media/apt-local-repo`，写 `/etc/apt/sources.list.d/apt-local-repo.sources`（`file:///media/apt-local-repo`，`Trusted: yes`）。
   - 构建期安装；**板上不存在**该 apt 源（最后删除并解挂，`rootfs.yaml:890-905`；`tools/update-rootfs.sh:189-193`）。因此板上的 `apt upgrade` 无法安装新 vendor deb / 内核（`skills/rootfs-update/SKILL.md:47-49`，`skills/vendor-packaging/SKILL.md:168-171`）。
   - 增量路径：`tools/update-rootfs.sh` 解包现有 `rootfs.tar`、bind mount `$REPO`、仅对本地源 `apt-get update`、`apt-get install --reinstall --allow-downgrades` 固定版本（`:147-153`）、清旧内核、重生成 initramfs（`:178-183`）、重打包并更新 `rootfs.tar.id`（`:215-218`）。
3. **rolling / pinned**：
   - `versions.env:24-33`：`DEBIAN_MODE` 默认 `rolling`，可选 `pinned`；`SNAPSHOT=20261001T000000Z` 仅 pinned 用。
   - rolling：`deb.debian.org` + QLI 实时源；pinned：`mmdebstrap` 用 `snapshot.debian.org`（`rootfs.yaml:94`）、recipe 把每个源 URL 改写到 snapshot 并 `apt-snapshot-toggle enable`，镜像中提供 `/usr/local/bin/apt-snapshot-toggle`（`rootfs.yaml:158-186` / `:372-402`）；结束时改回 live mirrors（`rootfs.yaml:909-912`）。注意：pinned 仍非离线，只是可复现（`skills/rootfs-update/SKILL.md:40`）。pinned 构建**从未在硬件验证**（`skills/known-issues/SKILL.md` §5）。
4. **apt upgrade 对 rootfs 的影响**：
   - rolling 模式下 Debian/QCA 用户态包、QLI 用户态包可被 `apt upgrade` 移动；内核 `linux-image-*`/`linux-headers-*`/`linux-libc-dev` 被 `local-kernel.pref` 锁死；vendor/kmod deb 不存在于板上源（不能升级）（`skills/rootfs-update/SKILL.md:43-50` 表格）。
   - **为什么锁内核**：镜像必须运行本 SDK 从 meta-qcom 固定源构建的内核（`tools/lib.sh:kernel_pins` 由 `meta-qcom` tag 推导 `KVER`/`KDEBVER`，`skills/kernel-build/SKILL.md` §1）；QLI 源里的 `linux-image-qcom-next` 是滚动 metapackage，会解析到 7.3/7.4 等不同内核（`skills/build/SKILL.md` §1 表格实测）；若 `apt upgrade` 装上 QLI 内核，会与当前 `msm.ko` 等模块 vermagic/DTB 不匹配，破坏启动。因此 `rootfs.yaml:148-155` 写入：
     ```
     Package: linux-image-* linux-headers-* linux-libc-dev
     Pin: release o=Qualcomm
     Pin-Priority: -1
     ```
     实测镜像中该文件存在（`out/quectel-pi-h1/rootfs.tar ./etc/apt/preferences.d/local-kernel.pref`）。
   - 新内核不通过 apt 进入运行板：需重编镜像/重刷（`skills/rootfs-update/SKILL.md:74-110`）；板上手工 `dpkg -i` 新内核 deb 时 UKI 里的 DTB 仍是旧的（`rootfs-update §3` 陷阱）。

### Q4 现有 A/B、快照、回滚、恢复机制（搜 btrfs / snapshot / rollback / ota / recovery / fallback / growpart / overlay，包括 debian/ 和 boards/）

按仓库只读检索（`grep -rn -Ei 'btrfs|snapshot|rollback|ota|recovery|fallback|overlay' boards/ debian/recipes/ tools/ versions.env`，以及 `skills/`、`~/.agents/skills` 相关技能）结果：

| 关键词 | 现状 |
|---|---|
| **btrfs** | SDK 无 btrfs 用户态/构建逻辑。仅：内核已编 `btrfs.ko`（`tar tf out/quectel-pi-h1/rootfs.tar` 见 `./usr/lib/modules/7.2.0-qcom-next-20260826/kernel/fs/btrfs/btrfs.ko`）、内核头文件、`/usr/lib/udev/rules.d/64-btrfs.rules`、swcatalog 中 btrfs-assistant 图标（仅图标，无 btrfs-progs 包）。dpkg status 无 `btrfs-progs`/`snapper`/`timeshift`，`/usr/sbin` 无 `mkfs.btrfs`/`btrfs`。`rootfs.tar` 无 `btrfs-progs`。 |
| **snapshot** | 仅指 apt 快照源（`DEBIAN_MODE=pinned` → `SNAPSHOT` / `apt-snapshot-toggle`，`versions.env:33`、`rootfs.yaml` 内 snapshot 逻辑）；**不是**文件系统快照。 |
| **rollback** | 仅 `skills/flash/SKILL.md` §8（EDL 全量恢复 / `backup/` + `rollback-boot.sh`，需可启动系统）；无 rootfs 回滚机制；无代码实现对 btrfs rollback。 |
| **ota / recovery / fallback** | `recovery`：`skills/flash/SKILL.md` 的 vendor recovery（`rawprogram{0..5}.xml`+`patch{0..5}.xml`）与 EDL；`fwupd` 在镜像中（用于 UEFI capsule 更新，`rootfs.yaml` 基础包列表），但无 rootfs OTA 框架。`fallback`：仅业务代码/注释（atci/yt6801/LED 等），与 OTA 无关。 |
| **growpart** | 无 `growpart`/`parted`/`sfdisk`。只有板级 `quectel-pi-h1-grow-rootfs.service`（`resize2fs`，`boards/quectel-pi-h1/rootfs/etc/systemd/system/...`）。 |
| **overlay** | 仅 debos 的 `overlay` 动作 / `$overlays` 变量（`debian/recipes/rootfs.yaml` 内，upstream 机制；当前 build-firmware 未使用 `-t overlays`）。无 overlayfs rootfs 机制。 |
| **A/B 分区** | 无。`rawprogram0.xml` 只有单个 `system` 分区；`board.env`/`rootfs.yaml` 无 boot slot / A/B 切换逻辑。 |

结论：当前**没有任何文件级/分区块级 A/B/快照/回滚机制**；恢复路径只有 EDL 重刷单槽镜像，或 vendor 恢复包。

### Q5 打包通道：.deb 如何产出（`build-vendor-debs.sh` / local-repo / `repo_put`）；若要加 btrfs-progs、initramfs-tools 钩子脚本、systemd 服务，按 `skills/vendor-packaging` 该走什么通道、放哪？

1. **三个生产者 + 发布**（`skills/vendor-packaging/SKILL.md:33-39`、`:46-58`）：
   - kernel：`tools/build-kernel-deb.sh` → `linux-image-$KVER_$KDEBVER_arm64.deb`、`linux-headers-...deb`（`linux-libc-dev` 不发布）。
   - driver：`tools/build-kmods.sh` → 每个 `boards/<board>/kmods/<name>.conf` 一个 `<board>-kmod-<module>.deb`。
   - vendor：`tools/build-vendor-debs.sh` → `$VENDOR_PKG`（`quectel-pi-h1-vendor_${VENDOR_VER}+${KDEBVER}_arm64.deb`）：`FIRMWARE_FILES` → `/usr/lib/firmware/`；`boards/<board>/rootfs/` 原样 `cp -a` 到 `/`；可选 `PREBUILT_DEBS_DIR` 里的现成 deb 原样发布。`Depends: linux-image-$KVER (= $KDEBVER)`，`dpkg-deb --root-owner-group`，`repo_put` 覆盖同名包并调 `repo_index`（`tools/build-vendor-debs.sh:92-138`；`tools/lib.sh` 的 `repo_put`/`repo_index`）。
   - local-repo：`out/<board>/local-repo/`；`build-firmware.sh` 用 `repo_packages` 把所有包名传给 debos `kernelpackages`，由 `rootfs.yaml` 的 `aptlocalrepo` 安装（`build-firmware.sh:308-316`、`:341-351`）。
2. **按 `skills/vendor-packaging/SKILL.md` 的强制规则**：禁止 `cp/install` 到 rootfs、禁止每文件 debos overlay、`out/kmod` 已废弃（`:22-30`）；任何非 Debian/QLI 源的板级资源都必须**打成 deb 进 local-repo，由 aptlocalrepo 安装**（`:18-20`）。
3. **接 btrfs 时三类资源该走哪条通道/放哪**：
   - **`btrfs-progs`（用户态工具，含 `mkfs.btrfs`/`btrfs`/`btrfsck`）**：
     - 首选：Debian 官方 trixie 包（rolling 下直接 `apt` 从 deb.debian.org 安装；pinned 下由 snapshot 源提供）。在 `debian/recipes/rootfs.yaml` 的 foundational apt 包列表（约 `:430-470`，现有 `dosfstools`/`e2fsprogs` 旁）加 `btrfs-progs` 即可。
     - 若 QLI 或定制版本需要固定/预编译：放到 `boards/quectel-pi-h1/debs/`（`PREBUILT_DEBS_DIR=boards/quectel-pi-h1/debs`，`board.env:51`），`build-vendor-debs.sh` 校验后 `repo_put` 发布（`includes` 规则要求 prebuilt deb 若依赖 `linux-image-*` 必须精确 pin `$KER_DEBVER`；与内核无关的 `btrfs-progs` 无需 pin 内核，但 `PREBUILT_DEBS_REQUIRE_KERNEL=yes` 需确认是否要求所有 prebuilt 都必须带内核依赖——当前 `board.env:53` 置 yes，规则见 `skills/vendor-packaging/SKILL.md:133-146` / `tools/build-vendor-debs.sh:28-49`，加预编译包时需注意）。
   - **initramfs-tools 钩子脚本**（例如 btrfs 根挂载、`/etc/initramfs-tools/scripts/local-top/*`、`hooks/*`、`/etc/initramfs-tools/conf.d/*`）：
     - 属于板级文件，放到 `boards/quectel-pi-h1/rootfs/` 对应路径（如 `boards/quectel-pi-h1/rootfs/etc/initramfs-tools/scripts/local-top/...`、`.../hooks/...`），由 `tools/build-vendor-debs.sh` 经 vendor deb 安装（`boards/<board>/rootfs/` 原样到 `/`，`skills/vendor-packaging/SKILL.md:120-129`）。`rootfs.yaml:881-883` 的 `update-initramfs -c -k all` 会在构建末尾自动把钩子/脚本装入 initramfs。
     - 若逻辑需要随独立包分发，也可新建板级 source deb（`boards/quectel-pi-h1/sources/*/build.sh`，`build-firmware.sh:285-298` 的 `build-source-debs.sh` 通道），但仓库既有的板级文件默认走 vendor deb 的 `rootfs/` 通道。
   - **systemd 服务**（如 `btrfs-scrub`、回滚切换、`grow` 替代/新增 unit）：
     - 同样放 `boards/quectel-pi-h1/rootfs/etc/systemd/system/<unit>.service` 及 `multi-user.target.wants/` 相对软链（保持 `cp -a` 语义，`skills/vendor-packaging/SKILL.md:120-123`），由 vendor deb 安装；现有例子：`quectel-pi-h1-grow-rootfs.service`。
     - 注意：服务如果依赖 `btrfs-progs`，需在 vendor deb 的 `Depends` 中声明或依赖基础包已安装（当前 vendor deb control 只 `Depends: linux-image-$KVER (= $KDEBVER)`，`tools/build-vendor-debs.sh:104-107`；若要让 apt 拉取 `btrfs-progs` 需扩展 control 或在 recipe 基础包中安装）。

### Q6 平台约束：存储介质总大小与现有分区表剩余空间；是否存在第二个可用 rootfs 分区；能否不改 GPT 做 A/B 与快照；若必须改 GPT 风险点

1. **存储介质与总容量**：UFS（`qdl -s ufs`，`skills/flash/SKILL.md:132`；`skills/supported-chips/SKILL.md:87` 记录 UFS 为存储）。总容量**未确认**（仓库内无 vendor GPT/`partitions.conf`/磁盘全量 xml；`debian/qcom-deb-images/rawprogram-ufs.xml` 只是 `label="image"` 占位）。间接实测：板上 `/dev/disk/by-partlabel/system` 挂载后 `df` 为 `114G`（`log/2026-12-30-camx-v4l2-in-driver/verify-evidence.txt:91`），即 `system` 分区大小至少 ~114 GiB。
2. **现有分区表剩余空间**：**未确认**（无 GPT 原始表/`qcom-ptool` `partitions.conf` 在仓库；只能确认 `system` 分区 114 GiB、初始镜像只占用 8 GiB 文件系统，文件系统侧剩余约 103G（`verify-evidence.txt:91` `103G avail`））。
3. **第二个 rootfs 分区**：**不存在**。`rawprogram0.xml` 只有一条 `label="system"`；`board.env` 与 flash 脚本无第二 rootfs 分区/slot 定义；GPT 由 vendor 提供且 SDK 从不重写（`skills/flash/SKILL.md:34-42`）。
4. **能否不改 GPT 做 A/B 与快照**：
   - **快照（btrfs subvolume / 回滚）**：可以在**不改 GPT** 的前提下，把现有 `system` 分区改成 btrfs 并在其中划子卷（如 `@`/`@home`/`@snapshots`）实现原子快照与回滚；容量上分区 ~114G，充足（`df` 证据）。但需要改：
     - `tools/make-flash-image.sh:90-95` 的 `mke2fs -t ext4` → `mkfs.btrfs`（且 `-d rootfs` 方式要改为可复制目录的构建方式，如先建 loop/btrfs 或 `mkfs.btrfs` 后挂载/`btrfs restore` 或使用 `mkfs.btrfs --rootdir`；具体取决于宿主 btrfs-progs 版本）；
     - `tools/make-flash-image.sh:52-55` 的 fstab 根 `ext4` → `btrfs`；
     - 首启 `resize2fs` 服务（`quectel-pi-h1-grow-rootfs.service`）不能用于 btrfs（btrfs 可在挂载时自动扩到分区大小，或 `btrfs filesystem resize max /`），需替换/移除；
     - `rootfs.yaml` 需安装 `btrfs-progs`（见 Q5）；
     - 启动链/initramfs 需处理 btrfs 挂载（`fsck`、`btrfs` 模块/工具入 initramfs；`initramfs-tools` 需在钩子中确保 btrfs 支持）。
     - 这些改动不触及 GPT。
   - **A/B（双 rootfs 槽位切换）**：不改 GPT 无法获得独立的第二 rootfs 分区；可在单 `system` 上做 btrfs 双子卷快照（`@blue`/`@green` + UKI/bootloader 选择），但启动选择与回滚仍需自定义（cmdline 指向子卷 `rootflags=subvol=@blue`、或 initramfs 选择），且 UKI 在单一 ESP 上；若要求物理 A/B 分区，则必须改 GPT。
5. **为什么当前不能直接做 OTA**：除上述外，`local-kernel.pref` 锁内核版本且 UKI 内含 DTB（`rootfs-update §3`），A/B 槽位需要同时管理 UKI 与 DTB 版本；ESP 只有 512 MiB，且当前只有单一 UKI 名（`linux-qcm6490-idp.efi`，板载 UEFI 固定加载），无启动失败回退/尝试计数机制。
6. **若必须改 GPT 的风险点**（引 `skills/flash/SKILL.md`）：
   - `skills/flash/SKILL.md:42`：vendor `patch0.xml` 会通过 `gpt_main0.bin`/`gpt_backup0.bin` 重写主/备份 GPT headers，SDK 有意不使用；
   - `skills/flash/SKILL.md:44-50`：不能加 vendor 的 `arch_*_WIPE_PARTITIONS.xml`/`*_BLANK_GPT.xml`，它们会擦 GPT 与 `persist`；
   - 改 GPT 可能丢掉 `persist`（工厂 MAC/校准数据在 `persist`，`skills/flash/SKILL.md:35`、`:96-102`），且一旦 GPT 损坏板子无法启动，只能靠 vendor recovery 的 `rawprogram{0..5}.xml` + `patch{0..5}.xml`（`skills/flash/SKILL.md` §8.2）整盘恢复（含签名启动链 + 全部 6 个 LUN），风险高；
   - 另外 `boards/quectel-pi-h1/README.md` 明确“Do not flash `patch*.xml`; it touches GPT and `persist`.”；`skills/flash/SKILL.md` 标题为“we only swap contents — no `patch*.xml`, no GPT rewrite”。

---

## 5. 现状对 btrfs 快照 OTA 的障碍清单

1. **文件系统写死 ext4**：`make-flash-image.sh:52-55` fstab、`:90-96` `mke2fs -t ext4`；`system-small.img` 初始 8 GiB 为 ext4。
2. **无 btrfs 用户态工具**：`rootfs.tar` 中无 `btrfs-progs`/`mkfs.btrfs`/`btrfs`（dpkg status 仅 `initramfs-tools` 等；`btrfs.ko` 只是内核模块）；需在 recipe 基础包/`boards/quectel-pi-h1/debs` 加包并确保 initramfs 包含 btrfs 工具/模块。
3. **grow 逻辑是 ext4 专用**：`quectel-pi-h1-grow-rootfs.service` 对 `/dev/disk/by-partlabel/system` 执行 `resize2fs`；btrfs 需改为 `btrfs filesystem resize max` 或挂载自动扩，且需处理 `/var/lib/.rootfs-grown` 语义。
4. **单槽单 UKI，无 A/B 槽位与回滚协议**：
   - `rawprogram0.xml` 只有单个 `efi` + 单个 `system`；
   - ESP 只放一个 `EFI/Linux/linux-qcm6490-idp.efi`，板载 UEFI 固定加载该名（`board.env:58`、`make-flash-image.sh:113`）；
   - 无启动尝试计数、健康检查、失败回退（fallback）、回滚切换逻辑（全仓库检索 none）。
5. **内核/DTB 版本耦合**：
   - `local-kernel.pref` `Pin-Priority: -1` 锁 `linux-image-*` / `linux-headers-*` / `linux-libc-dev`（`rootfs.yaml:148-155`），板上无法 apt 升级内核；
   - UKI 内含板级 DTB 与 initrd（`make-uki.sh:58-79`），新 DTB/UKI 必须重刷 ESP 或由 OTA 同时更新 ESP slot，当前无 p2/p3 ESP A/B（仅 512MiB 单 ESP，`efi.img` 大小固定）。
6. **升级通道仍是“重刷整槽”**：
   - 板上 local-repo 不可见（`rootfs.yaml:890-905`、`rootfs-update §2`），vendor/kmod deb 不能通过 apt 升级；
   - 现有增量路径 `tools/update-rootfs.sh` 只更新 `rootfs.tar`，不是板上 OTA（`build-firmware.sh` stage 6 在宿主上做）；
   - 无 OTA 元数据（版本清单、差分、签名、回滚点）与校验机制；`fwupd` 仅在镜像中用于 UEFI capsule，未接 rootfs/UKI 更新。
7. **GPT/分区约束**：
   - SDK 铁律不改 GPT（`skills/flash/SKILL.md:34-44`），单 `system` 分区 ~114G 可用但没有第二 rootfs 分区；
   - 若要求物理 A/B 分区或新建 `system_b`/`esp_b`，必须改 GPT，存在破坏 `persist`/启动链与需整盘 vendor recovery 的高风险（`skills/flash/SKILL.md` §8.2）。
8. **initramfs 与 UKI 的职责边界**：
   - initramfs 由 `rootfs.yaml:881-883` 在构建末尾生成，打包进 UKI；若无 btrfs hook，initramfs 不支持 btrfs 根/子卷挂载/回滚选择；
   - UKI 单文件同时含 kernel+initrd+DTB，更新 rootfs 内 kernel deb 不会自动刷新 ESP 上的 UKI（`rootfs-update §3` 明确陷阱）。
9. **多板级逻辑在共享 recipe**：`debian/recipes/rootfs.yaml` 已出现板级路径/文件（known-issues B1/B5），加 btrfs OTA 逻辑时需按 `skills/vendor-packaging` 放 `boards/quectel-pi-h1/rootfs/`，避免污染共享 recipe。
10. **实测缺口（不可声明已支持）**：
    - `debian/qcom-deb-images` 内的 GPT 分区表/总容量/剩余空间**未确认**（仅知 `system` 114G 实测、`efi` 512MiB 镜像）；
    - `skills/known-issues` 记录 `DEBIAN_MODE=pinned` 从未在硬件验证；`local-kernel.pref` 也尚未在板上用 `apt upgrade` 复验（`rootfs-update §7`）；
    - btrfs on this UFS/GPT + UKI 启动链**未验证**（无现成实验数据）。

---

## 6. 复核命令（只读，可重跑；本轮已执行）

```bash
cd /home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK
# 分区/镜像事实
cat boards/quectel-pi-h1/flash/rawprogram0.xml
cat boards/quectel-pi-h1/flash/fstab.extra
ls -l out/quectel-pi-h1/flash/{efi.img,system-small.img,rawprogram0.xml,patch0.xml}
# rootfs 内 btrfs / initramfs / fstab 与内核 pin
tar tf out/quectel-pi-h1/rootfs.tar | grep -Ei 'btrfs|mkfs\.|initramfs-tools/scripts/local$'
tar xOf out/quectel-pi-h1/rootfs.tar ./var/lib/dpkg/status | grep -E '^Package: .*(btrfs|snapper|initramfs)'
tar xOf out/quectel-pi-h1/rootfs.tar ./boot/ 2>/dev/null || tar tf out/quectel-pi-h1/rootfs.tar | grep '^\./boot/'
cat out/quectel-pi-h1/flash/rootfs/etc/fstab
# 全文关键字检索（排除厂商驱动源码噪声）
grep -rn -Ei 'btrfs|snapshot|rollback|ota|recovery|fallback|growpart|overlay' boards/quectel-pi-h1/rootfs boards/quectel-pi-h1/flash tools/ debian/recipes/ versions.env
```

---

## 7. 未确认项（明确列出，避免误当事实）

- UFS 总容量、GPT 全部分区及未分配空间：**未确认**（仓库内无 vendor GPT/partition XML；需 vendor 分区目录或板上 `sgdisk -p`/`lsblk` 实测）。
- `system` 分区的确切 GPT 大小/起始分区表数值：仅由 `df -h /` 实测 ~114G 与 `rawprogram0.xml` 初始 8 GiB 镜像反推；精确 GPT 数值**未确认**。
- `rootfs.tar` 是否含 `btrfs-progs`（当前仓库 `out/quectel-pi-h1/rootfs.tar` 实测无）；`btrfs` 内核模块是否能随 initramfs 自动加载、UFS 上 btrfs 的稳定性**未验证**。
- 现有 `/boot/efi` 挂载是 `noauto`（`make-flash-image.sh:56-58`），板上是否实际挂载 ESP 供 OTA 写入**未验证**。
- `skills/flash/SKILL.md` 提到的 `backup/`、`rollback-boot.sh`、`esp-backup.tgz` 不在仓库内（位于历史工作目录），路径/内容**未确认**。
