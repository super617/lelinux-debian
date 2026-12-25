#!/bin/bash
# Container-side Ubuntu 26.04 arm64 rootfs builder (debos-trixie:3, privileged).
# Writes only under $UBUNTU_OUT; reads SDK and local repo read-only.
set -e
# shellcheck source=../tools/lib.sh
. "$SDK/tools/lib.sh"
sdk_init "$BOARD"
OUT="$UBUNTU_OUT"
export OUT

ROOTFS="$OUT/rootfs"
mkdir -p "$OUT"
rm -rf "$ROOTFS" "$OUT/rootfs.tar"

mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc 2>/dev/null || true
[ -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ] \
    || warn "qemu-aarch64 binfmt handler not visible"

say "1/5 mmdebstrap resolute (arm64)"
mmdebstrap \
    --architectures=arm64 --mode=root --variant=minbase \
    --components=main,restricted,universe,multiverse \
    --keyring="$KR_FILE" \
    resolute "$ROOTFS" http://ports.ubuntu.com/ubuntu-ports

cleanup() {
    set +e
    for m in "$ROOTFS/media/apt-local-repo" "$ROOTFS/dev/pts" "$ROOTFS/dev" \
             "$ROOTFS/proc" "$ROOTFS/sys" "$ROOTFS/run"; do
        mountpoint -q "$m" && umount "$m"
    done
}
trap cleanup EXIT

mkdir -p "$ROOTFS/proc" "$ROOTFS/sys" "$ROOTFS/dev" "$ROOTFS/dev/pts" "$ROOTFS/run"
mount --bind /proc "$ROOTFS/proc"
mount --bind /sys "$ROOTFS/sys"
mount --bind /dev "$ROOTFS/dev"
mount --bind /dev/pts "$ROOTFS/dev/pts"
mount -t tmpfs tmpfs "$ROOTFS/run"
mkdir -p "$ROOTFS/run/lock"

rm -f "$ROOTFS/etc/resolv.conf"
cp /etc/resolv.conf "$ROOTFS/etc/resolv.conf"

install -D -m 0644 "$KR_FILE" "$ROOTFS/usr/share/keyrings/ubuntu-archive-keyring.gpg"
rm -f "$ROOTFS/etc/apt/sources.list"
find "$ROOTFS/etc/apt/sources.list.d" -mindepth 1 -maxdepth 1 -type f -delete 2>/dev/null || true
mkdir -p "$ROOTFS/etc/apt/sources.list.d"
cat > "$ROOTFS/etc/apt/sources.list.d/ubuntu.sources" <<'EOF'
Types: deb
URIs: http://ports.ubuntu.com/ubuntu-ports
Suites: resolute resolute-updates resolute-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF

[ -f /repo/Packages ] || die "missing /repo/Packages (isolated Ubuntu apt repo)"
mkdir -p "$ROOTFS/media/apt-local-repo"
mount --bind /repo "$ROOTFS/media/apt-local-repo"
mount -o remount,bind,ro "$ROOTFS/media/apt-local-repo"
printf 'deb [trusted=yes] file:/media/apt-local-repo ./\n' \
    > "$ROOTFS/etc/apt/sources.list.d/sdk-local.list"
cat > "$ROOTFS/usr/sbin/policy-rc.d" <<'EOF'
#!/bin/sh
exit 101
EOF
chmod 755 "$ROOTFS/usr/sbin/policy-rc.d"

CHROOT=(chroot "$ROOTFS" /usr/bin/env -i \
    HOME=/root TERM=dumb LANG=C LC_ALL=C DEBIAN_FRONTEND=noninteractive \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin)

say "2/5 apt update + suite upgrade"
"${CHROOT[@]}" apt-get update
"${CHROOT[@]}" apt-get -y --no-install-recommends dist-upgrade

