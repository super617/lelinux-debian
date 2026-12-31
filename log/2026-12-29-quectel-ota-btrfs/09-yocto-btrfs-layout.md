# 09 — 1.7 QuecPi QCLinux (Yocto) btrfs 镜像空间分配与自动扩展拆解

- 日期：2026-12-31
- 性质：只读静态分析 + 读取 1.7 树内已有构建产物/日志；**未编译、未烧录、未上板**；未修改 1.7 树与 Debian SDK 任何代码
- 代码根：`/home/igni/Downloads/debian/1.7-QuecPi-QCLinux-BL01/`
- Debian 侧对照基线：`log/2026-12-29-quectel-ota-btrfs/07-fix-image-size.md`、`08-size-bump.md`、`02-debian-sdk-boot-rootfs.md` 以及当前 `tools/make-flash-image.sh`、`boards/quectel-pi-h1/`
- 说明：01 报告已拆过 OTA 子卷/`@V0/@V1/@backup`/`current_vol`/`restore_flag`/`boot_attempts`，本文不重复，只在"与 OTA 的配合"处引用 `01-yocto-ota-mechanism.md`

---

## 1. 结论先行

1. **1.7 的 btrfs 根镜像就是 OE 默认 `IMAGE_CMD:btrfs`**：`layers/poky/meta/classes-recipe/image_types.bbclass:104-111`，命令为
   `dd if=/dev/zero of=<img> seek=${ROOTFS_SIZE} count=0 bs=1024` 然后
   `mkfs.btrfs -n 4096 --shrink -r ${IMAGE_ROOTFS} <img>`（`EXTRA_IMAGECMD:btrfs ?= "-n 4096 --shrink"`，同文件 `:277`），
   使用的是 poky 的 **btrfs-tools-native 6.7.1**（`layers/poky/meta/recipes-devtools/btrfs-tools/btrfs-tools_6.7.1.bb`，SRCREV `60abf7a90776c2405f616182ef6129474bbcb109`）。
   与 Debian 侧 `tools/make-flash-image.sh:113` 的 `mkfs.btrfs -f -L system --rootdir "$R" --shrink "$IMG"` **本质是同一条路**（`--rootdir` + `--shrink`），1.7 唯一额外参数是 `-n 4096`（nodesize 4K）和缺省 `-L`。
2. **1.7 同样有 30% 的 `--rootdir` chunk 开销，根本没有规避**：1.7 当前构建的 `rootfs` 目录 `du -sb` = 14,092,399,825 B（13.12 GiB），`du -sk` = 14,107,676 KiB（≈13.45 GiB）；mkfs 日志给出 **Data single 18.66 GiB（2388 个 8 MiB data chunk × 8 MiB = 18.66 GiB）**、Metadata DUP 512 MiB、System DUP 8 MiB，**Filesystem size 19.68 GiB（21,127,757,824 B）**。数据 chunk/文件数据 ≈ 1.42x，和 Debian 侧 5.16.2 的 1.43x 一致（Debian 12 GiB 镜像中 1103 个 8 MiB data chunk = 8.62 GiB 对 6.085 GiB 数据）。
3. **1.7 镜像并不"小"**：`system.img`（= deploy 的 `.btrfs`）**19.68 GiB**，比 `ROOTFS_SIZE=17010688 KiB`（16.22 GiB，`run.do_image_btrfs:154`）还大——`mkfs.btrfs` 6.7.1 先按 `btrfs_mkfs_size_dir()` 估算（`mkfs/main.c` ~1590-1625：文件小于估算则放大，`zero_output_file()` 仅写首 1 MiB + 末 1 字节后稀疏扩展），最后 `--shrink` 只 `ftruncate` 到最后一个 device extent 末尾（`mkfs/rootdir.c:959-1010`，`get_device_extent_end` + `ftruncate(device->fd, new_size)`），**不会回收已分配的 chunk**。部署目录的镜像为稀疏文件（size 21,127,757,824，blocks 28,617,552×512 ≈ 14.65 GB 实际占用）。
4. **1.7 能"装得下且自动扩展"靠的不是镜像小，而是分区/镜像尺寸策略 + 启动时扩文件系统**：
   - **分区**：`partition_emmc.xml:86` / `partition_ufs.xml:18` 里 `system` 声明 `size_in_kb="10485760"`（10 GiB），但文件头 `GROW_LAST_PARTITION_TO_FILL_DISK=true`（emmc `:7`、ufs `:9`），且 `system` 是 LUN0 最后一个真实分区；ptool 生成的 `rawprogram0.xml` 中 `system` 为 `start_sector="138758" size_in_KB="0" ... num_partition_sectors="0"`，`gpt_main0.bin` 中 system 分区条目 last LBA 初始为 138757（0 sectors）；`patch0.xml` 在烧录时用 `NUM_DISK_SECTORS-6` 改写 GPT 里最后一个分区（system）的 last LBA 与 GPT 头，使 **system 分区占满整块 UFS 剩余空间**（patch0.xml:6-9：`"Update last partition 3 'system' with actual size in Primary Header."`）。
   - **镜像**：`system.img` **不做任何 padding**，就是 `mkfs.btrfs --shrink` 后的 19.68 GiB 文件（deploy 中为稀疏文件）；`rawprogram0.xml` 的 `size_in_KB="0"/num_partition_sectors="0"` 让 QDL 只按文件内容写，不要求镜像等于分区大小。
   - **首启/每次启动扩文件系统**：镜像内**已启用**的 `pi-cleanup.service`（WantedBy=multi-user.target）执行 `/usr/sbin/pi-cleanup.sh`，脚本第 134 行无条件 `btrfs filesystem resize max /`；另 `quectel-ota.service` 调的 `ota_run`（无参数 → `main()`）第一步也是 `btrfs filesystem resize max /`（`ota_run.sh:807`），但该服务带 `ConditionPathExists=/var/persist/fct_done_flag`（`quectel-ota.service:5`）。**没有 growpart、不改 GPT/分区表**；扩的是 btrfs 文件系统到已有（占满磁盘的）system 分区。
   - 1.7 镜像里存在 `systemd-growfs-root.service` 单元文件（systemd 257.13 自带），但 `/etc/fstab` 是 `# UNCONFIGURED FSTAB FOR BASE SYSTEM`（无 `x-systemd.growfs`），也无 wants 链接，**未启用**。
