#!/usr/bin/env bash

# ============================================================
# MULTI-OS MASTER DEPLOYMENT
# Target: /dev/nvme0n1
# Systems: Alpine, Rocky Linux 9, Kali Linux, Ubuntu
# Boot: UEFI / GRUB
# ============================================================

# ============================================================
# PHASE 0: RELEASE ALL DISKS, SWAP AND RAID MOUNTS
# ============================================================

sudo swapoff /dev/md0p1 2>/dev/null || true
sudo umount /run/media/ubuntu/EFI /dev/md0p* 2>/dev/null || true
sudo mdadm --stop /dev/md0
sudo wipefs -a /dev/nvme0n1p* /dev/nvme0n1

TARGET_DISK="/dev/nvme0n1"
RAID_DEV="/dev/md0"

echo "[$(date)] Starting multi-OS deployment."

# ============================================================
# PHASE 1: ROOT PRIVILEGES
# ============================================================

if [[ "$EUID" -ne 0 ]]; then
    echo "Please run: sudo bash 1master_deploy.sh"
else

# ============================================================
# PHASE 2: VERIFY TARGET DISK
# ============================================================

if [[ ! -b "$TARGET_DISK" ]]; then
    echo "FATAL: Target disk does not exist."
else

echo "Checking mounted partitions..."

# Disable swap on every target-disk partition.
while read -r DEVICE TYPE; do
    if [[ "$TYPE" == "part" ]]; then
        swapoff "$DEVICE" 2>/dev/null || true
    fi
done < <(lsblk -lnpo NAME,TYPE "$TARGET_DISK")

# Unmount every filesystem mounted from the target disk.
while read -r MOUNTPOINT; do
    if [[ -n "$MOUNTPOINT" ]]; then
        umount -lf "$MOUNTPOINT" 2>/dev/null || true
    fi
done < <(lsblk -nrpo MOUNTPOINT "$TARGET_DISK" | grep -v '^$' | sort -r)

# Stop existing RAID arrays.
mdadm --stop --scan 2>/dev/null || true

# Remove stale device mappings.
udevadm settle

echo "Checking that nothing remains mounted..."

if lsblk -nrpo MOUNTPOINT "$TARGET_DISK" | grep -q '[^[:space:]]'; then
    echo "FATAL: Target disk still has mounted partitions."
else

# ============================================================
# PHASE 3: INSTALL DEPLOYMENT TOOLS
# ============================================================

export DEBIAN_FRONTEND=noninteractive

apt-get update

apt-get install -y \
    curl wget ca-certificates gnupg \
    debootstrap gdisk parted \
    dosfstools e2fsprogs xfsprogs \
    mdadm grub-efi-amd64 \
    efibootmgr openssl \
    util-linux rsync \
    arch-install-scripts

# ============================================================
# PHASE 4: CLEAN TARGET DISK
# ============================================================

echo "Cleaning target disk..."

wipefs -af "$TARGET_DISK"
sgdisk --zap-all "$TARGET_DISK"

partprobe "$TARGET_DISK"
udevadm settle

# ============================================================
# PHASE 5: CREATE GPT PARTITION TABLE
# ============================================================

echo "Creating GPT partition layout..."

parted -s "$TARGET_DISK" mklabel gpt

# EFI
parted -s "$TARGET_DISK" mkpart EFI fat32 1MiB 1025MiB
parted -s "$TARGET_DISK" set 1 esp on

# Alpine
parted -s "$TARGET_DISK" mkpart ALPINE ext4 1025MiB 17409MiB

# Rocky Linux
parted -s "$TARGET_DISK" mkpart ROCKY xfs 17409MiB 68609MiB

# Kali Linux
parted -s "$TARGET_DISK" mkpart KALI ext4 68609MiB 119809MiB

# Ubuntu
parted -s "$TARGET_DISK" mkpart UBUNTU ext4 119809MiB 171009MiB

# Shared data
parted -s "$TARGET_DISK" mkpart SHARED ext4 171009MiB 100%

partprobe "$TARGET_DISK"
udevadm settle
sleep 3

# ============================================================
# PHASE 6: IDENTIFY PARTITIONS
# ============================================================