PKGS=(
    # Base system, console, networking and SSH
    systemd systemd-sysv systemd-timesyncd udev kmod initramfs-tools linux-base
    openssh-server network-manager netbase iproute2 ifupdown isc-dhcp-client
    ca-certificates sudo locales tzdata procps e2fsprogs util-linux dbus login
    passwd ubuntu-keyring wireless-regdb wpasupplicant rmtfs tqftpserv qbootctl

    # Ubuntu 26.04 Qualcomm/ADSP/GPU/wireless firmware (misc/dsp overlap needs force-overwrite)
    linux-firmware-qualcomm-graphics linux-firmware-qualcomm-misc
    linux-firmware-qualcomm-wireless firmware-qcom-dsp ezurio-qca-firmware
    hexagon-dsp-binaries-thundercomm-rb3gen2

    # GNOME desktop, GIS and Debian variant equivalents on Ubuntu resolute
    gdm3 gnome-shell gnome-session gnome-settings-daemon gnome-initial-setup
    gnome-control-center gnome-keyring gnome-backgrounds gnome-menus gnome-user-docs
    gnome-bluetooth-sendto gnome-sushi orca tecla adwaita-icon-theme
    glib-networking gsettings-desktop-schemas
    baobab gnome-calculator gnome-calendar gnome-characters gnome-clocks
    gnome-contacts gnome-disk-utility gnome-font-viewer gnome-logs gnome-maps
    gnome-software gnome-text-editor gnome-weather nautilus simple-scan yelp
    loupe papers ptyxis resources gnome-snapshot
    cups evolution-data-server fonts-adwaita fonts-cantarell fonts-font-awesome
    fonts-symbola fonts-noto-cjk fonts-noto-core fonts-noto-color-emoji
    gstreamer1.0-packagekit gstreamer1.0-plugins-base gstreamer1.0-plugins-good
    gvfs-backends gvfs-fuse libatk-adaptor libcanberra-pulse libglib2.0-bin
    libpam-gnome-keyring pipewire-audio system-config-printer-common
    system-config-printer-udev zenity ibus ibus-gtk4 xdg-utils
    xdg-desktop-portal xdg-desktop-portal-gnome ubuntu-wallpapers avahi-daemon
    libnss-mdns blueman

    # libcamera, PipeWire and GStreamer; camx-camera comes from ubuntu/debs
    libcamera-tools libcamera-v4l2 libcamera0.7 libcamera-ipa
    ocl-icd-libopencl1 "camx-camera=${CAMX_UBUNTU_VERSION}"
    gstreamer1.0-libcamera libspa-0.2-libcamera libspa-0.2-bluetooth
    gstreamer1.0-tools v4l-utils pipewire pipewire-pulse wireplumber
    pavucontrol alsa-ucm-conf alsa-utils

    # Common CLI tools from the Debian useful/comfortable sets
    git curl wget less nano vim htop bash-completion iputils-ping net-tools
    usbutils pciutils tree unzip zip man-db rfkill ethtool strace tcpdump
    iperf3 fio i2c-tools device-tree-compiler stress-ng tpm2-tools fwupd efivar
    bluez expect

    "linux-image-${KVER}=${KDEBVER}" "linux-headers-${KVER}=${KDEBVER}"
)
for deb in "$UBUNTU_DEB_REPO/${VENDOR_PKG}_"*_arm64.deb; do
    [ -e "$deb" ] || continue
    PKGS+=("${VENDOR_PKG}=$(dpkg-deb -f "$deb" Version)")
    break
done
for deb in "$UBUNTU_DEB_REPO/${BOARD}-kmod-"*_arm64.deb; do
    [ -e "$deb" ] || continue
    PKGS+=("$(dpkg-deb -f "$deb" Package)=$(dpkg-deb -f "$deb" Version)")
done

say "3/5 installing Ubuntu packages + SDK kernel/vendor/kmod debs"
"${CHROOT[@]}" apt-get -y --no-install-recommends \
    -o Dpkg::Options::=--force-overwrite install "${PKGS[@]}"