5. **1.7 没有 `qcom-resize-partitions`**：`quecpi-image.bb:66` 与 `qcom-multimedia-image.bbappend:36` 都 `IMAGE_INSTALL:remove = "qcom-resize-partitions"`；其源码 `layers/meta-qcom-hwe/recipes-core/resize-partitions/files/resize-partition.service.in:47` 是 `e2fsck -n ... ; if $? >1 then mkfs.ext4; fi; resize2fs ...` 的 **ext4 专用** unit（对 `system`/`persist`），对 btrfs 不仅无效还危险，所以被移除；构建产物 systemd 目录里也确认没有 `resize-partition*.service`。
6. **Debian 侧 12 GiB 方案与 1.7 的差异**：Debian 当前 `SYSTEM_GIB=12`，`rawprogram0.xml` 的 system 为 `size_in_KB="12582912.0" num_partition_sectors="3145728"`（12 GiB 固定写入量），`make-flash-image.sh:111-122` 在 `--rootdir --shrink` 成功后 `truncate -s 12G` **补零到整 12 GiB**；板上实际 system 分区实测约 114 G（`02-debian-sdk-boot-rootfs.md:110` 引用 `log/2026-12-30-camx-v4l2-in-driver/verify-evidence.txt:91`），首启由 `quectel-pi-h1-grow-rootfs.service`（`ConditionPathExists=!/var/lib/.rootfs-grown` + 标记文件，脚本分 ext4/btrfs 分支）执行 `btrfs filesystem resize max /`。12 GiB 能放下 9.64 GiB 最小 btrfs 镜像（08 实测 12 GiB 镜像 12,884,901,888 B，`btrfs check --readonly` 通过，fs total_bytes 10,348,396,544），**不依赖 1.7 的技巧即可工作**。
7. **可借鉴到 Debian 的点（不改 GPT 前提下）**：
   - `mkfs.btrfs` 加 `-n 4096`（1.7 实测 nodesize=4096；Debian 当前默认 16384）可省少量 metadata（仅属小幅优化，**需实测**是否影响镜像最小尺寸；不解决 30% data chunk 开销）。
   - **可选取消 12 GiB 补零/写整 12 GiB**：1.7 证明上游做法是镜像只到 `--shrink` 结果、`rawprogram0.xml` system 用 `size_in_KB="0"/num_partition_sectors="0"`（QDL 按文件大小写），首启 resize 把 fs 扩到分区。但 Debian 当前 `rawprogram0.xml` 写死 12 GiB 是 08 有意改的（与 image 尺寸检查 / qdl 参数一致），**改动 qdl rawprogram 字段属需上板实测项**，不建议在未验证前改。
   - 首启 grow 服务 Debian 已有（`quectel-pi-h1-grow-rootfs.service` + `btrfs filesystem resize max /`），与 1.7 的 `pi-cleanup.sh` 每次启动都 resize 相比，Debian 的 `.rootfs-grown` 一次性标记更干净；**建议保留**。若担心 btrfs 在线扩容失败，可只加 `btrfs filesystem resize max /` 幂等重试（不推荐引入 1.7 那种每次 boot 无条件写）。
   - 不需要 btrfs quota/balance、不需要 subvolume 删除（当前 Debian 无子卷；若后续上 OTA 子卷另议，见 `01/03` 报告）、不需要 `x-systemd.growfs`（Debian 服务已覆盖；如想改用 systemd 原生路径，需在 fstab 根项加 `x-systemd.growfs`，但 systemd-fstab-generator 会生成 `systemd-growfs-root.service`，这是替代方案而非必需）。
   - 不推测"1.7 有某种省空间黑科技"：实测数据（见 §5 对比表）表明两边的 `--rootdir` 开销比例相同，差异只在**分区尺寸策略**（1.7 分区占满整个 UFS 且镜像不补零）与**启动扩 fs 的触发方式**。

---

## 2. 证据采集范围与限制

已读取（只读）：

| 路径 | 用途 |
|---|---|
| `layers/poky/meta/classes-recipe/image_types.bbclass` | `IMAGE_CMD:btrfs`、`EXTRA_IMAGECMD:btrfs` |
| `layers/poky/meta/classes-recipe/image.bbclass:544-600` | `get_rootfs_size` / `ROOTFS_SIZE` |
| `layers/poky/meta/conf/bitbake.conf:492-497,858-860` | `IMAGE_OVERHEAD_FACTOR` / `IMAGE_ROOTFS_SIZE` / `IMAGE_ROOTFS_EXTRA_SPACE` |
| `layers/poky/meta/lib/oe/utils.py:490-515` | `directory_size()` |
| `layers/meta-qcom-hwe/conf/machine/include/qcom-base.inc` | `IMAGE_FSTYPES="btrfs"`、`IMAGE_ROOTFS_ALIGNMENT=4096`、UKI/EFI 配置 |
| `layers/meta-qcom-distro/recipes-products/images/quecpi-image.bb` | `IMAGE_OVERHEAD_FACTOR=1.2`、`IMAGE_INSTALL`（btrfs-tools、quectel-ota、quec-ufs-size）、`remove qcom-resize-partitions`、rootfs overlay |
| `layers/meta-quectel/recipes-products/images/qcom-multimedia-image.bbappend` | 同上 |
| `layers/meta-qcom-distro/classes/image-qcom-deploy.bbclass:31` | `SYSTEMIMAGE_TYPE="btrfs"` |
| `layers/poky/meta/recipes-devtools/btrfs-tools/btrfs-tools_6.7.1.bb` | native/构建期 btrfs-progs 6.7.1 版本与 SRCREV |
| 1.7 构建产物 `build-qcom-wayland/tmp-glibc/deploy/images/qcm6490-idp/quecpi-image-qcm6490-idp.rootfs-20261231005930.btrfs` | 实际镜像与 superblock/chunk |
| `build-qcom-wayland/tmp-glibc/work/qcm6490_idp-qcom-linux/quecpi-image/1.0/temp/log.do_image_btrfs`、`run.do_image_btrfs:154-161` | 实际 `ROOTFS_SIZE` 与 mkfs 命令/输出 |
| `.../quecpi-image/1.0/rootfs`（构建出的 rootfs 树） | `du`、`/etc/fstab`、systemd unit/软链、btrfs 二进制与 dpkg status |
| `prebuild/debian-gnome-rootfs/` | 预置 Debian rootfs、dpkg status（btrfs-progs 6.14-1、systemd 257.13） |
| `quectel_build/packaged_file/partition/partition_emmc.xml`、`partition_ufs.xml` | 分区定义、`GROW_LAST_PARTITION_TO_FILL_DISK=true` |
| `build-qcom-wayland/tmp-glibc/deploy/images/qcm6490-idp/{rawprogram0.xml,patch0.xml,gpt_main0.bin}` | 分区 grow 到磁盘的补丁与 GPT 解析 |
| `layers/meta-qcom-hwe/recipes-core/resize-partitions/*`、`.../recipes-devtools/partition-utils/*`、`.../recipes-firmware/firmware/firmware-qcom-partconf_1.0.bb` | resize 服务源码、ptool 生成流程、partconf |
| `layers/meta-quectel/recipes-quectel/quectel-ota/*`（`ota`、`ota_run.sh`、`quectel-ota.service`、bbappend） | 挂载与 `btrfs filesystem resize max /` |
| `layers/meta-quectel/recipes-quectel/atcid/files/atci/scripts/pi-cleanup.sh` / `pi-cleanup.service` / `atci.bb` | 启动脚本里的 btrfs resize |
| `layers/meta-quectel/recipes-quectel/ufs-driver/*` | `quec-ufs-size`（仅 /proc 读 `/sys/block/sda/size`，不做扩容） |
| 1.7 构建 `tmp-glibc/deploy/images/qcm6490-idp/quecpi-image/`、`quectel_build/QSM565DWFPARL1A01_BP01.001_Linux6.6.38_V01/` | 打包产物 system.img 19.68 GiB、efi.bin 512 MiB、rawprogram0.xml |
| `downloads/git2/git.kernel.org.pub.scm.linux.kernel.git.kdave.btrfs-progs.git`（git 对象库） | 6.7.1 SRCREV `60abf7a` 的 `mkfs/main.c`、`mkfs/rootdir.c` 源码 |
| Debian 侧 `tools/make-flash-image.sh`、`boards/quectel-pi-h1/board.env`、`boards/quectel-pi-h1/flash/rawprogram0.xml`、`boards/quectel-pi-h1/rootfs/...`、`/tmp/fixfs2-btrfs/flash/system-small.img` | 12 GiB 方案对照实测 |

