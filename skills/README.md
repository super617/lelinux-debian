# SDK skills

Operational guides for this SDK. All three are written from measured results on
Quectel QuecPi Alpha (QCS6490), 2026-12-14 - not from documentation alone.

| Skill | Use it when |
|---|---|
| [build-SKILL.md](build-SKILL.md) | You need to (re)build the firmware: rootfs, UKI, flash assets. Covers LE/QLI 2.1 version pinning and the build pitfalls (arm64 UKI stub, fakeroot ownership, DT base, console order). |
| [flash-SKILL.md](flash-SKILL.md) | You need to put the image on the board: entering EDL, `qdl`, verification, iteration cost, and full rollback. Includes a symptom-to-cause table. |
| [kmod-integrate-SKILL.md](kmod-integrate-SKILL.md) | You need to add or port a third-party kernel driver (e.g. a vendor NIC driver) to the 7.2 kernel and bake it into the image. Covers vermagic matching, cross-toolchain setup, 7.x API adaptation, autoload and PCIe enablement. |

Tooling these skills refer to:

```
./build-firmware.sh              full build         (build-SKILL)
./tools/build-kmods.sh           driver build       (kmod-integrate-SKILL)
./tools/make-flash-image.sh      image assembly     (build/flash-SKILL)
qdl -s ufs -i . ...              flashing           (flash-SKILL)
```