say "4/5 configuring host/user/services"
echo ubuntu-pi-h1 > "$ROOTFS/etc/hostname"
cat > "$ROOTFS/etc/hosts" <<'EOF'
127.0.0.1	localhost
127.0.1.1	ubuntu-pi-h1
::1		localhost ip6-localhost ip6-loopback
ff02::1		ip6-allnodes
ff02::2		ip6-allrouters
EOF
cat > "$ROOTFS/etc/fstab" <<'EOF'
# Populated by tools/make-flash-image.sh when the flash images are built.
EOF
chown root:root "$ROOTFS/etc/hostname" "$ROOTFS/etc/hosts" "$ROOTFS/etc/fstab"
chmod 644 "$ROOTFS/etc/hostname" "$ROOTFS/etc/hosts" "$ROOTFS/etc/fstab"

printf 'd /run/gnome-initial-setup 0700 gnome-initial-setup gnome-initial-setup -\n' \
    > "$ROOTFS/usr/lib/tmpfiles.d/gnome-initial-setup.conf"
mkdir -p "$ROOTFS/etc/modprobe.d" "$ROOTFS/etc/sudoers.d" "$ROOTFS/etc/modules-load.d"
printf 'blacklist lontium_lt9611c\n' > "$ROOTFS/etc/modprobe.d/lt9611-uxd-only.conf"
printf 'msm\n' > "$ROOTFS/etc/modules-load.d/00-msm.conf"
printf '%%sudo ALL=(ALL) NOPASSWD:ALL\n' > "$ROOTFS/etc/sudoers.d/90-debos"
printf 'Defaults !fqdn\n' > "$ROOTFS/etc/sudoers.d/disable-fqdn"
extra_groups="adm audio kvm render sudo video"
for g in docker fastrpc; do
    grep -q "^$g:" "$ROOTFS/etc/group" && extra_groups="$extra_groups $g"
done
printf '\nEXTRA_GROUPS="%s"\nADD_EXTRA_GROUPS=1\n' "$extra_groups" \
    >> "$ROOTFS/etc/adduser.conf"
chown root:root "$ROOTFS/usr/lib/tmpfiles.d/gnome-initial-setup.conf" \
    "$ROOTFS/etc/modprobe.d/lt9611-uxd-only.conf" \
    "$ROOTFS/etc/modules-load.d/00-msm.conf" \
    "$ROOTFS/etc/sudoers.d/90-debos" "$ROOTFS/etc/sudoers.d/disable-fqdn"
chmod 644 "$ROOTFS/usr/lib/tmpfiles.d/gnome-initial-setup.conf" \
    "$ROOTFS/etc/modprobe.d/lt9611-uxd-only.conf" \
    "$ROOTFS/etc/modules-load.d/00-msm.conf"
chmod 440 "$ROOTFS/etc/sudoers.d/90-debos" "$ROOTFS/etc/sudoers.d/disable-fqdn"

mkdir -p "$ROOTFS/etc/ssh/sshd_config.d"
printf 'PasswordAuthentication yes\n' > "$ROOTFS/etc/ssh/sshd_config.d/50-sdk-password-auth.conf"
chown root:root "$ROOTFS/etc/ssh/sshd_config.d/50-sdk-password-auth.conf"
chmod 644 "$ROOTFS/etc/ssh/sshd_config.d/50-sdk-password-auth.conf"

"${CHROOT[@]}" bash -ec '
set -e
if grep -q "^# *en_US\.UTF-8 UTF-8" /etc/locale.gen; then
    sed -ri "s/^# *en_US\.UTF-8 UTF-8/en_US.UTF-8 UTF-8/" /etc/locale.gen
elif ! grep -q "^en_US\.UTF-8 UTF-8" /etc/locale.gen; then
    echo "en_US.UTF-8 UTF-8" >> /etc/locale.gen
fi
locale-gen
printf "LANG=en_US.UTF-8\n" > /etc/default/locale
'

"${CHROOT[@]}" bash -ec '
set -e
for g in adm audio kvm render sudo video; do
    getent group "$g" >/dev/null || groupadd --system "$g"
done
getent group gnome-initial-setup >/dev/null || groupadd --system gnome-initial-setup
if ! getent passwd gnome-initial-setup >/dev/null; then
    useradd --system --gid gnome-initial-setup \
        --home-dir /run/gnome-initial-setup --shell /usr/sbin/nologin \
        --comment "GNOME Initial Setup" gnome-initial-setup