**未取证 / 未确认**：
- 未上板，未验证 1.7 镜像实际启动后 `df -h /` 的容量（只能从代码推断 `pi-cleanup.sh` 会扩到分区大小）。
- 未构建 1.7、未修改 1.7 树；读取的部署镜像是树内 `2026-12-31 09:33` 的现存构建结果（`QUECTEL_OS_DIM = "DEBIAN"`，见 `build-qcom-wayland/conf/local.conf` 末尾）。
- 1.7 的 UFS 实际总容量/最终 system 分区大小：树内 `patch0.xml` 用 `NUM_DISK_SECTORS-6` 动态计算；具体板卡容量未在此树中给出（**未确认**）。
- 1.7 的 `quectel_build/alpha` 打包脚本与 deploy 目录之间的复制脚本未定位（`grep system.img quectel_build/*.sh quectel_build/compile/*.sh` 无命中；打包目录中的 system.img 与 deploy 的 `.btrfs` 大小同为 21,127,757,824 B，`file` 输出一致，视为同一镜像拷贝）。

---

## 3. 架构图（文本）

```
1.7 Yocto 镜像生成（IMAGE_FSTYPES="btrfs", IMAGE_OVERHEAD_FACTOR=1.2, ALIGNMENT=4096）
────────────────────────────────────────────────────────────────────────────
rootfs 树（work/.../quecpi-image/1.0/rootfs，du -sb 13.12 GiB）
   │  get_rootfs_size(): size_kb = directory_size(rootfs)/1024
   │  base = max(size_kb*1.2, 65536) + 0 ；按 4096 KiB 对齐
   │  实测 ROOTFS_SIZE = 17,010,688 KiB (16.22 GiB)（run.do_image_btrfs:154）
   ▼
IMAGE_CMD:btrfs (image_types.bbclass:104-111)
   1) dd if=/dev/zero of=system.btrfs seek=17010688 count=0 bs=1024
        → 稀疏文件，表观 16.22 GiB
   2) mkfs.btrfs -n 4096 --shrink -r <rootfs> system.btrfs      [btrfs-progs 6.7.1 native]
        - btrfs_mkfs_size_dir() 估算所需大小；文件更小则放大（main.c ~1590-1625）
        - 填充 rootdir：1 MiB extent，8 MiB data chunk 分配（--rootdir 固有 ~1.42x 开销）
        - --shrink: ftruncate 到最后一个 device extent 末尾（不回收空 chunk）
        - 输出：Filesystem size 19.68 GiB
                Data single 18.66 GiB (2388×8 MiB), Metadata DUP 512 MiB, System DUP 8 MiB
   3) 无 padding；deploy 镜像表观 21,127,757,824 B，稀疏（实际块 ~14.65 GB）
        → 拷贝为 quectel_build/.../system.img（19.68 GiB）
   ▼
分区表（vendor 分区包 + ptool）
   partition_emmc/ufs.xml:
     efi     524288 KiB (512 MiB) @ sector 6        （FAT32，efi.bin）
     persist 30720 KiB (30 MiB)   @ sector 131078   （ext4，空/持久）
     system  size_in_kb=10485760（10 GiB 占位）但 GROW_LAST_PARTITION_TO_FILL_DISK=true
   ptool → gpt_main0.bin:  efi[6..131077] persist[131078..138757] system[138758..138757=0扇区]
            rawprogram0.xml: system size_in_KB="0" num_partition_sectors="0" filename="system.img"
   patch0.xml（烧录时 qdl 应用）:
     将 system 的 last LBA 改为 NUM_DISK_SECTORS-6  →  system 分区 = 整盘剩余空间
     （“Update last partition 3 'system' with actual size in Primary Header.”）
   ▼
板上启动（UFS: /dev/sda1=efi, /dev/sda2=persist, /dev/sda3=system，脚本硬编码 /dev/sda3 等）
   UEFI → UKI(/efi/EFI/Linux/linux-qcm6490-idp.efi) → 内核 cmdline
     root=/dev/disk/by-partlabel/system rw rootwait console=ttyMSM0,115200n8 ...
   initramfs-framework:
     /init ROOTFS_DIR="/rootfs"（init:71）
       ├─ 90-rootfs: mount $bootparam_root(/dev/disk/by-partlabel/system) /rootfs
       ├─ 92-ota  : mount -t btrfs -o subvolid=5 /dev/sda3 /mnt/top_root
       │             读 top-level /opt/current_vol → 选 @V1/@backup（A/B 计数见 01 报告）
       │             mount -t btrfs -o subvol=$SUBVOL /dev/sda3 /mnt/def_root
       │             ROOTFS_DIR=/mnt/def_root
       └─ 99-finish: switch_root $ROOTFS_DIR /sbin/init
   rootfs:
     /etc/fstab  = "# UNCONFIGURED FSTAB FOR BASE SYSTEM"（无根条目、无 x-systemd.growfs）
     内核 CONFIG_BTRFS_FS=y（内建，initramfs 无 btrfs.ko；仅 64-btrfs.rules）
     运行期 btrfs 工具：Debian prebuild 的 btrfs-progs 6.14-1（/usr/bin/btrfs, /usr/sbin/mkfs.btrfs）
        （Yocto btrfs-tools 6.7.1 也在 IMAGE_INSTALL，但被 prebuild rsync 覆盖/补齐）
     ▼ systemd
       pi-cleanup.service (enabled, multi-user.target.wants)
         ExecStart=/usr/sbin/pi-cleanup.sh
         第134行: btrfs filesystem resize max /     ← 每次启动都会执行（扩 fs 到分区大小）
       quectel-ota.service (enabled, ConditionPathExists=/var/persist/fct_done_flag)
         ExecStart=/usr/sbin/ota_run (无参 → main)
         ota_run.sh:807: btrfs filesystem resize max /   ← 条件执行
       systemd-growfs-root.service：存在但未被启用（无 fstab x-systemd.growfs / 无 wants）
       qcom-resize-partitions：映象构建时 remove，未安装（而且其服务仅 ext4）
```

