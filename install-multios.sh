#!/usr/bin/env bash
set -Eeuo pipefail

# ============================================================
# MULTI-OS INSTALLER
# Ubuntu 24.04 + Kali Rolling + Rocky 9 + Alpine Linux
# One physical NVMe drive, GPT, UEFI, no RAID.
# ============================================================

LOG=/var/log/multios-install.log
exec > >(tee -a "$LOG") 2>&1

UBUNTU_SUITE=noble
ROCKY_RELEASE=9
KALI_SUITE=kali-rolling

BASE=/mnt/multios
ESP=$BASE/esp
SHARED=$BASE/shared

die() { echo "ERROR: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null || die "Missing command: $1"; }

[[ $EUID -eq 0 ]] || die "Run with sudo."
[[ -d /sys/firmware/efi ]] || die "Boot Ubuntu Live USB in UEFI mode."

DISK="${1:-}"

[[ -n "$DISK" ]] || die "Usage: sudo bash install-multios.sh /dev/nvme0n1"
[[ -b "$DISK" ]] || die "Invalid disk: $DISK"

DISK=$(readlink -f "$DISK")

[[ "$(lsblk -dn -o TYPE "$DISK")" == disk ]] ||
    die "Target must be a complete physical disk."

[[ "$DISK" != *loop* ]] || die "Loop devices are not supported."

if lsblk -nrpo MOUNTPOINT "$DISK" | grep -q '/'; then
    die "Target disk has mounted partitions. Unmount them first."
fi

SIZE=$(blockdev --getsize64 "$DISK")
GIB=$((SIZE / 1073741824))

[[ "$GIB" -ge 220 ]] ||
    die "At least 220 GiB is required. Detected: ${GIB} GiB."

echo
echo "===================================================="
echo "          MULTI-OS INSTALLATION"
echo "===================================================="
echo "Target disk: $DISK"
echo "Disk size:   ${GIB} GiB"
echo
echo "THIS OPERATION ERASES THE ENTIRE TARGET DISK."
echo

read -r -p "Type ERASE to continue: " CONFIRM
[[ "$CONFIRM" == ERASE ]] || die "Cancelled."

read -rsp "Enter password for admin account: " PASSWORD
echo
[[ ${#PASSWORD} -ge 10 ]] || die "Password must be at least 10 characters."

HASH=$(openssl passwd -6 "$PASSWORD")
unset PASSWORD

echo "Installing host utilities..."

export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get install -y \
    curl wget ca-certificates gnupg \
    debootstrap gdisk parted \
    dosfstools e2fsprogs xfsprogs \
    dnf rpm openssl \
    grub-efi-amd64-bin grub2-common \
    efibootmgr util-linux \
    tar gzip xz-utils

need debootstrap
need dnf
need grub-install

# Determine partition naming convention.

if [[ "$DISK" =~ [0-9]$ ]]; then
    PART="${DISK}p"
else
    PART="${DISK}"
fi

P1="${PART}1"
P2="${PART}2"
P3="${PART}3"
P4="${PART}4"
P5="${PART}5"
P6="${PART}6"
P7="${PART}7"

cleanup() {
    sync
    for m in "$BASE/alpine" "$BASE/rocky" \
             "$BASE/kali" "$BASE/ubuntu" \
             "$SHARED" "$ESP"; do
        umount -R "$m" 2>/dev/null || true
    done
}

trap cleanup EXIT

echo
echo "===================================================="
echo "PHASE 1: PARTITIONING"
echo "===================================================="

swapoff -a || true

for md in /dev/md*; do
    [[ -b "$md" ]] && mdadm --stop "$md" 2>/dev/null || true
done

wipefs -af "$DISK"
sgdisk --zap-all "$DISK"

parted -s "$DISK" mklabel gpt

parted -s "$DISK" mkpart EFI fat32 1MiB 1025MiB
parted -s "$DISK" set 1 esp on

parted -s "$DISK" mkpart SWAP linux-swap 1025MiB 9217MiB

parted -s "$DISK" mkpart ALPINE ext4 9217MiB 29697MiB

parted -s "$DISK" mkpart ROCKY xfs 29697MiB 80897MiB

parted -s "$DISK" mkpart KALI ext4 80897MiB 132097MiB

parted -s "$DISK" mkpart UBUNTU ext4 132097MiB 183297MiB

parted -s "$DISK" mkpart SHARED ext4 183297MiB 100%

partprobe "$DISK"
udevadm settle
sleep 3

echo "Creating filesystems..."

mkfs.fat -F32 -n EFI "$P1"
mkswap -L MULTIOS_SWAP "$P2"

mkfs.ext4 -F -L ALPINE "$P3"
mkfs.xfs -f -L ROCKY "$P4"
mkfs.ext4 -F -L KALI "$P5"
mkfs.ext4 -F -L UBUNTU "$P6"
mkfs.ext4 -F -L SHARED "$P7"

EFI_UUID=$(blkid -s UUID -o value "$P1")
SWAP_UUID=$(blkid -s UUID -o value "$P2")

ALPINE_UUID=$(blkid -s UUID -o value "$P3")
ROCKY_UUID=$(blkid -s UUID -o value "$P4")
KALI_UUID=$(blkid -s UUID -o value "$P5")
UBUNTU_UUID=$(blkid -s UUID -o value "$P6")
SHARED_UUID=$(blkid -s UUID -o value "$P7")

echo "Partitioning completed."

mkdir -p "$ESP" "$SHARED" \
    "$BASE/alpine" "$BASE/rocky" \
    "$BASE/kali" "$BASE/ubuntu"

mount "$P1" "$ESP"
mount "$P7" "$SHARED"

mkdir -p "$SHARED/firstboot"

# ============================================================
# COMMON CONFIGURATION
# ============================================================

configure_common() {
    local ROOT=$1
    local HOST=$2
    local FS=$3

    mkdir -p "$ROOT/etc" "$ROOT/boot/efi" "$ROOT/data"

    cat > "$ROOT/etc/fstab" <<EOF
UUID=$ROOT_UUID / $FS defaults 0 1
UUID=$EFI_UUID /boot/efi vfat umask=0077 0 2
UUID=$SWAP_UUID none swap sw 0 0
UUID=$SHARED_UUID /data ext4 defaults,nofail 0 2
EOF

    echo "$HOST" > "$ROOT/etc/hostname"

    printf '127.0.0.1 localhost\n127.0.1.1 %s\n' "$HOST" \
        > "$ROOT/etc/hosts"

    ln -sf /usr/share/zoneinfo/UTC "$ROOT/etc/localtime"

    mkdir -p "$ROOT/etc"
    cp -L /etc/resolv.conf "$ROOT/etc/resolv.conf"
}

mount_chroot() {
    local ROOT=$1

    mkdir -p "$ROOT/dev" "$ROOT/proc" "$ROOT/sys" "$ROOT/run"

    mount --rbind /dev "$ROOT/dev"
    mount --make-rslave "$ROOT/dev"

    mount -t proc proc "$ROOT/proc"

    mount --rbind /sys "$ROOT/sys"
    mount --make-rslave "$ROOT/sys"

    mount --bind /run "$ROOT/run"
}

unmount_chroot() {
    umount -R "$1" 2>/dev/null || true
}

create_admin_debian() {
    local ROOT=$1

    chroot "$ROOT" useradd -m -s /bin/bash -G sudo admin
    printf 'admin:%s\n' "$HASH" | chroot "$ROOT" chpasswd -e

    chroot "$ROOT" passwd -l root || true

    chroot "$ROOT" systemctl --root=/ enable NetworkManager 2>/dev/null || true
}

# ============================================================
# PHASE 2: UBUNTU
# ============================================================

echo
echo "===================================================="
echo "PHASE 2: INSTALLING UBUNTU 24.04"
echo "===================================================="

U="$BASE/ubuntu"

mount "$P6" "$U"

debootstrap \
    --arch=amd64 \
    "$UBUNTU_SUITE" \
    "$U" \
    https://archive.ubuntu.com/ubuntu/

ROOT_UUID=$UBUNTU_UUID

configure_common "$U" ubuntu-node ext4

cat > "$U/etc/apt/sources.list" <<EOF
deb https://archive.ubuntu.com/ubuntu noble main restricted universe multiverse
deb https://archive.ubuntu.com/ubuntu noble-updates main restricted universe multiverse
deb https://security.ubuntu.com/ubuntu noble-security main restricted universe multiverse
EOF

mount_chroot "$U"

chroot "$U" /bin/bash -e <<'CHROOT'
export DEBIAN_FRONTEND=noninteractive

apt-get update

apt-get install -y \
    linux-generic \
    systemd-sysv \
    initramfs-tools \
    network-manager \
    wpasupplicant \
    sudo \
    locales \
    openssh-server \
    e2fsprogs \
    dosfstools \
    xfsprogs

sed -i 's/^# *en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen
locale-gen

update-initramfs -c -k all
CHROOT

create_admin_debian "$U"

unmount_chroot "$U"
umount "$U"

echo "Ubuntu installation completed."

# ============================================================
# PHASE 3: KALI
# ============================================================

echo
echo "===================================================="
echo "PHASE 3: INSTALLING KALI LINUX"
echo "===================================================="

K="$BASE/kali"

mount "$P5" "$K"

wget -q \
    https://archive.kali.org/archive-keyring.gpg \
    -O /usr/share/keyrings/kali-archive-keyring.gpg

debootstrap \
    --arch=amd64 \
    --keyring=/usr/share/keyrings/kali-archive-keyring.gpg \
    "$KALI_SUITE" \
    "$K" \
    https://http.kali.org/kali

ROOT_UUID=$KALI_UUID

configure_common "$K" kali-node ext4

cat > "$K/etc/apt/sources.list" <<'EOF'
deb https://http.kali.org/kali kali-rolling main contrib non-free non-free-firmware
EOF

mount_chroot "$K"

chroot "$K" /bin/bash -e <<'CHROOT'
export DEBIAN_FRONTEND=noninteractive

apt-get update

apt-get install -y \
    linux-image-amd64 \
    initramfs-tools \
    kali-linux-headless \
    network-manager \
    wpasupplicant \
    firmware-linux \
    sudo \
    locales \
    openssh-server \
    e2fsprogs \
    xfsprogs \
    dosfstools

sed -i 's/^# *en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen
locale-gen

update-initramfs -c -k all
CHROOT

create_admin_debian "$K"

unmount_chroot "$K"
umount "$K"

echo "Kali installation completed."

# ============================================================
# PHASE 4: ROCKY LINUX 9
# ============================================================

echo
echo "===================================================="
echo "PHASE 4: INSTALLING ROCKY LINUX 9"
echo "===================================================="

R="$BASE/rocky"

mount "$P4" "$R"

mkdir -p "$R/etc/yum.repos.d"

cat > "$R/etc/yum.repos.d/rocky.repo" <<'EOF'
[baseos]
name=Rocky Linux 9 BaseOS
baseurl=https://dl.rockylinux.org/pub/rocky/9/BaseOS/x86_64/os/
enabled=1
gpgcheck=1
gpgkey=https://dl.rockylinux.org/pub/rocky/RPM-GPG-KEY-Rocky-9

[appstream]
name=Rocky Linux 9 AppStream
baseurl=https://dl.rockylinux.org/pub/rocky/9/AppStream/x86_64/os/
enabled=1
gpgcheck=1
gpgkey=https://dl.rockylinux.org/pub/rocky/RPM-GPG-KEY-Rocky-9
EOF

dnf -y \
    --installroot="$R" \
    --releasever=9 \
    --setopt=install_weak_deps=False \
    --setopt=tsflags=nodocs \
    --repofrompath=baseos,https://dl.rockylinux.org/pub/rocky/9/BaseOS/x86_64/os/ \
    --repofrompath=appstream,https://dl.rockylinux.org/pub/rocky/9/AppStream/x86_64/os/ \
    --setopt=baseos.gpgcheck=1 \
    --setopt=appstream.gpgcheck=1 \
    install \
    rocky-release \
    filesystem \
    bash \
    coreutils \
    systemd \
    systemd-udev \
    kernel \
    kernel-core \
    kernel-modules \
    dracut \
    dnf \
    NetworkManager \
    NetworkManager-wifi \
    sudo \
    passwd \
    shadow-utils \
    xfsprogs \
    e2fsprogs \
    dosfstools \
    openssh-server

ROOT_UUID=$ROCKY_UUID

configure_common "$R" rocky-node xfs

mount_chroot "$R"

chroot "$R" /bin/bash -e <<'CHROOT'
ln -sf /usr/share/zoneinfo/UTC /etc/localtime

# Permissive initially to avoid missing initial SELinux labels
# preventing the first boot.
sed -i 's/^SELINUX=.*/SELINUX=permissive/' /etc/selinux/config 2>/dev/null || true

systemctl enable NetworkManager
systemctl enable sshd
systemctl enable systemd-networkd 2>/dev/null || true

dracut --force --regenerate-all
CHROOT

chroot "$R" useradd -m -s /bin/bash -G wheel admin
printf 'admin:%s\n' "$HASH" | chroot "$R" chpasswd -e

echo '%wheel ALL=(ALL:ALL) ALL' > "$R/etc/sudoers.d/wheel"
chmod 440 "$R/etc/sudoers.d/wheel"

chroot "$R" passwd -l root || true

unmount_chroot "$R"
umount "$R"

echo "Rocky Linux installation completed."

# ============================================================
# PHASE 5: ALPINE LINUX
# ============================================================

echo
echo "===================================================="
echo "PHASE 5: INSTALLING ALPINE LINUX"
echo "===================================================="

A="$BASE/alpine"

mount "$P3" "$A"

ALPINE_INDEX=$(curl -fsSL \
    https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/x86_64/)

ALPINE_TAR=$(printf '%s\n' "$ALPINE_INDEX" |
    grep -oE 'alpine-minirootfs-[0-9]+\.[0-9]+\.[0-9]+-x86_64\.tar\.gz' |
    sort -Vu | tail -n1)

[[ -n "$ALPINE_TAR" ]] || die "Could not determine Alpine release."

curl -fL \
    "https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/x86_64/$ALPINE_TAR" \
    -o /tmp/alpine-minirootfs.tar.gz

tar -xzf /tmp/alpine-minirootfs.tar.gz -C "$A"

cat > "$A/etc/apk/repositories" <<'EOF'
https://dl-cdn.alpinelinux.org/alpine/latest-stable/main
https://dl-cdn.alpinelinux.org/alpine/latest-stable/community
EOF

ROOT_UUID=$ALPINE_UUID

configure_common "$A" alpine-node ext4

mount_chroot "$A"

chroot "$A" /bin/sh -e <<'CHROOT'
apk update

apk add --no-cache \
    alpine-base \
    linux-lts \
    mkinitfs \
    e2fsprogs \
    dosfstools \
    xfsprogs \
    sudo \
    bash \
    shadow \
    tzdata \
    dhcpcd \
    networkmanager \
    wpa_supplicant \
    openssh

# Configure kernel initialization for NVMe and ext4.
sed -i 's/^features=.*/features="ata base ide scsi usb virtio ext4 nvme kms"/' \
    /etc/mkinitfs/mkinitfs.conf

KVER=$(ls /lib/modules | sort -V | tail -n1)

mkinitfs -o /boot/initramfs-lts "$KVER"

rc-update add devfs sysinit
rc-update add dmesg sysinit
rc-update add mdev sysinit
rc-update add hwdrivers sysinit
rc-update add networking boot
rc-update add dhcpcd default
rc-update add sshd default

# Basic network configuration.
cat > /etc/network/interfaces <<'NETWORK'
auto lo
iface lo inet loopback
NETWORK
CHROOT

chroot "$A" useradd -m -s /bin/bash -G wheel admin
printf 'admin:%s\n' "$HASH" | chroot "$A" chpasswd -e

echo '%wheel ALL=(ALL:ALL) ALL' > "$A/etc/sudoers.d/wheel"
chmod 440 "$A/etc/sudoers.d/wheel"

chroot "$A" passwd -l root || true

unmount_chroot "$A"
umount "$A"

echo "Alpine installation completed."

# ============================================================
# PHASE 6: INSTALL MASTER UEFI GRUB
# ============================================================

echo
echo "===================================================="
echo "PHASE 6: CONFIGURING UEFI GRUB"
echo "===================================================="

# Obtain Rocky kernel filenames.
ROCKY_KERNEL=$(find "$R/boot" -maxdepth 1 \
    -name 'vmlinuz-*' -printf '%f\n' 2>/dev/null |
    sort -V | tail -n1)

# Remount Rocky to inspect its kernel.
mount "$P4" "$R"

ROCKY_KERNEL=$(find "$R/boot" -maxdepth 1 \
    -name 'vmlinuz-*' -printf '%f\n' |
    sort -V | tail -n1)

[[ -n "$ROCKY_KERNEL" ]] || die "Rocky kernel missing."

ROCKY_VERSION=${ROCKY_KERNEL#vmlinuz-}

[[ -f "$R/boot/initramfs-${ROCKY_VERSION}.img" ]] ||
    die "Rocky initramfs missing."

umount "$R"

# Install GRUB to the EFI system partition.
grub-install \
    --target=x86_64-efi \
    --efi-directory="$ESP" \
    --boot-directory="$ESP/boot" \
    --bootloader-id=MultiOS \
    --no-nvram \
    --removable

mkdir -p "$ESP/boot/grub"

cat > "$ESP/boot/grub/grub.cfg" <<EOF
set timeout=15
set default=0

menuentry "Ubuntu 24.04 LTS" {
    insmod part_gpt
    insmod ext2
    search --no-floppy --fs-uuid --set=root $UBUNTU_UUID
    linux /vmlinuz root=UUID=$UBUNTU_UUID ro
    initrd /initrd.img
}

menuentry "Kali Linux Rolling" {
    insmod part_gpt
    insmod ext2
    search --no-floppy --fs-uuid --set=root $KALI_UUID
    linux /vmlinuz root=UUID=$KALI_UUID ro
    initrd /initrd.img
}

menuentry "Rocky Linux 9" {
    insmod part_gpt
    insmod xfs
    search --no-floppy --fs-uuid --set=root $ROCKY_UUID
    linux /boot/$ROCKY_KERNEL root=UUID=$ROCKY_UUID ro
    initrd /boot/initramfs-$ROCKY_VERSION.img
}

menuentry "Alpine Linux" {
    insmod part_gpt
    insmod ext2
    search --no-floppy --fs-uuid --set=root $ALPINE_UUID
    linux /boot/vmlinuz-lts root=UUID=$ALPINE_UUID rw
    initrd /boot/initramfs-lts
}

menuentry "UEFI Firmware Settings" {
    fwsetup
}
EOF

# ============================================================
# PHASE 7: SHARED DATA
# ============================================================

echo
echo "===================================================="
echo "PHASE 7: SHARED STORAGE"
echo "===================================================="

mkdir -p "$SHARED/firstboot"

cat > "$SHARED/firstboot/update.sh" <<'UPDATE'
#!/usr/bin/env bash
set -e

if command -v apt-get >/dev/null; then
    apt-get update
    apt-get full-upgrade -y

elif command -v dnf >/dev/null; then
    dnf upgrade --refresh -y

elif command -v apk >/dev/null; then
    apk update
    apk upgrade --available
fi
UPDATE

chmod +x "$SHARED/firstboot/update.sh"

mkdir -p "$SHARED/documents"

# Shared directory accessible to admin UID 1000.
chown -R 1000:1000 "$SHARED"
chmod 1777 "$SHARED"

# ============================================================
# PHASE 8: FINAL VALIDATION
# ============================================================

echo
echo "===================================================="
echo "PHASE 8: VALIDATING INSTALLATION"
echo "===================================================="

echo "Checking filesystem UUIDs..."

for UUID in \
    "$EFI_UUID" "$ALPINE_UUID" "$ROCKY_UUID" \
    "$KALI_UUID" "$UBUNTU_UUID" "$SHARED_UUID"; do

    blkid -U "$UUID" >/dev/null ||
        die "Missing filesystem: $UUID"

done

echo "Checking kernels..."

for FILE in \
    "$A/boot/vmlinuz-lts" \
    "$K/boot/vmlinuz" \
    "$U/boot/vmlinuz"; do
    :
done

mount "$P3" "$A"
mount "$P4" "$R"
mount "$P5" "$K"
mount "$P6" "$U"

[[ -s "$A/boot/vmlinuz-lts" ]] ||
    die "Alpine kernel missing."

[[ -n "$(find "$R/boot" -name 'vmlinuz-*' -print -quit)" ]] ||
    die "Rocky kernel missing."

[[ -e "$K/vmlinuz" ]] ||
    die "Kali kernel symlink missing."

[[ -e "$U/vmlinuz" ]] ||
    die "Ubuntu kernel symlink missing."

[[ -s "$ESP/boot/grub/grub.cfg" ]] ||
    die "GRUB configuration missing."

grep -q "$ALPINE_UUID" "$ESP/boot/grub/grub.cfg"
grep -q "$ROCKY_UUID" "$ESP/boot/grub/grub.cfg"
grep -q "$KALI_UUID" "$ESP/boot/grub/grub.cfg"
grep -q "$UBUNTU_UUID" "$ESP/boot/grub/grub.cfg"

echo "All four kernel installations verified."
echo "All four GRUB entries verified."

sync

umount "$A"
umount "$R"
umount "$K"
umount "$U"

umount "$ESP"
umount "$SHARED"

trap - EXIT

echo
echo "===================================================="
echo "          INSTALLATION FINISHED"
echo "===================================================="

echo "Ubuntu:       Installed"
echo "Kali:         Installed"
echo "Rocky Linux:  Installed"
echo "Alpine:       Installed"
echo "GRUB:         Configured"
echo "Shared data:  Configured"
echo
echo "EFI bootloader: EFI/BOOT/BOOTX64.EFI"
echo "Shared data:    /data"
echo "Admin user:     admin"
echo
echo "Installation log: $LOG"
echo
echo "Reboot and remove the installation USB."
echo "===================================================="