fi
'

"${CHROOT[@]}" systemctl enable NetworkManager.service ssh.service serial-getty@ttyMSM0.service systemd-timesyncd.service || true
"${CHROOT[@]}" systemctl enable systemd-modules-load.service >/dev/null 2>&1 || true
for unit in NetworkManager.service ssh.service; do
    [ -f "$ROOTFS/usr/lib/systemd/system/$unit" ] || die "Ubuntu rootfs has no $unit unit"
    mkdir -p "$ROOTFS/etc/systemd/system/multi-user.target.wants"
    ln -sf "/usr/lib/systemd/system/$unit" \
        "$ROOTFS/etc/systemd/system/multi-user.target.wants/$unit"
done
[ -f "$ROOTFS/usr/lib/systemd/system/serial-getty@.service" ] \
    || die "Ubuntu rootfs has no serial-getty@.service unit"
mkdir -p "$ROOTFS/etc/systemd/system/getty.target.wants"
ln -sf /usr/lib/systemd/system/serial-getty@.service \
    "$ROOTFS/etc/systemd/system/getty.target.wants/serial-getty@ttyMSM0.service"
[ -f "$ROOTFS/usr/lib/systemd/system/systemd-timesyncd.service" ] \
    || die "Ubuntu rootfs has no systemd-timesyncd.service unit"
mkdir -p "$ROOTFS/etc/systemd/system/sysinit.target.wants"
ln -sf /usr/lib/systemd/system/systemd-timesyncd.service \
    "$ROOTFS/etc/systemd/system/sysinit.target.wants/systemd-timesyncd.service"
[ -f "$ROOTFS/usr/lib/systemd/system/systemd-modules-load.service" ] \
    || die "Ubuntu rootfs has no systemd-modules-load.service unit"
ln -sf /usr/lib/systemd/system/systemd-modules-load.service \
    "$ROOTFS/etc/systemd/system/sysinit.target.wants/systemd-modules-load.service"
install -D -m 0755 "$SDK/ubuntu/files/quectel-bt-mac-wait" \
    "$ROOTFS/usr/libexec/quectel-bt-mac-wait"
install -D -m 0644 "$SDK/ubuntu/files/quectel-bt-mac-wait.conf" \
    "$ROOTFS/etc/systemd/system/quectel-bt-mac@.service.d/10-wait.conf"
chown root:root "$ROOTFS/usr/libexec/quectel-bt-mac-wait" \
    "$ROOTFS/etc/systemd/system/quectel-bt-mac@.service.d/10-wait.conf"
"${CHROOT[@]}" systemctl disable qbootctl.service >/dev/null 2>&1 || true
"${CHROOT[@]}" systemctl mask qbootctl.service >/dev/null 2>&1 || true
find "$ROOTFS/etc/systemd/system" -mindepth 2 -type l -name 'qbootctl.service' -delete
ln -sf /dev/null "$ROOTFS/etc/systemd/system/qbootctl.service"
"${CHROOT[@]}" ssh-keygen -A
if [ ! -f "$ROOTFS/boot/initrd.img-$KVER" ]; then
    "${CHROOT[@]}" update-initramfs -c -k "$KVER"
else
    "${CHROOT[@]}" update-initramfs -u -k "$KVER"
fi

for f in "$ROOTFS/boot/vmlinuz-$KVER" "$ROOTFS/boot/initrd.img-$KVER" \
         "$ROOTFS/usr/lib/linux-image-$KVER/$DTB" "$ROOTFS/usr/lib/os-release" \
         "$ROOTFS/usr/lib/firmware/qcom/qcs6490/adsp.mbn" \
         "$ROOTFS/usr/lib/firmware/qcom/qcs6490/cdsp.mbn" \
         "$ROOTFS/usr/lib/firmware/qcom/qcs6490/a660_zap.mbn.zst" \
         "$ROOTFS/usr/lib/firmware/qcom/qcs6490/qupv3fw.elf.zst" \
         "$ROOTFS/usr/lib/firmware/qcom/qcs6490/wpss.mbn.zst" \
         "$ROOTFS/etc/systemd/timesyncd.conf" \
         "$ROOTFS/etc/default/locale"; do
    [ -s "$f" ] || die "Ubuntu rootfs is missing $f"