对比 Debian 侧（当前 12 GiB 方案）：

```
Debian SDK 当前流程（tools/make-flash-image.sh）
rootfs.tar (6.3 GiB on disk; 文件字节 6.5 GB / 6.085 GiB)
   │ fakeroot 解包 → 写 /etc/fstab 根项: /dev/disk/by-partlabel/system / btrfs rw,noatime 0 0
   │ truncate -s 12G system-small.img
   ▼ mkfs.btrfs -f -L system --rootdir rootfs --shrink system-small.img   [host btrfs-progs 5.16.2]
        → 最小 10,348,396,544 B (9.64 GiB)：Data 1103×8 MiB=8.62 GiB, Metadata 2×256 MiB DUP, System 8 MiB DUP, nodesize 16384
        → 检查 <=10,348,396,544? 否则 12 GiB(12,884,901,888)
        → truncate -s 12G 补零到整 12 GiB（镜像不稀疏：blocks 13,441,912×512 ≈ 12.1 GB? [stat 见 §5]）
   │ blkid TYPE=btrfs LABEL=system；btrfs check --readonly 通过
   ▼
rawprogram0.xml: efi 512 MiB @ sector 6 ; system @ sector 138758, size_in_KB=12582912.0, num_partition_sectors=3145728 (12 GiB)
（不烧 GPT/patch0.xml 为 no-op；板上 vendor GPT 的 system 分区实测 ~114 G）
   ▼ 板上首启
quectel-pi-h1-grow-rootfs.service (WantedBy=multi-user.target, ConditionPathExists=!/var/lib/.rootfs-grown)
   ExecStart=-/usr/sbin/quectel-pi-h1-grow-rootfs
   ExecStartPost=/usr/bin/touch /var/lib/.rootfs-grown
   脚本: btrfs) exec btrfs filesystem resize max / ; ext4) resize2fs /dev/disk/by-partlabel/system
   → fs 从 9.64 GiB 扩到分区大小（实测可达 ~114 G）
```

---

## 4. 六问逐条回答

### Q1. 1.7 的 btrfs 根文件系统镜像如何生成（哪个 plugin/脚本/bbclass、mkfs.btrfs 参数、是否 `--rootdir`/loop mount/子卷、生成文件多大）

- **生成路径**：`layers/meta-qcom-hwe/conf/machine/include/qcom-base.inc:77` `IMAGE_FSTYPES = "btrfs"`；OE 标准 `image_types.bbclass` 的 `IMAGE_CMD:btrfs`（`:104-111`）：
  ```
  MIN_BTRFS_SIZE ?= "16384"
  IMAGE_CMD:btrfs () {
      size=${ROOTFS_SIZE}
      if [ ${size} -lt ${MIN_BTRFS_SIZE} ] ; then size=${MIN_BTRFS_SIZE}; ... fi
      dd if=/dev/zero of=${IMGDEPLOYDIR}/${IMAGE_NAME}.btrfs seek=${size} count=0 bs=1024
      mkfs.btrfs ${EXTRA_IMAGECMD} -r ${IMAGE_ROOTFS} ${IMGDEPLOYDIR}/${IMAGE_NAME}.btrfs
  }
  ```
  `EXTRA_IMAGECMD:btrfs ?= "-n 4096 --shrink"`（同文件 `:277`）。没有自定义 wic 插件、没有 loop mount、没有子卷创建；**`--rootdir` 直接填充**。
- 实际执行日志（现存 12-31 构建）：`build-qcom-wayland/tmp-glibc/work/qcm6490_idp-qcom-linux/quecpi-image/1.0/temp/run.do_image_btrfs:153-160`：
  ```
  do_image_btrfs() {
      size=17010688
      ...
      dd if=/dev/zero of=.../quecpi-image-qcm6490-idp.rootfs-20261231005930.btrfs seek=${size} count=0 bs=1024
      mkfs.btrfs -n 4096 --shrink -r .../quecpi-image/1.0/rootfs .../quecpi-image-qcm6490-idp.rootfs-20261231005930.btrfs
  ```
  日志 `log.do_image_btrfs:13-44` 输出：
  ```
  btrfs-progs v6.7.1
  Rootdir from: .../quecpi-image/1.0/rootfs
    Shrink: yes
  Filesystem size: 19.68GiB
  Block group profiles:
    Data: single 18.66GiB
    Metadata: DUP 512.00MiB
    System: DUP 8.00MiB
  ```
- **btrfs-progs 版本**：构建期用 poky `layers/poky/meta/recipes-devtools/btrfs-tools/btrfs-tools_6.7.1.bb:18-21`（`SRCREV = "60abf7a90776c2405f616182ef6129474bbcb109"`，git 树内 `downloads/git2/git.kernel.org...btrfs-progs.git` 存在该 commit），由 `image_types.bbclass:290` `do_image_btrfs[depends] += "btrfs-tools-native:do_populate_sysroot"` 拉起。
- **产物尺寸**：
  - 表观尺寸 `21,127,757,824 B`（19.68 GiB），`stat` blocks=`28,617,552`（512B 块 ≈ 14.65 GB，**部署文件是稀疏的**，因为 `mkfs/rootdir.c` 的 `ftruncate` + `zero_output_file` 只写首 1 MiB 和末字节，见 `mkfs/main.c:457-478`、`mkfs/rootdir.c:998-1008`）。
  - `quectel_build/QSM565DWFPARL1A01_BP01.001_Linux6.6.38_V01/system.img` 同为 21,127,757,824 B（`file`：BTRFS sectorsize 4096, nodesize 4096, bytes used 14,335,217,664）。
