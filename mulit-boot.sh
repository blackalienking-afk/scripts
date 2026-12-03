sudo python3 - << 'PY'
p1 = '''#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -ne 0 ]]; then exec sudo bash "$0" "$@"; fi
if [[ -z "${INHIBITED:-}" ]]; then
    export INHIBITED=1
    exec systemd-inhibit --what=idle:sleep:handle-lid-switch --who="OS-Deploy" --why="4-OS RAID10 Master Deploy" "$0" "$@"
fi

echo "=== [PHASE 1] Installing host tools & cleaning mounts ==="
for m in /mnt/alpine /mnt/rhel /mnt/kali /mnt/ubuntu /mnt/shared_data; do
    umount -R "$m" 2>/dev/null || true
done

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq curl wget ca-certificates gnupg debootstrap dnf rpm gdisk parted dosfstools xfsprogs e2fsprogs mdadm openssl pciutils util-linux

if [[ ! -e /usr/share/debootstrap/scripts/kali-rolling ]]; then
    ln -s /usr/share/debootstrap/scripts/sid /usr/share/debootstrap/scripts/kali-rolling
fi

TARGET_DISK="/dev/nvme0n1"
RAID_DEV="/dev/md0"

if [[ ! -b "${RAID_DEV}p6" ]]; then
    mdadm --stop "$RAID_DEV" 2>/dev/null || true
    efibootmgr -b 0000 -B 2>/dev/null || true
    wipefs -af "$TARGET_DISK"
    sgdisk --zap-all "$TARGET_DISK"
    parted -s "$TARGET_DISK" mklabel gpt
    parted -s "$TARGET_DISK" mkpart "EFI" fat32 1MiB 1025MiB
    parted -s "$TARGET_DISK" set 1 esp on
    parted -s "$TARGET_DISK" mkpart "raid1" 1025MiB 122000MiB
    parted -s "$TARGET_DISK" mkpart "raid2" 122000MiB 243000MiB
    parted -s "$TARGET_DISK" mkpart "raid3" 243000MiB 364000MiB
    parted -s "$TARGET_DISK" mkpart "raid4" 364000MiB 485000MiB
    for i in 2 3 4 5; do parted -s "$TARGET_DISK" set "$i" raid on; done
    partprobe "$TARGET_DISK"; udevadm settle; sleep 2
    mkfs.fat -F32 -n EFI "${TARGET_DISK}p1"
    sysctl -w dev.raid.speed_limit_min=500000 >/dev/null
    mdadm --create --verbose --run "$RAID_DEV" --level=10 --metadata=1.2 --raid-devices=4 \\
        "${TARGET_DISK}p2" "${TARGET_DISK}p3" "${TARGET_DISK}p4" "${TARGET_DISK}p5"
    sleep 2
    parted -s "$RAID_DEV" mklabel gpt
    parted -s "$RAID_DEV" mkpart "swap" linux-swap 1MiB 16385MiB
    parted -s "$RAID_DEV" mkpart "Alpine" ext4 16385MiB 31745MiB
    parted -s "$RAID_DEV" mkpart "RHEL" xfs 31745MiB 82945MiB
    parted -s "$RAID_DEV" mkpart "Kali" ext4 82945MiB 134145MiB
    parted -s "$RAID_DEV" mkpart "Ubuntu" ext4 134145MiB 185345MiB
    parted -s "$RAID_DEV" mkpart "SharedData" ext4 185345MiB 100%
    partprobe "$RAID_DEV"; udevadm settle; sleep 2
    mkswap -L SWAP "${RAID_DEV}p1"
    mkfs.ext4 -F -L ALPINE "${RAID_DEV}p2"
    mkfs.xfs -f -L RHEL "${RAID_DEV}p3"
    mkfs.ext4 -F -L KALI "${RAID_DEV}p4"
    mkfs.ext4 -F -L UBUNTU "${RAID_DEV}p5"
    mkfs.ext4 -F -L SHARED_DATA "${RAID_DEV}p6"
fi

udevadm settle
EFI_PART=$(blkid -c /dev/null -t LABEL="EFI" -o device | head -n1)
SWAP_PART=$(blkid -c /dev/null -t LABEL="SWAP" -o device | head -n1)
ALPINE_PART=$(blkid -c /dev/null -t LABEL="ALPINE" -o device | head -n1)
RHEL_PART=$(blkid -c /dev/null -t LABEL="RHEL" -o device | head -n1)
KALI_PART=$(blkid -c /dev/null -t LABEL="KALI" -o device | head -n1)
UBUNTU_PART=$(blkid -c /dev/null -t LABEL="UBUNTU" -o device | head -n1)
DATA_PART=$(blkid -c /dev/null -t LABEL="SHARED_DATA" -o device | head -n1)

EFI_UUID=$(blkid -c /dev/null -s UUID -o value "$EFI_PART")
SWAP_UUID=$(blkid -c /dev/null -s UUID -o value "$SWAP_PART")
ALPINE_UUID=$(blkid -c /dev/null -s UUID -o value "$ALPINE_PART")
RHEL_UUID=$(blkid -c /dev/null -s UUID -o value "$RHEL_PART")
KALI_UUID=$(blkid -c /dev/null -s UUID -o value "$KALI_PART")
UBUNTU_UUID=$(blkid -c /dev/null -s UUID -o value "$UBUNTU_PART")
DATA_UUID=$(blkid -c /dev/null -s UUID -o value "$DATA_PART")
MD_SCAN=$(mdadm --detail --scan)
MD_UUID=$(mdadm --detail "$RAID_DEV" | awk -F' : ' '/UUID/{print $2}')

HAS_DISPLAY=0
if [[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]] || pgrep -x "gnome-shell|Xorg|Xwayland" >/dev/null 2>&1; then HAS_DISPLAY=1; fi
MIN_OS_GIB=$(lsblk -bno SIZE "$RHEL_PART" "$KALI_PART" "$UBUNTU_PART" | sort -n | head -n1 | awk '{printf "%d", $1/1073741824}')
[[ "$HAS_DISPLAY" -eq 1 && "$MIN_OS_GIB" -ge 30 ]] && INSTALL_GUI=1 || INSTALL_GUI=0
WIFI_MODS=$(lspci -k 2>/dev/null | awk '/Network controller/,/Kernel driver in use/' | awk -F': ' '/Kernel driver in use/{print $2}' || true)
TARGET_USER="admin"
HOST_TZ=$(timedatectl show -p Timezone --value 2>/dev/null || echo "UTC")
UBUNTU_CODENAME=$(. /etc/os-release && echo "${VERSION_CODENAME:-resolute}")

mkdir -p /mnt/shared_data && mount "$DATA_PART" /mnt/shared_data
if [[ -f /mnt/shared_data/.deploy_pass ]]; then
    TARGET_PASS=$(cat /mnt/shared_data/.deploy_pass)
else
    TARGET_PASS=$(openssl rand -base64 12)
    echo "$TARGET_PASS" > /mnt/shared_data/.deploy_pass
    chmod 600 /mnt/shared_data/.deploy_pass
fi

mount_chroot() {
    local target="$1"
    mkdir -p "$target"/{dev,proc,sys,run,boot/efi,data}
    mount --bind /dev "$target/dev"; mount --bind /dev/pts "$target/dev/pts"
    mount -t proc proc "$target/proc"; mount -t sysfs sysfs "$target/sys"; mount --bind /run "$target/run"
    mount -t efivarfs efivarfs "$target/sys/firmware/efi/efivars" 2>/dev/null || true
    mount "$EFI_PART" "$target/boot/efi"
    cp -L /etc/resolv.conf "$target/etc/resolv.conf" 2>/dev/null || true
}
umount_chroot() { sync; umount -R "$1" 2>/dev/null || true; }
write_base_cfg() {
    local target="$1" root_uuid="$2" root_fs="$3" host="$4"
    cat > "$target/etc/fstab" <<FSTAB
UUID=$root_uuid  /          $root_fs  defaults        0 1
UUID=$EFI_UUID   /boot/efi  vfat      umask=0077      0 2
UUID=$SWAP_UUID  none       swap      sw              0 0
UUID=$DATA_UUID  /data      ext4      defaults,nofail 0 2
FSTAB
    echo "$host" > "$target/etc/hostname"
    printf "127.0.0.1\tlocalhost\n127.0.1.1\t%s\n" "$host" > "$target/etc/hosts"
}
'''
open("/root/master_deploy.sh", "w").write(p1)
print("Phase 1 written.")
PY
sudo python3 - << 'PY'
S = "https" + "://"
AL = "dl-cdn." + "alpinelinux.org/alpine"