done
find "$ROOTFS/usr/lib/firmware" -name 'a660_sqe.fw*' | grep -q . \
    || die "Ubuntu rootfs is missing qcom/a660_sqe.fw*"
for p in linux-firmware-qualcomm-graphics linux-firmware-qualcomm-misc \
         linux-firmware-qualcomm-wireless firmware-qcom-dsp ezurio-qca-firmware \
         hexagon-dsp-binaries-thundercomm-rb3gen2 systemd-timesyncd gdm3 \
         gnome-shell gnome-initial-setup libcamera0.7 libcamera-tools libcamera-v4l2 \
         libcamera-ipa gstreamer1.0-libcamera libspa-0.2-libcamera pipewire wireplumber; do
    dpkg-query --admindir="$ROOTFS/var/lib/dpkg" -W -f='${Status}' "$p" 2>/dev/null \
        | grep -q '^install ok installed$' || die "Ubuntu rootfs package $p not installed"
done
repo_camx_versions=$(awk 'BEGIN{RS="";FS="\n"} {p="";v=""; for(i=1;i<=NF;i++){if($i~/^Package: /)p=substr($i,10); if($i~/^Version: /)v=substr($i,10)} if(p=="camx-camera") print v}' /repo/Packages)
[ "$repo_camx_versions" = "$CAMX_UBUNTU_VERSION" ] \
    || die "/repo camx-camera versions '${repo_camx_versions}' != ${CAMX_UBUNTU_VERSION}"
camx_state=$(dpkg-query --admindir="$ROOTFS/var/lib/dpkg" -W \
    -f='${Status} ${Version}' camx-camera 2>/dev/null || true)
[ "$camx_state" = "install ok installed ${CAMX_UBUNTU_VERSION}" ] \
    || die "camx-camera not installed at ${CAMX_UBUNTU_VERSION} (got: ${camx_state:-missing})"
for f in usr/bin/qmmf-cam usr/bin/cam-server usr/bin/camx-v4l2-bridge \
         etc/systemd/system/cam-server.service \
         "lib/modules/$KVER/updates/camera/camera_qcm6490.ko" \
         "lib/modules/$KVER/extra/v4l2loopback.ko" \
         usr/lib/aarch64-linux-gnu/libxml2.so.2 \
         usr/lib/aarch64-linux-gnu/libcamera.so.0.4 \
         usr/lib/aarch64-linux-gnu/libcamera-base.so.0.4; do
    [ -e "$ROOTFS/$f" ] || die "Ubuntu rootfs is missing $f"
done
[ "$(cat "$ROOTFS/etc/modules-load.d/00-msm.conf")" = "msm" ] \
    || die "/etc/modules-load.d/00-msm.conf does not contain msm"
first_mod=$(find "$ROOTFS/etc/modules-load.d" -maxdepth 1 -type f -name '*.conf' \
    -printf '%f\n' | sort | head -1)
[ "$first_mod" = "00-msm.conf" ] \
    || die "00-msm.conf is not the first modules-load.d config (got $first_mod)"
[ -e "$ROOTFS/etc/systemd/system/sysinit.target.wants/systemd-modules-load.service" ] \
    || [ -e "$ROOTFS/usr/lib/systemd/system/sysinit.target.wants/systemd-modules-load.service" ] \
    || die "systemd-modules-load.service is not enabled"
[ "$(readlink "$ROOTFS/etc/systemd/system/qbootctl.service")" = "/dev/null" ] \
    || die "qbootctl.service is not masked"
[ -x "$ROOTFS/usr/libexec/quectel-bt-mac-wait" ] \
    || die "Ubuntu rootfs quectel-bt-mac-wait wrapper is not executable"
bt_dropin="$ROOTFS/etc/systemd/system/quectel-bt-mac@.service.d/10-wait.conf"
grep -q '^After=bluetooth.service$' "$bt_dropin" \
    || die "quectel-bt-mac drop-in missing After=bluetooth.service"