- **`--shrink` 在 6.7.1 到底是什么**：`mkfs/rootdir.c` 的 `btrfs_mkfs_shrink_fs()`（`:959-1010`）取 `get_device_extent_end()`（最后一个 device extent 末尾）作为 `new_size`，`set_device_size()` 更新 super/dev item，然后 `ftruncate(device->fd, new_size)`。它**不删除已经分配的空 chunk**，与 Debian 报告 07 对 5.16.2 的结论一致。
- **生成前的尺寸计算**：
  - `image.bbclass:544-600 get_rootfs_size()`：`base = max(size_kb * IMAGE_OVERHEAD_FACTOR, IMAGE_ROOTFS_SIZE) + IMAGE_ROOTFS_EXTRA_SPACE`，再按 `IMAGE_ROOTFS_ALIGNMENT` 对齐；`quecpi-image.bb:22` 设 `IMAGE_OVERHEAD_FACTOR = "1.2"`，`qcom-base.inc:78` 设 `IMAGE_ROOTFS_ALIGNMENT = "4096"`，`bitbake.conf:860` 默认 `IMAGE_ROOTFS_SIZE ??= "65536"`，`:497` `IMAGE_ROOTFS_EXTRA_SPACE ?= "0"`。`oe.utils.directory_size()`（`utils.py:490-515`）把每个文件按 4096 字节向上取整统计。实测 `ROOTFS_SIZE=17010688 KiB`（16.22 GiB）。
  - `mkfs.btrfs --rootdir` 6.7.1 内部（`mkfs/main.c` ~1590-1625）：先 `block_count = 文件大小`，再 `source_dir_size = btrfs_mkfs_size_dir(...)`，若文件较小且是普通文件则 `block_count = source_dir_size`，然后 `zero_output_file(fd, block_count)`（稀疏扩展）。`btrfs_mkfs_size_dir()`（`rootdir.c:763-835`）以 `meta_size = inode数*(3*PATH_MAX+sectorsize) + data_size/8` 估算；填充时每个数据 extent 最大 1 MiB（`rootdir.c:362-391`）。
  - 实测最终 19.68 GiB > 初始 16.22 GiB 说明 mkfs 确实把文件放大到了估算尺寸以上，再被 `--shrink` 截到实际最后一个 extent 末尾。

### Q2. 分区布局：system/rootfs 分区大小怎么定；初始镜像是否远小于分区/稀疏；是否有 padding/余量；efi 分区

- **分区定义**：`quectel_build/packaged_file/partition/partition_emmc.xml` 与 `partition_ufs.xml`（设备树里同一份拷进 deploy 的 `partition_emmc/partition_ufs`）：
  - 文件头 `GROW_LAST_PARTITION_TO_FILL_DISK=true`（emmc:7，ufs:9）。
  - `efi`：`size_in_kb="524288"`（512 MiB），GUID `C12A7328-F81F-11D2-BA4B-00A0C93EC93B`（emmc:23，ufs:16）。
  - `persist`：`size_in_kb="30720"`（30 MiB）（emmc:85，ufs:17）。
  - `system`：`partition_emmc.xml:86`、`partition_ufs.xml:18` 写 `size_in_kb="10485760"`（10 GiB），**但**它是 LUN0 最后一个真实分区，实际尺寸由 ptool + patch 决定（见下）。`last_parti` 为 0。
- **ptool 生成结果**（deploy 目录，2026-12-31 构建）：
  - `build-qcom-wayland/tmp-glibc/deploy/images/qcm6490-idp/rawprogram0.xml:5-7`：
    ```
    <program ... size_in_KB="524288.0" ... num_partition_sectors="131072" ... label="efi"/>
    <program start_sector="131078" size_in_KB="30720.0" ... num_partition_sectors="7680" ... label="persist"/>
    <program start_sector="138758" size_in_KB="0" ... num_partition_sectors="0" ... filename="system.img" label="system"/>
    ```
  - `gpt_main0.bin`（按 4096 字节扇区解析）：
    ```
    entries lba=2 nparts=32
    0 efi     first 6      last 131077   sectors 131072  KiB 524288
    1 persist first 131078 last 138757   sectors 7680    KiB 30720
    2 system  first 138758 last 138757   sectors 0       KiB 0
    ```
    （即生成时 system 尚未定长，0 sectors）
  - `patch0.xml:6-9`（qdl 烧录时应用）：`value="NUM_DISK_SECTORS-6."`，`what="Update last partition 3 'system' with actual size in Primary Header."`，同时同步 GPT header 的 `LastUseableLBA`/备份 GPT 位置（同文件 `:10-31`）。所以**烧录到设备后 system 分区 = 该 UFS LUN0 从 sector 138758 到磁盘末尾**。
  - 生成逻辑来源：`layers/meta-qcom-hwe/recipes-devtools/partition-utils/qcom-gen-partition-bins_1.0.bb:16-29`（`ptool.py -x partition.xml`），分区定义来自 `.../recipes-firmware/firmware/firmware-qcom-partconf_1.0.bb` + `qcom-ptool-native`。
- **初始镜像 vs 分区**：mirror 只有 19.68 GiB（deploy 稀疏），分区是整盘剩余（大小 ≥ 镜像；具体容量取决于板卡 UFS，未确认）。**没有 padding/余量**：脚本不 `truncate` 到分区大小，`rawprogram0.xml` system 的 `size_in_KB=0`/`num_partition_sectors=0`。镜像内的 19.68 GiB 里文件系统 `total_bytes` 就是 21,127,757,824 B，`bytes_used` 14,335,217,664 B，`dev_item.bytes_used` 21,122,514,944 B（几乎全被 chunk 分配覆盖，说明 --shrink 后仍有未用 chunk 空间）。
- **efi 分区**：512 MiB，`efi.bin` 是 `esp-qcom-image` 生成的 vfat 镜像（`image-qcom-deploy.bbclass:77-80` 复制），偏移 sector 6；`rawprogram0.xml` `size_in_KB=524288.0`。不写 GPT。

### Q3. "自动扩展文件系统/分区"到底谁在做；执行时机与命令；分区与文件系统关系；扩的是什么；有无 grow-flag；与 OTA 子卷切换如何配合

**是"扩文件系统"，不是"扩分区"**；分区在烧录时由 GPT patch 一次性做成"占满磁盘"。