p2 = f'''
echo "=== [PHASE 2] Deploying Alpine Linux ==="
ALPINE_TAR=$(curl -fsSL {S}{AL}/latest-stable/releases/x86_64/ | grep -oE 'alpine-minirootfs-[0-9]+\\.[0-9]+\\.[0-9]+-x86_64\\.tar\\.gz' | sort -V | tail -n1)
ALPINE_LATEST=$(echo "$ALPINE_TAR" | grep -oE '[0-9]+\\.[0-9]+\\.[0-9]+')
ALPINE_BRANCH="v${{ALPINE_LATEST%.*}}"

if [[ ! -f /mnt/shared_data/.done_alpine ]]; then
    MNT="/mnt/alpine"; umount_chroot "$MNT"; mkdir -p "$MNT"; mount "$ALPINE_PART" "$MNT"
    curl -fsSL "{S}{AL}/${{ALPINE_BRANCH}}/releases/x86_64/${{ALPINE_TAR}}" -o "/tmp/${{ALPINE_TAR}}"
    tar -xzf "/tmp/${{ALPINE_TAR}}" -C "$MNT"
    printf "{S}{AL}/%s/main\\n{S}{AL}/%s/community\\n" "$ALPINE_BRANCH" "$ALPINE_BRANCH" > "$MNT/etc/apk/repositories"
    mount_chroot "$MNT"; write_base_cfg "$MNT" "$ALPINE_UUID" "ext4" "alpine-node"
    echo "$MD_SCAN" > "$MNT/etc/mdadm.conf"
    ALPINE_FW=""; [[ "$WIFI_MODS" == *"iwlwifi"* ]] && ALPINE_FW="linux-firmware-intel"
    chroot "$MNT" /bin/sh -e <<CHROOT_ALPINE
apk update && apk add --no-cache alpine-base linux-lts $ALPINE_FW mkinitfs mdadm e2fsprogs openrc dhcpcd wpa_supplicant sudo bash shadow tzdata
cp "/usr/share/zoneinfo/$HOST_TZ" /etc/localtime 2>/dev/null || true
sed -i 's/^features=.*/features="ata base ide scsi usb virtio ext4 raid kms mmc nvme"/' /etc/mkinitfs/mkinitfs.conf
mkinitfs "\\$(ls /lib/modules | head -n1)"
mkdir -p /etc/wpa_supplicant && touch /etc/wpa_supplicant/wpa_supplicant.conf
for svc in devfs dmesg mdev hwdrivers; do rc-update add \\$svc sysinit; done
for svc in mdadm-raid modules sysctl hostname bootmisc networking; do rc-update add \\$svc boot; done
for svc in dhcpcd wpa_supplicant; do rc-update add \\$svc default; done
for svc in mount-ro killprocs savecache; do rc-update add \\$svc shutdown; done
echo "root:$TARGET_PASS" | chpasswd
useradd -u 1000 -m -s /bin/bash -G wheel "$TARGET_USER" 2>/dev/null || true
echo "$TARGET_USER:$TARGET_PASS" | chpasswd
echo "%wheel ALL=(ALL:ALL) ALL" > /etc/sudoers.d/wheel
CHROOT_ALPINE
    umount_chroot "$MNT"
    touch /mnt/shared_data/.done_alpine
fi
'''
open("/root/master_deploy.sh", "a").write(p2)
print("Phase 2 written.")
PY
sudo python3 - << 'PY'
S = "https" + "://"
RK = "dl." + "rockylinux.org/pub/rocky/9"