if [[ "$TARGET_DISK" == *nvme* ]]; then
    EFI_PART="${TARGET_DISK}p1"
    ALPINE_PART="${TARGET_DISK}p2"
    ROCKY_PART="${TARGET_DISK}p3"
    KALI_PART="${TARGET_DISK}p4"
    UBUNTU_PART="${TARGET_DISK}p5"
    DATA_PART="${TARGET_DISK}p6"
else
    EFI_PART="${TARGET_DISK}1"
    ALPINE_PART="${TARGET_DISK}2"
    ROCKY_PART="${TARGET_DISK}3"
    KALI_PART="${TARGET_DISK}4"
    UBUNTU_PART="${TARGET_DISK}5"
    DATA_PART="${TARGET_DISK}6"
fi

# ============================================================
# PHASE 7: FORMAT PARTITIONS
# ============================================================

echo "Formatting partitions..."

mkfs.fat -F32 -n EFI "$EFI_PART"
mkfs.ext4 -F -L ALPINE "$ALPINE_PART"
mkfs.xfs -f -L ROCKY "$ROCKY_PART"
mkfs.ext4 -F -L KALI "$KALI_PART"
mkfs.ext4 -F -L UBUNTU "$UBUNTU_PART"
mkfs.ext4 -F -L SHARED "$DATA_PART"

# ============================================================
# PHASE 8: CREATE MOUNT POINTS
# ============================================================

mkdir -p /mnt/alpine
mkdir -p /mnt/rocky
mkdir -p /mnt/kali
mkdir -p /mnt/ubuntu
mkdir -p /mnt/shared_data

mount "$DATA_PART" /mnt/shared_data

# ============================================================
# PHASE 9: GENERATE COMMON CREDENTIALS
# ============================================================

TARGET_USER="admin"

if [[ ! -f /mnt/shared_data/.deploy_pass ]]; then
    openssl rand -base64 18 > /mnt/shared_data/.deploy_pass
    chmod 600 /mnt/shared_data/.deploy_pass
fi

TARGET_PASS=$(cat /mnt/shared_data/.deploy_pass)

# ============================================================
# PHASE 10: DOWNLOAD AND INSTALL ALPINE LINUX
# ============================================================

echo "Installing Alpine Linux..."

ALPINE_BASE="https://dl-cdn.alpinelinux.org/alpine"
ALPINE_VERSION=$(curl -fsSL "$ALPINE_BASE/latest-stable/releases/x86_64/" |
    grep -oE 'alpine-minirootfs-[0-9]+\.[0-9]+\.[0-9]+-x86_64.tar.gz' |
    sort -V | tail -n1)

if [[ -z "$ALPINE_VERSION" ]]; then
    echo "FATAL: Could not discover Alpine release."
else

ALPINE_BRANCH="v$(echo "$ALPINE_VERSION" | grep -oE '[0-9]+\.[0-9]+' | head -n1)"

curl -fL "$ALPINE_BASE/$ALPINE_BRANCH/releases/x86_64/$ALPINE_VERSION" \
    -o /tmp/alpine-rootfs.tar.gz

mount "$ALPINE_PART" /mnt/alpine

tar -xzf /tmp/alpine-rootfs.tar.gz -C /mnt/alpine

printf '%s\n' \
    "$ALPINE_BASE/$ALPINE_BRANCH/main" \
    "$ALPINE_BASE/$ALPINE_BRANCH/community" \
    > /mnt/alpine/etc/apk/repositories

mkdir -p /mnt/alpine/boot/efi
mount "$EFI_PART" /mnt/alpine/boot/efi

cp /etc/resolv.conf /mnt/alpine/etc/resolv.conf

chroot /mnt/alpine /bin/sh -c "
apk update
apk add alpine-base linux-lts mkinitfs mdadm e2fsprogs sudo bash shadow
"

echo "root:$TARGET_PASS" | chroot /mnt/alpine chpasswd

umount -R /mnt/alpine
fi

# ============================================================
# PHASE 11: INSTALL ROCKY LINUX 9
# ============================================================

echo "Installing Rocky Linux 9..."

mkdir -p /mnt/rocky

dnf -y \
    --installroot=/mnt/rocky \
    --releasever=9 \
    --repofrompath=baseos,https://dl.rockylinux.org/pub/rocky/9/BaseOS/x86_64/os/ \
    --repofrompath=appstream,https://dl.rockylinux.org/pub/rocky/9/AppStream/x86_64/os/ \
    install \
    rocky-release \
    filesystem \
    bash \
    coreutils \
    systemd \
    kernel \
    kernel-core \
    kernel-modules \
    dracut \
    NetworkManager \
    sudo \
    passwd \
    grub2-efi-x64 \
    shim-x64 \
    xfsprogs \
    e2fsprogs