1. **分区"扩展"发生在烧录时（不是运行时）**：`patch0.xml` 把 system 分区 last LBA 改成 `NUM_DISK_SECTORS-6`；运行时没有任何 `growpart`/`parted`/`sfdisk` 调用。全树检索 `growpart` 只出现在 poky e2fs 测试等无关文件；本层没有 growpart 包。
2. **文件系统扩展发生在启动后（systemd multi-user.target）**：
   - **主路径（每次启动都执行）**：`layers/meta-quectel/recipes-quectel/atcid/atci.bb:34,41,52` 安装并启用 `pi-cleanup.service`（构建产物 `rootfs/etc/systemd/system/multi-user.target.wants/pi-cleanup.service` 存在），其 `pi-cleanup.service:8 ExecStart=/usr/sbin/pi-cleanup.sh`，`pi-cleanup.sh:134` 顶层语句：
     ```
     btrfs filesystem resize max /
     ```
     位于脚本函数定义之后、无任何条件判断（前面只有 `[ -d /var ] || exit 0`，以及 fct flag 处理，不阻断 resize）。同脚本还 `mount /dev/sda1 /efi`、`mount /dev/sda2 /var/persist`（硬件路径硬编码）。
   - **OTA 路径（条件）**：`quectel-ota.service:5 ConditionPathExists=/var/persist/fct_done_flag`，`:9 ExecStart=/usr/sbin/ota_run` → `ota_run.sh` 无参数进入 `main()`（`ota_run.sh: `main 函数`，:807`）：
     ```
     main() {
         btrfs filesystem resize max /  
         cur=$(current_subvol)
         ...
     ```
     即工厂完成（fct_done_flag 存在）后每次开机也会再 resize 一次（幂等，但每次挂载写）。
   - **未启用**：镜像里有 `systemd-growfs-root.service`（systemd 257.13 自带，`/usr/lib/systemd/system/systemd-growfs-root.service`），但 `/etc/fstab` 只有注释、无 `x-systemd.growfs`，也没有 `systemd-growfs-root.service` 的 wants 链接；`prebuild/debian-gnome-rootfs/usr/lib/systemd/system-generators/` 里没有 `systemd-growfs` generator（只有 cryptsetup/fstab/gpt-auto 等）。
   - **已移除**：`qcom-resize-partitions`（`qcom-minimal-image.bb:21` 曾引用）在 `quecpi-image.bb:66`、`qcom-multimedia-image.bbappend:36` 被 `IMAGE_INSTALL:remove`；其源 `layers/meta-qcom-hwe/recipes-core/resize-partitions/files/resize-partition.service.in:47` 是 `e2fsck -n <part>; if $? -gt 1; then mkfs.ext4 <part>; fi; resize2fs <part>`，仅供 ext4 且由 `qcom-resize-partitions.bb:19-23` 链接到 `local-fs-pre.target.wants/resize-partition@system.service` 和 `@persist.service`。构建产物 systemd 目录确认无 `resize-partition*`。
3. **扩的是什么**：`btrfs filesystem resize max /` 把 btrfs 文件系统的 `total_bytes` 从镜像里的 19.68 GiB 扩大到 `/dev/sda3`（=system 分区）的实际大小。它**不修改分区表/GPT**，也不改 `rawprogram0.xml`。
4. **grow-flag 标记**：1.7 **没有**一次性标记文件；`pi-cleanup.sh` 每次启动都执行 resize（幂等但每次写）；`ota_run main` 同样无标记。对比 Debian 用 `/var/lib/.rootfs-grown`（`quectel-pi-h1-grow-rootfs.service:4` `ConditionPathExists=!/var/lib/.rootfs-grown` + `:9 ExecStartPost=/usr/bin/touch /var/lib/.rootfs-grown`）。
5. **与 OTA 子卷切换的配合**：
   - 挂载在 initramfs 阶段（`layers/meta-quectel/recipes-quectel/quectel-ota/files/ota`，装到 `/init.d/92-ota` 见 `initramfs-framework_1.0.bbappend:12`）：先 `mount -t btrfs -o subvolid=5 /dev/sda3 /mnt/top_root`（:36），读 top-level `opt/current_vol`（:45-55，预置 `@V1`）选子卷，再 `mount -t btrfs -o subvol=$SUBVOL /dev/sda3 /mnt/def_root`（:132），`ROOTFS_DIR=/mnt/def_root`（:141）；`@backup`/`restore_flag`/`boot_attempts` 逻辑见 01 报告，本文不展开。
   - `btrfs filesystem resize max /` 发生在 **userspace**（`ota_run` 在 `main()` 里先于 `current_subvol`/`check_subvol`），与选卷无关；由于 btrfs 子卷共享同一 filesystem 的空闲空间，扩 `total_bytes` 后所有子卷（`@system`/`@V1`/`@backup`）都可用新增空间；1.7 未设置 btrfs quota/qgroup（全层 grep `btrfs.*quota|balance|compress=` 无命中）。快照/子卷本身在 `ota_run init` 时创建（01 报告 §3、§5），与扩容互不依赖。
   - 注意 1.7 的 `92-ota` 硬编码 `/dev/sda3`，`pi-cleanup.sh` 硬编码 `/dev/sda1`/`/dev/sda2`；Debian 侧用 `by-partlabel`，不能照抄设备名。

### Q4. 镜像里 fstab 根项、挂载选项、initramfs 里 btrfs 模块、btrfs-progs 包位置

- **fstab**：构建出的 rootfs `.../quecpi-image/1.0/rootfs/etc/fstab` 只有一行
  `# UNCONFIGURED FSTAB FOR BASE SYSTEM`（与 `prebuild/debian-gnome-rootfs/etc/fstab` 相同）。**没有根 `/` 条目**，因此也没有 `x-systemd.growfs`、`compress`、`noatime`、`space_cache`、`subvol=` 等挂载选项在 fstab 里。
- **根挂载来源**：
  - UKI cmdline：`quectel_build/do_image_package.sh:11` `DEFAULT_CMDLINE="root=/dev/disk/by-partlabel/system rw rootwait console=ttyMSM0,115200n8 earlycon qcom_geni_serial.con_enabled=1 kernel.sched_pelt_multiplier=4 mem_sleep_default=s2idle"`；现存 `deploy/images/qcm6490-idp/quecpi-image/efi.bin` 内可搜到 `root=/dev/disk/by-partlabel/system`（`grep -aob` 偏移 1067521）。
  - initramfs `/init:71` `ROOTFS_DIR="/rootfs"`；`init.d/90-rootfs` 在内核 cmdline 有 `root=` 时执行 `mount $flags $bootparam_root $ROOTFS_DIR`（无 `-o` 选项 → 默认 btrfs 默认子卷 top-level，`rw,relatime`）。
  - 随后 `init.d/92-ota` 重新选择子卷并 `mount -t btrfs -o subvol=$SUBVOL /dev/sda3 /mnt/def_root`（`files/ota:132`），设置 `ROOTFS_DIR=/mnt/def_root`；`init.d/99-finish` `exec switch_root $ROOTFS_DIR /sbin/init`。
  - **实际进程看到的根挂载选项**：`-t btrfs -o subvol=<@V1/@system/@backup>`，未传 `compress=*`、`noatime`、`discard`、`space_cache`；内核默认 `rw,relatime`；mkfs 6.7.1 默认特性含 `free-space-tree`（`log.do_image_btrfs:39` `Features: extref, skinny-metadata, no-holes, free-space-tree`），因此内核默认启用 `space_cache=v2`（**推断**，未上板 `mount | grep ' / '` 实测）。