p3 = f'''
echo "=== [PHASE 3] Deploying Rocky Linux 9 / RHEL 9 ==="
if [[ ! -f /mnt/shared_data/.done_rhel ]]; then
    MNT="/mnt/rhel"; umount_chroot "$MNT"; mkdir -p "$MNT"; mount "$RHEL_PART" "$MNT"
    RHEL_GUI_PKGS=""
    [[ "$INSTALL_GUI" -eq 1 ]] && RHEL_GUI_PKGS="gnome-shell gdm gnome-terminal nautilus xorg-x11-server-Xorg mesa-dri-drivers"
    dnf -y --installroot="$MNT" --releasever=9 --setopt=module_platform_id=platform:el9 --setopt=optional_metadata_types=filelists \\
        --repofrompath=baseos,{S}{RK}/BaseOS/x86_64/os/ \\
        --repofrompath=appstream,{S}{RK}/AppStream/x86_64/os/ \\
        --nogpgcheck install rocky-release basesystem filesystem bash coreutils systemd dnf rpm \\
        kernel kernel-core kernel-modules dracut mdadm xfsprogs e2fsprogs iwlwifi-dvm-firmware iwlwifi-mvm-firmware \\
        NetworkManager NetworkManager-wifi sudo passwd shadow-utils grub2-efi-x64 shim-x64 $RHEL_GUI_PKGS
    mount_chroot "$MNT"; write_base_cfg "$MNT" "$RHEL_UUID" "xfs" "rhel-node"
    echo "$MD_SCAN" > "$MNT/etc/mdadm.conf"
    mkdir -p "$MNT/etc/kernel/postinst.d"
    cat > "$MNT/etc/kernel/postinst.d/99-symlink-latest" <<'HOOK'
#!/bin/sh
ln -sf "/boot/vmlinuz-$1" /boot/vmlinuz-rocky-latest
ln -sf "/boot/initramfs-$1.img" /boot/initramfs-rocky-latest.img
HOOK
    chmod +x "$MNT/etc/kernel/postinst.d/99-symlink-latest"
    chroot "$MNT" /bin/bash -e <<CHROOT_RHEL
ln -sf "/usr/share/zoneinfo/$HOST_TZ" /etc/localtime
systemctl enable NetworkManager mdmonitor
if [[ "$INSTALL_GUI" -eq 1 ]]; then systemctl enable gdm; systemctl set-default graphical.target; fi
KVER=\\$(ls /lib/modules | head -n1)
dracut --force --mdadmconf --add="mdraid" "/boot/initramfs-\\${{KVER}}.img" "\\$KVER"
/etc/kernel/postinst.d/99-symlink-latest "\\$KVER"
echo "root:$TARGET_PASS" | chpasswd
useradd -u 1000 -m -s /bin/bash -G wheel "$TARGET_USER" 2>/dev/null || true
echo "$TARGET_USER:$TARGET_PASS" | chpasswd
echo "%wheel ALL=(ALL:ALL) ALL" > /etc/sudoers.d/wheel
CHROOT_RHEL
    umount_chroot "$MNT"
    touch /mnt/shared_data/.done_rhel
fi
'''
open("/root/master_deploy.sh", "a").write(p3)
print("Phase 3 written.")
PY
sudo python3 - << 'PY'
H = "http" + "://"
S = "https" + "://"
KL = "http." + "kali.org/kali"
KL_KEY = "archive." + "kali.org/archive-keyring.gpg"
UB = "archive." + "://ubuntu.com"
UB_SEC = "security." + "://ubuntu.com"