mkdir -p /mnt/rocky/boot/efi
mount "$EFI_PART" /mnt/rocky/boot/efi

cp /etc/resolv.conf /mnt/rocky/etc/resolv.conf

cat > /mnt/rocky/etc/fstab <<EOF
LABEL=ROCKY / xfs defaults 0 1
LABEL=EFI /boot/efi vfat umask=0077 0 2
LABEL=SHARED /data ext4 defaults,nofail 0 2
EOF

echo rocky-node > /mnt/rocky/etc/hostname

chroot /mnt/rocky /bin/bash -c "
systemctl enable NetworkManager
"

echo "root:$TARGET_PASS" | chroot /mnt/rocky chpasswd

umount -R /mnt/rocky

# ============================================================
# PHASE 12: INSTALL KALI LINUX
# ============================================================

echo "Installing Kali Linux..."

curl -fsSL https://archive.kali.org/archive-keyring.gpg \
    -o /usr/share/keyrings/kali-archive-keyring.gpg

debootstrap \
    --arch=amd64 \
    --keyring=/usr/share/keyrings/kali-archive-keyring.gpg \
    kali-rolling \
    /mnt/kali \
    http://http.kali.org/kali

mkdir -p /mnt/kali/boot/efi
mount "$EFI_PART" /mnt/kali/boot/efi

cp /etc/resolv.conf /mnt/kali/etc/resolv.conf

cat > /mnt/kali/etc/apt/sources.list <<EOF
deb http://http.kali.org/kali kali-rolling main contrib non-free non-free-firmware
EOF

cat > /mnt/kali/etc/fstab <<EOF
LABEL=KALI / ext4 defaults 0 1
LABEL=EFI /boot/efi vfat umask=0077 0 2
LABEL=SHARED /data ext4 defaults,nofail 0 2
EOF

echo kali-node > /mnt/kali/etc/hostname

chroot /mnt/kali /bin/bash -c "
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y linux-image-amd64 grub-efi-amd64 \
    initramfs-tools network-manager sudo locales
"

echo "root:$TARGET_PASS" | chroot /mnt/kali chpasswd

umount -R /mnt/kali

# ============================================================
# PHASE 13: INSTALL UBUNTU
# ============================================================

echo "Installing Ubuntu..."

. /etc/os-release
UBUNTU_CODENAME="${VERSION_CODENAME:-noble}"

debootstrap \
    --arch=amd64 \
    "$UBUNTU_CODENAME" \
    /mnt/ubuntu \
    http://archive.ubuntu.com/ubuntu/

mkdir -p /mnt/ubuntu/boot/efi
mount "$EFI_PART" /mnt/ubuntu/boot/efi

cp /etc/resolv.conf /mnt/ubuntu/etc/resolv.conf

cat > /mnt/ubuntu/etc/apt/sources.list <<EOF
deb http://archive.ubuntu.com/ubuntu $UBUNTU_CODENAME main restricted universe multiverse
deb http://archive.ubuntu.com/ubuntu $UBUNTU_CODENAME-updates main restricted universe multiverse
deb http://security.ubuntu.com/ubuntu $UBUNTU_CODENAME-security main restricted universe multiverse
EOF

cat > /mnt/ubuntu/etc/fstab <<EOF
LABEL=UBUNTU / ext4 defaults 0 1
LABEL=EFI /boot/efi vfat umask=0077 0 2
LABEL=SHARED /data ext4 defaults,nofail 0 2
EOF

echo ubuntu-node > /mnt/ubuntu/etc/hostname

chroot /mnt/ubuntu /bin/bash -c "
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y linux-generic linux-firmware \
    grub-efi-amd64 shim-signed os-prober \
    initramfs-tools network-manager sudo
"

echo "root:$TARGET_PASS" | chroot /mnt/ubuntu chpasswd

# ============================================================
# PHASE 14: CREATE ADMINISTRATOR ACCOUNTS
# ============================================================