- **initramfs 的 btrfs 模块/文件**：
  - 内核配置：`build-qcom-wayland/tmp-glibc/work-shared/qcm6490-idp/kernel-build-artifacts/.config:7725` `CONFIG_BTRFS_FS=y`（内建，非模块），所以 initramfs 不需要 `btrfs.ko`。
  - 现存 initramfs 包 `deploy/images/qcm6490-idp/initramfs-qcom-image-qcm6490-idp-20261231005930.cpio.gz` 内容（`cpio -t`）包含 `init.d/92-ota`、`init.d/90-rootfs`、`init.d/95-copy-modules`、`init.d/99-finish`、`usr/lib/udev/rules.d/64-btrfs.rules`；不含 `btrfs.ko` 或 `/usr/bin/btrfs`。`initramfs-rootfs-image.bbappend`（quectel-ota）只加 `initramfs-module-ota`，`initramfs-framework_1.0.bbappend:12` 把 `files/ota` 装成 `/init.d/92-ota`。
- **btrfs-progs 位置**：
  - 构建期（宿主机 native）：`layers/poky/meta/recipes-devtools/btrfs-tools/btrfs-tools_6.7.1.bb`（`SRCREV 60abf7a...`）→ `btrfs-tools-native`，`image_types.bbclass:290` 的 `do_image_btrfs` 依赖它；`mkfs.btrfs` 由它提供。
  - 目标 rootfs 安装声明：`quecpi-image.bb:42` 和 `qcom-multimedia-image.bbappend:28` 的 `IMAGE_INSTALL` 含 `btrfs-tools`（Yocto 6.7.1）。
  - 最终运行期实际二进制：`prebuild/debian-gnome-rootfs` 的 Debian `btrfs-progs` **6.14-1**（`prebuild/debian-gnome-rootfs/var/lib/dpkg/status:781-789`），文件 `/usr/bin/btrfs`、`/usr/sbin/mkfs.btrfs`；构建出的 rootfs 里 `/usr/bin/btrfs` 与 prebuild 的 md5 相同（`ee5f5899ee535951f5e3006fd12a4090`），且构建 rootfs 的 dpkg status 同样记录 `btrfs-progs`。即：**build 期 mkfs 用 6.7.1，运行时 btrfs 命令由 prebuild Debian 的 6.14-1 提供**（两处均有，相互覆盖后以 rsync 后到的 Debian 文件为准）。

### Q5. 为什么 1.7 的 btrfs 镜像能"合理尺寸/自动扩展"（对比 Debian 8 GiB 分区 + 5.16.2 `--rootdir` 30% 开销 9.64 GiB）

**主要结论：1.7 并没有更省的镜像生成方式，也没有消除 30% chunk 开销；它靠"分区占满整盘 + 镜像不 padding + 启动 resize fs"绕开固定小分区的限制。**

实测对比表：

| 项 | 1.7 QuecPi QCLinux (Yocto) | 当前 Debian SDK (12 GiB 方案) |
|---|---|---|
| 镜像生成命令 | `dd seek=${ROOTFS_SIZE} count=0 bs=1024` + `mkfs.btrfs -n 4096 --shrink -r <rootfs> <file>`（`image_types.bbclass:104-111,277`） | `truncate -s 12G` + `mkfs.btrfs -f -L system --rootdir <rootfs> --shrink`（`tools/make-flash-image.sh:111-113`） |
| mkfs.btrfs 版本 | poky native **6.7.1**（SRCREV 60abf7a） | host **5.16.2**（07 报告） |
| nodesize | `-n 4096` → 4096 | 默认 → 16384（`dump-super`） |
| rootfs 文件数据量 | `du -sb` 14,092,399,825 B = **13.12 GiB**（`du -sk` 14,107,676 KiB） | 解包文件字节和 6,533,637,526 B = **6.085 GiB**（`rootfs.tar` 6.3 GiB） |
| mkfs 输出 Data chunk | 2388×8 MiB = **18.66 GiB**（`log.do_image_btrfs:` 输出；`dump-tree -t chunk` 2388 DATA） | 1103×8 MiB = **8.62 GiB**（`dump-tree -t chunk`；07 报告旧 8 GiB 镜像 1103 个） |
| data chunk / 数据 | 18.66 / 13.12 = **1.42x** | 8.62 / 6.085 = **1.42x**（旧报告 1.43x） |
| Metadata | 2×256 MiB DUP = 512 MiB | 2×256 MiB DUP = 512 MiB |
| System | 8 MiB DUP | 8 MiB DUP |
| 文件系统 total_bytes | **21,127,757,824 B = 19.68 GiB** | **10,348,396,544 B = 9.64 GiB** |
| 镜像文件大小（是否 padding） | 21,127,757,824 B（**= fs 大小，不 padding**；稀疏：blocks 28,617,552×512 ≈ 14.65 GB） | `system-small.img` = 12,884,901,888 B（**truncate 补零到 12 GiB**；blocks 13,441,912×512 ≈ 6.4? [见注]） |
| 初始 `ROOTFS_SIZE` 基准 | 17,010,688 KiB = 16.22 GiB（`IMAGE_OVERHEAD_FACTOR=1.2`）→ mkfs 放大到 19.68 GiB | 12 GiB 固定 |
| 分区尺寸 | `system` 在烧录时由 `patch0.xml` 改为 `NUM_DISK_SECTORS-6` → **占满整块 UFS**；XML 里 10 GiB 只是占位 | 设备 vendor GPT 的 system 实测 ~114 GiB（`02` 报告引 `verify-evidence.txt:91`）；`rawprogram0.xml` 只声明 12 GiB 写入量，SDK 不烧 GPT |
| 自动扩展机制 | `pi-cleanup.service` → `pi-cleanup.sh:134 btrfs filesystem resize max /`（每次启动）；`ota_run` 主流程首行同名命令（ConditionPathExists fct flag） | `quectel-pi-h1-grow-rootfs.service`（`ConditionPathExists=!/var/lib/.rootfs-grown`，ExecStartPost touch 标记）→ 分支 btrfs: `btrfs filesystem resize max /`（ext4: `resize2fs`） |
| grow-flag | 无（每次启动执行） | `/var/lib/.rootfs-grown` 一次性标记 |
| fstab 根项 | 无（`# UNCONFIGURED FSTAB...`）；靠 UKI cmdline + initramfs 92-ota `-o subvol=` | `/dev/disk/by-partlabel/system / btrfs rw,noatime 0 0`（`make-flash-image.sh:59-60`） |
| 是否用 growpart/改 GPT | 否；GPT patch 在烧录阶段（vendor ptool） | 否；`patch0.xml` 为 no-op（`boards/quectel-pi-h1/flash/patch0.xml`） |
| rootfs 内容 | 13.12 GiB（含 Debian gnome + NPU 模型等；`usr/share` 6.7 G、`usr/lib` 4.5 G） | 6.085 GiB |

注：Debian 12 GiB 镜像 `stat` blocks=13,441,912（×512 ≈ 6.88 GB 实际分配，因为 `truncate` 产生稀疏尾部，故小于 12 GiB 的表观大小）。