p4 = f'''
echo "=== [PHASE 4A] Deploying Kali Linux ==="
if [[ ! -f /mnt/shared_data/.done_kali ]]; then
    MNT="/mnt/kali"; umount_chroot "$MNT"; mkdir -p "$MNT"; mount "$KALI_PART" "$MNT"
    curl -fsSL {S}{KL_KEY} -o /usr/share/keyrings/kali-archive-keyring.gpg
    debootstrap --arch=amd64 --keyring=/usr/share/keyrings/kali-archive-keyring.gpg kali-rolling "$MNT" {H}{KL}
    mount_chroot "$MNT"; write_base_cfg "$MNT" "$KALI_UUID" "ext4" "kali-node"
    mkdir -p "$MNT/etc/mdadm"; echo "$MD_SCAN" > "$MNT/etc/mdadm/mdadm.conf"
    echo "deb {H}{KL} kali-rolling main contrib non-free non-free-firmware" > "$MNT/etc/apt/sources.list"
    DEB_FW=""; [[ "$WIFI_MODS" == *"iwlwifi"* ]] && DEB_FW="firmware-iwlwifi"
    [[ "$INSTALL_GUI" -eq 1 ]] && KALI_PKGS="kali-desktop-xfce lightdm kali-linux-default" || KALI_PKGS="kali-linux-headless"
    chroot "$MNT" /bin/bash -e <<CHROOT_KALI
export DEBIAN_FRONTEND=noninteractive
ln -sf "/usr/share/zoneinfo/$HOST_TZ" /etc/localtime
apt-get update && apt-get install -y linux-image-amd64 $DEB_FW mdadm initramfs-tools network-manager wpasupplicant sudo locales $KALI_PKGS
sed -i 's/^# *en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen && locale-gen
update-initramfs -u -k all
systemctl enable NetworkManager; [[ "$INSTALL_GUI" -eq 1 ]] && systemctl enable lightdm
echo "root:$TARGET_PASS" | chpasswd
useradd -u 1000 -m -s /bin/bash -G sudo "$TARGET_USER" 2>/dev/null || true
echo "$TARGET_USER:$TARGET_PASS" | chpasswd
CHROOT_KALI
    umount_chroot "$MNT"
    touch /mnt/shared_data/.done_kali
fi

echo "=== [PHASE 4B] Deploying Ubuntu ($UBUNTU_CODENAME) & Master GRUB ==="
MNT="/mnt/ubuntu"; umount_chroot "$MNT"; mkdir -p "$MNT"; mount "$UBUNTU_PART" "$MNT"
if [[ ! -f /mnt/shared_data/.done_ubuntu ]]; then
    debootstrap --arch=amd64 "$UBUNTU_CODENAME" "$MNT" {H}{UB}
    mount_chroot "$MNT"; write_base_cfg "$MNT" "$UBUNTU_UUID" "ext4" "ubuntu-node"
    mkdir -p "$MNT/etc/mdadm"; echo "$MD_SCAN" > "$MNT/etc/mdadm/mdadm.conf"
    cat > "$MNT/etc/apt/sources.list" <<SOURCES
deb {H}{UB} ${{UBUNTU_CODENAME}} main restricted universe multiverse
deb {H}{UB} ${{UBUNTU_CODENAME}}-updates main restricted universe multiverse
deb {H}{UB_SEC} ${{UBUNTU_CODENAME}}-security main restricted universe multiverse
SOURCES
    [[ "$INSTALL_GUI" -eq 1 ]] && UBUNTU_PKGS="ubuntu-desktop-minimal gdm3" || UBUNTU_PKGS=""
    chroot "$MNT" /bin/bash -e <<CHROOT_UBUNTU
export DEBIAN_FRONTEND=noninteractive
ln -sf "/usr/share/zoneinfo/$HOST_TZ" /etc/localtime
apt-get update && apt-get install -y linux-generic linux-firmware mdadm initramfs-tools network-manager wpasupplicant sudo locales grub-efi-amd64 shim-signed os-prober xfsprogs $UBUNTU_PKGS
sed -i 's/^# *en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen && locale-gen
grep -q "GRUB_DISABLE_OS_PROBER=false" /etc/default/grub || echo "GRUB_DISABLE_OS_PROBER=false" >> /etc/default/grub
update-initramfs -u -k all
grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=MultiLinux-GRUB --recheck
systemctl enable NetworkManager; [[ "$INSTALL_GUI" -eq 1 ]] && systemctl enable gdm3
echo "root:$TARGET_PASS" | chpasswd
useradd -u 1000 -m -s /bin/bash -G sudo "$TARGET_USER" 2>/dev/null || true
echo "$TARGET_USER:$TARGET_PASS" | chpasswd
CHROOT_UBUNTU
    touch /mnt/shared_data/.done_ubuntu
else
    mount_chroot "$MNT"
fi
'''
open("/root/master_deploy.sh", "a").write(p4)
print("Phase 4 written.")
PY
sudo python3 - << 'PY'
p5 = '''
echo "=== [PHASE 5] Finalizing GRUB, Universal First-Boot Script & Credentials ==="
cat > "$MNT/etc/grub.d/40_custom" <<GRUB_CUSTOM
#!/bin/sh
exec tail -n +3 \$0
menuentry "Alpine Linux ($ALPINE_LATEST) [RAID10 $ALPINE_PART]" {
    insmod part_gpt; insmod ext2; insmod mdraid1x
    search --no-floppy --fs-uuid --set=root $ALPINE_UUID
    linux /boot/vmlinuz-lts root=UUID=$ALPINE_UUID modules=sd-mod,usb-storage,ext4,raid10 quiet
    initrd /boot/initramfs-lts
}
menuentry "RHEL / Rocky Linux 9 [RAID10 $RHEL_PART]" {
    insmod part_gpt; insmod xfs; insmod mdraid1x
    search --no-floppy --fs-uuid --set=root $RHEL_UUID
    linux /boot/vmlinuz-rocky-latest root=UUID=$RHEL_UUID ro rd.md.uuid=${MD_UUID}
    initrd /boot/initramfs-rocky-latest.img
}
GRUB_CUSTOM
chmod +x "$MNT/etc/grub.d/40_custom"
chroot "$MNT" update-grub
umount_chroot "$MNT"

cat > /mnt/shared_data/first_boot.sh <<'FIRSTBOOT'
#!/usr/bin/env bash
set -euo pipefail
if [[ $EUID -ne 0 ]]; then exec sudo bash "$0" "$@"; fi

echo "=== [1/4] Verifying RAID 10 Array Health ==="
cat /proc/mdstat

echo -e "\n=== [2/4] Setting Shared Permissions on /data ==="
chown -R 1000:1000 /data
chmod 1777 /data

echo -e "\n=== [3/4] Running Full System Upgrade ==="
if command -v apt-get >/dev/null 2>&1; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update && apt-get full-upgrade -y && apt-get autoremove -y
elif command -v dnf >/dev/null 2>&1; then
    dnf upgrade --refresh -y && dnf autoremove -y
elif command -v apk >/dev/null 2>&1; then
    apk update && apk upgrade --available
fi

echo -e "\n=== [4/4] Set New Permanent Password for admin & root ==="
passwd admin
passwd root

echo -e "\nFirst-boot upgrade complete! Reboot if a new kernel was installed."
FIRSTBOOT
chmod +x /mnt/shared_data/first_boot.sh
chown -R 1000:1000 /mnt/shared_data
chmod 1777 /mnt/shared_data

printf "User: %s (and root)\\nGenerated Password: %s\\nFirst-Boot Script: sudo /data/first_boot.sh\\n" "$TARGET_USER" "$TARGET_PASS" > /mnt/shared_data/DEPLOY_CREDENTIALS.txt
chmod 600 /mnt/shared_data/DEPLOY_CREDENTIALS.txt
rm -f /mnt/shared_data/.deploy_pass
umount /mnt/shared_data

echo "================================================================="
echo "  ALL 4 OSES DEPLOYED & UNIFIED GRUB INSTALLED!"
echo "  User: $TARGET_USER (and root) | Pass: $TARGET_PASS"
echo "  First-Boot Script saved at: /data/first_boot.sh"
echo "  Reboot now, unplug USB, and run: sudo /data/first_boot.sh"
echo "================================================================="
'''
open("/root/master_deploy.sh", "a").write(p5)
print("Phase 5 written. Verifying syntax...")
PY
sudo bash -n /root/master_deploy.sh && sudo chmod +x /root/master_deploy.sh && sudo bash /root/master_deploy.sh