for OS in alpine rocky kali ubuntu; do

    if [[ -d "/mnt/$OS" ]]; then
        chroot "/mnt/$OS" /bin/bash -c "
        id admin >/dev/null 2>&1 || useradd -m -s /bin/bash admin
        echo 'admin:$TARGET_PASS' | chpasswd
        "
    fi

done

# ============================================================
# PHASE 15: CONFIGURE UBUNTU MASTER GRUB
# ============================================================

mkdir -p /mnt/ubuntu/etc/grub.d

cat > /mnt/ubuntu/etc/grub.d/40_custom <<EOF
#!/bin/sh
exec tail -n +3 \$0

menuentry 'Alpine Linux' {
    search --no-floppy --label ALPINE --set=root
    linux /boot/vmlinuz-lts root=LABEL=ALPINE rootfstype=ext4 modules=ext4 quiet
    initrd /boot/initramfs-lts
}

menuentry 'Rocky Linux 9' {
    search --no-floppy --label ROCKY --set=root
    linux /boot/vmlinuz-5.14.0 root=LABEL=ROCKY ro
    initrd /boot/initramfs-5.14.0.img
}

menuentry 'Kali Linux' {
    search --no-floppy --label KALI --set=root
    linux /boot/vmlinuz root=LABEL=KALI ro
    initrd /boot/initrd.img
}

menuentry 'Ubuntu Linux' {
    search --no-floppy --label UBUNTU --set=root
    linux /boot/vmlinuz root=LABEL=UBUNTU ro
    initrd /boot/initrd.img
}
EOF

chmod +x /mnt/ubuntu/etc/grub.d/40_custom

# ============================================================
# PHASE 16: CONFIGURE BOOTLOADER
# ============================================================

chroot /mnt/ubuntu /bin/bash -c "
grep -q '^GRUB_DISABLE_OS_PROBER=false' /etc/default/grub ||
echo 'GRUB_DISABLE_OS_PROBER=false' >> /etc/default/grub

update-initramfs -u -k all

grub-install \
    --target=x86_64-efi \
    --efi-directory=/boot/efi \
    --bootloader-id=MULTIOS \
    --recheck

update-grub
"

# ============================================================
# PHASE 17: CREATE FIRST-BOOT SCRIPT
# ============================================================

cat > /mnt/shared_data/first_boot.sh <<'FIRSTBOOT'
#!/usr/bin/env bash

echo "Checking filesystems..."
lsblk -f

echo "Checking boot configuration..."
cat /proc/cmdline

echo "Checking network..."
ip address

echo "First boot verification complete."
FIRSTBOOT

chmod +x /mnt/shared_data/first_boot.sh

# ============================================================
# PHASE 18: SAVE CREDENTIALS
# ============================================================

cat > /mnt/shared_data/DEPLOY_CREDENTIALS.txt <<EOF
MULTI-OS DEPLOYMENT

Administrator: admin
Password: $TARGET_PASS

Installed operating systems:
1. Alpine Linux
2. Rocky Linux 9
3. Kali Linux
4. Ubuntu Linux

Shared data: /data

First boot:
sudo /data/first_boot.sh
EOF

chmod 600 /mnt/shared_data/DEPLOY_CREDENTIALS.txt

# ============================================================
# PHASE 19: CLEAN UP MOUNTS
# ============================================================

sync

umount -R /mnt/ubuntu 2>/dev/null || true
umount -R /mnt/kali 2>/dev/null || true
umount -R /mnt/alpine 2>/dev/null || true
umount -R /mnt/rocky 2>/dev/null || true
umount /mnt/shared_data 2>/dev/null || true

# ============================================================
# PHASE 20: FINAL STATUS
# ============================================================

echo
echo "============================================================"
echo "MULTI-OS DEPLOYMENT SCRIPT FINISHED"
echo "============================================================"
echo
echo "Target disk: $TARGET_DISK"
echo "EFI:         $EFI_PART"
echo "Alpine:      $ALPINE_PART"
echo "Rocky:       $ROCKY_PART"
echo "Kali:        $KALI_PART"
echo "Ubuntu:      $UBUNTU_PART"
echo "Shared:      $DATA_PART"
echo
echo "Credentials: /data/DEPLOY_CREDENTIALS.txt"
echo
echo "IMPORTANT: Verify all four kernel and initramfs files"
echo "and correct the GRUB entries before rebooting."
echo "============================================================"

fi
fi
fi