grep -q '^ExecStart=/usr/libexec/quectel-bt-mac-wait %i$' "$bt_dropin" \
    || die "quectel-bt-mac drop-in missing wrapper ExecStart"
[ -f "$ROOTFS/etc/systemd/system/quectel-bt-mac@.service" ] \
    || die "vendor quectel-bt-mac@.service unit missing"
[ -f "$ROOTFS/etc/udev/rules.d/90-quectel-bt-mac.rules" ] \
    || die "vendor 90-quectel-bt-mac.rules missing"
for bt_link in "$ROOTFS/etc/systemd/system/bluetooth.target.wants/bluetooth.service" \
    "$ROOTFS/usr/lib/systemd/system/bluetooth.target.wants/bluetooth.service"; do
    [ -L "$bt_link" ] && break
done
[ -L "$bt_link" ] || die "bluetooth.service is not enabled"
for bt_mask in quectel-bt-mac@hci0.service quectel-bt-mac@.service; do
    if [ -L "$ROOTFS/etc/systemd/system/$bt_mask" ]; then
        [ "$(readlink "$ROOTFS/etc/systemd/system/$bt_mask")" != "/dev/null" ] \
            || die "quectel-bt-mac is masked: $bt_mask"
    fi
done
[ -f "$ROOTFS/usr/lib/systemd/system/gdm.service" ] \
    || die "gdm.service missing"
grep -q '^LANG=en_US.UTF-8$' "$ROOTFS/etc/default/locale" \
    || die "/etc/default/locale is not en_US.UTF-8"
"${CHROOT[@]}" locale -a | grep -qix 'en_US.utf8' \
    || die "en_US.UTF-8 locale was not generated"
grep -q '^ID=ubuntu' "$ROOTFS/usr/lib/os-release" || die "os-release is not Ubuntu"
grep -q '^VERSION_ID="26.04"' "$ROOTFS/usr/lib/os-release" || die "os-release is not 26.04"
grep -q '^root:' "$ROOTFS/etc/passwd" || die "root user missing"
grep -q '^gnome-initial-setup:' "$ROOTFS/etc/passwd" \
    || die "gnome-initial-setup system user missing"
for f in "$ROOTFS/etc/passwd" "$ROOTFS/etc/shadow" "$ROOTFS/etc/group"; do
    ! grep -q '^debian:' "$f" || die "debian entry must not exist in $f"
done
[ ! -e "$ROOTFS/home/debian" ] || die "/home/debian must not exist"
awk -F: '$3 >= 1000 && $3 < 65534 { print $1 }' "$ROOTFS/etc/passwd" \
    | grep -q . && die "pre-created regular user found in Ubuntu rootfs"

rm -f "$ROOTFS/etc/apt/sources.list.d/sdk-local.list" "$ROOTFS/usr/sbin/policy-rc.d"
umount "$ROOTFS/media/apt-local-repo"
rmdir "$ROOTFS/media/apt-local-repo"
"${CHROOT[@]}" apt-get clean
find "$ROOTFS/var/lib/apt/lists" -mindepth 1 -maxdepth 1 \
    ! -name partial ! -name lock -exec rm -rf {} +
find "$ROOTFS/var/lib/apt/lists/partial" -mindepth 1 -delete 2>/dev/null || true
find "$ROOTFS/var/cache/apt/archives" -mindepth 1 -maxdepth 1 ! -name partial -exec rm -rf {} +
find "$ROOTFS/var/cache/apt/archives/partial" -mindepth 1 -delete 2>/dev/null || true
rm -f "$ROOTFS/etc/resolv.conf"
find "$ROOTFS/tmp" -mindepth 1 -delete 2>/dev/null || true

cleanup
trap - EXIT

say "5/5 packing rootfs.tar"
tar --xattrs --xattrs-include='*' --acls --numeric-owner -cf "$OUT/rootfs.tar" -C "$ROOTFS" .
ls -lh "$OUT/rootfs.tar"