结论：
- 1.7 不是"镜像小/省空间"，而是**把 19.68 GiB 的镜像直接写进一个"占满整块盘"的 system 分区**（patch0.xml 改写 GPT last LBA），因此不需要把 rootfs 塞进 8 GiB/12 GiB 固定大小的镜像分区；同时镜像**不需要补零到分区大小**（`rawprogram` 的 size=0）。
- 1.7 的 `--shrink` 与 Debian 一样只是截掉尾部未分配空间，**不回收 8 MiB 空 chunk**；两边约 1.42x 的 data chunk 膨胀率完全一致（6.7.1 vs 5.16.2 在该行为上无本质差别，已用 chunk 数与 `log.do_image_btrfs` 实测）。
- 1.7 的 `-n 4096` 只影响 metadata/sys 节点大小（总 metadata 同为 2×256 MiB DUP），**对 30% data 开销无帮助**。
- Debian 若把 system 初始镜像提到 12 GiB（当前方案），9.64 GiB 最小 btrfs 可以放下，`btrfs filesystem resize max /` 首启再扩到 ~114 G，整体与 1.7 语义相同（差别只是镜像补零到 12 GiB + rawprogram 写 12 GiB；1.7 镜像不补零、rawprogram size=0、分区烧录时扩满）。

### Q6. 可借鉴到 Debian SDK 的具体建议（不改 GPT 前提下）

**确定可落地 / 建议保持现状：**

1. **维持 12 GiB 方案**：1.7 的实测同样有 1.42x chunk 开销，没有任何"缩小 btrfs 镜像"的魔法；9.64 GiB 最小镜像 + 12 GiB 分区/写入量可行（08 已实测 12 GiB 镜像有效、`btrfs check --readonly` rc=0）。不须为了模仿 1.7 去改 mkfs 生成流程。
2. **保留现有一次性 grow 服务语义**：Debian `quectel-pi-h1-grow-rootfs.service` 已按 btrfs/ext4 分支 `btrfs filesystem resize max /`，且有 `/var/lib/.rootfs-grown` 标记（`boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-pi-h1-grow-rootfs.service:4,8-9`；脚本 `boards/quectel-pi-h1/rootfs/usr/sbin/quectel-pi-h1-grow-rootfs:7`）。这与 1.7 `pi-cleanup.sh:134` 的 `btrfs filesystem resize max /` **命令一致**，但更干净（1.7 每次 boot 都写）。**不需要**改成 systemd `x-systemd.growfs`，也不需要在 fstab 加 `x-systemd.growfs`（Debian 已有服务；若未来改用 systemd 原生路径才是替代方案，属可选且需上板验证）。
3. **不要引入 1.7 的 `ota_run main()` 每次开机 resize / `pi-cleanup.sh` 无条件 resize 写法**；一次性标记已覆盖需求。
4. **不需要 btrfs quota/qgroup/balance、不需要 subvol 删除**（当前 Debian 无子卷；未来 OTA 子卷照 01/03 报告另行处理，1.7 本身也没做 quota/balance）。

**可选的低成本优化（均为需实测项，不要未验证就改）：**

5. **`mkfs.btrfs` 加 `-n 4096`**：1.7 用 `-n 4096`（log 与 `dump-super` 证实 nodesize=4096；Debian 当前默认 16384）。理论上减小 metadata 节点浪费（1.7 metadata DUP 512 MiB 与 Debian 同为 512 MiB，主要收益在小文件多的 rootfs 上体现为 metadata 树高度/占用略降），**对 9.64 GiB 的 data chunk 主导尺寸几乎无影响**；是否能让 9.64 GiB 下降到 9.5 左右 **未实测**。
6. **学 1.7 取消 `truncate -s 12G` 补零 + rawprogram system 用 0**：1.7 `rawprogram0.xml` system `size_in_KB="0" num_partition_sectors="0"`，镜像只保留 `--shrink` 大小（19.68 GiB 稀疏），烧录更快/更省下载空间。Debian `make-flash-image.sh:123` 目前 `truncate -s "${GIB}G"` 把镜像补到 12 GiB，且 `rawprogram0.xml:4` 写 `12582912.0` / `3145728`。**属推测/需实测**：要确认 qdl 对 `rawprogram0.xml` 中 `size_in_KB=0`/`num_partition_sectors=0` 的行为（1.7 用同一 vendor qdl 流程且 patch0 也只动 GPT 分区大小，说明可行，但 Debian 有 08 报告改动历史，改前需上板确认 QDL 不校验、不广播失败）。如果改动，建议保留 12 GiB 的 max 检查（fail-fast）只去掉最终 `truncate -s 12G`，并把 rawprogram 的 system 大小设为 0 或实际镜像大小。
7. **若想进一步降低最小镜像尺寸（9.64 GiB → 更小）**：1.7 没有提供可行先例；已知可行方向是 `mkfs.btrfs --rootdir` 的 30% chunk 开销无法在 5.16.2 下用 `-m single`/`-M`/`--shrink` 消除（07 报告已证），可探索用更高版本 btrfs-progs（1.7 用的 6.7.1 实测同样 1.42x，**也不行**）或 privileged mount 后 `btrfs balance` 回收空 chunk 再 `resize max` 的离线流程（**未验证**，且 Debian 构建环境权限/时间成本高，不建议作为首选）。
8. **不要照抄 1.7 的 `qcom-resize-partitions`/`resize-partition.service`**：它只处理 ext4（`resize-partition.service.in:47` 会 `e2fsck -n` 然后可能 `mkfs.ext4`），对 btrfs 灾难性，且 1.7 自己已从镜像移除。
9. **1.7 的 `quec-ufs-size` 内核模块**（`layers/meta-quectel/recipes-quectel/ufs-driver/files/quec-ufs-size/quec_ufs_size.c`）只是把 `/sys/block/sda/size` 换算成 GB 输出到 `/proc/quec_ufs_size`，**不参与扩容**，无需借鉴。

**未确认/需实测项清单：**
- 1.7 启动后 `df -h /` 是否确实为整盘容量（代码上 `pi-cleanup.sh`/`ota_run` 会执行 `btrfs filesystem resize max /`，但未上板验证）。
- 1.7 板卡 UFS 总容量与 system 分区最终字节数（`patch0.xml` 用 `NUM_DISK_SECTORS-6` 动态值，树内无盘容量；**未确认**）。
- 1.7 实际运行根挂载 `mount | grep ' / '` 的具体选项（`space_cache=v2`、`relatime` 属推断，未上板）。
- Debian 侧 `-n 4096` 对真实 rootfs 最小镜像尺寸的精确影响（**未实测**）。
- Debian 侧去掉 12 GiB 补零 + rawprogram `size=0` 后 qdl 烧录/启动是否正常（**需上板实测**；如不验证则保持 08 的 12 GiB 现状）。
