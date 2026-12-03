#!/usr/bin/env bash

# ============================================================
# FOUR-OS MASTER DEPLOYMENT
# PHASE 0: HARDWARE DISCOVERY
#
# Single master script.
# Read-only.
# No formatting.
# No partition deletion.
# No RAID modifications.
#
# Restrictions: no set, exit, exec.
# ============================================================

REPORT="/tmp/master_deploy_report.txt"
TARGET_DISK="/dev/nvme0n1"

# ------------------------------------------------------------
# PHASE 0.1: ROOT CHECK
# ------------------------------------------------------------

if [[ "$EUID" -ne 0 ]]; then

    echo "ERROR: Administrator privileges required."
    echo "Run: sudo bash master_deploy.sh"

else

    # --------------------------------------------------------
    # PHASE 0.2: REPORT INITIALIZATION
    # --------------------------------------------------------

    if [[ -e "$REPORT" ]]; then
        REPORT="/tmp/master_deploy_report_$(date +%Y%m%d_%H%M%S).txt"
    fi

    touch "$REPORT"
    chmod 600 "$REPORT"

    # --------------------------------------------------------
    # PHASE 0.3: DIAGNOSTIC FUNCTION
    # --------------------------------------------------------

    run() {

        local DESCRIPTION="$1"
        shift

        echo
        echo "================================================"
        echo "$DESCRIPTION"
        echo "================================================"

        if command -v "$1" >/dev/null 2>&1; then

            "$@"
            RESULT=$?

            if [[ "$RESULT" -ne 0 ]]; then
                echo "WARNING: Command failed: $DESCRIPTION"
                echo "Return code: $RESULT"
            fi

        else

            echo "UNAVAILABLE: $1"

        fi

        return 0
    }

    # --------------------------------------------------------
    # PHASE 0.4: HARDWARE DISCOVERY
    # --------------------------------------------------------

    main() {

        echo "FOUR-OS MASTER DEPLOYMENT"
        echo "PHASE 0: HARDWARE DISCOVERY"
        echo "MODE: READ ONLY"

        # ----------------------------------------------------
        # OPERATING SYSTEM
        # ----------------------------------------------------

        run "OPERATING SYSTEM" cat /etc/os-release
        run "KERNEL" uname -a
        run "ARCHITECTURE" uname -m
        run "KERNEL PARAMETERS" cat /proc/cmdline

        # ----------------------------------------------------
        # STORAGE
        # ----------------------------------------------------

        run "BLOCK DEVICES" \
            lsblk -o NAME,PATH,SIZE,TYPE,MODEL,SERIAL,TRAN,FSTYPE,LABEL,UUID,MOUNTPOINTS

        run "PHYSICAL DISKS" \
            lsblk -d -o NAME,SIZE,MODEL,SERIAL,TRAN,RO,RM

        run "FILESYSTEMS" blkid

        run "MOUNT INFORMATION" findmnt

        run "FILESYSTEM CAPACITY" df -hT

        # ----------------------------------------------------
        # TARGET SSD
        # ----------------------------------------------------

        echo
        echo "TARGET SSD: $TARGET_DISK"

        if [[ -b "$TARGET_DISK" ]]; then

            run "SSD CAPACITY" \
                blockdev --getsize64 "$TARGET_DISK"

            run "PARTITION TABLE" \
                fdisk -l "$TARGET_DISK"

            run "GPT INFORMATION" \
                sgdisk -p "$TARGET_DISK"

            run "PARTITION DETAILS" \
                parted -s "$TARGET_DISK" unit MiB print

            run "SSD ATTRIBUTES" \
                udevadm info --query=property --name="$TARGET_DISK"

        else

            echo "ERROR: Target SSD not found."

        fi

        # ----------------------------------------------------
        # RAID
        # ----------------------------------------------------

        run "ACTIVE RAID ARRAYS" cat /proc/mdstat

        run "RAID CONFIGURATION" mdadm --detail --scan

        run "RAID MEMBER INFORMATION" mdadm --examine --scan

        for DEVICE in /dev/md[0-9]*; do

            if [[ -b "$DEVICE" ]]; then

                run "RAID DETAILS: $DEVICE" \
                    mdadm --detail "$DEVICE"

            fi

        done

        # ----------------------------------------------------
        # UEFI
        # ----------------------------------------------------

        if [[ -d /sys/firmware/efi ]]; then

            echo "UEFI: AVAILABLE"

            run "UEFI BOOT ENTRIES" efibootmgr -v

        else

            echo "UEFI: NOT DETECTED"

        fi

        run "SECURE BOOT" mokutil --sb-state

        # ----------------------------------------------------
        # CPU
        # ----------------------------------------------------

        run "CPU INFORMATION" lscpu

        # ----------------------------------------------------
        # MEMORY
        # ----------------------------------------------------

        run "MEMORY" free -h

        run "MEMORY DETAILS" cat /proc/meminfo

        run "ACTIVE SWAP" swapon --show

        run "MEMORY HARDWARE" dmidecode --type memory

        # ----------------------------------------------------
        # GRAPHICS
        # ----------------------------------------------------

        run "PCI HARDWARE AND DRIVERS" lspci -nnk

        run "LOADED MODULES" lsmod

        echo "DISPLAY=${DISPLAY:-unavailable}"
        echo "WAYLAND=${WAYLAND_DISPLAY:-unavailable}"
        echo "SESSION=${XDG_SESSION_TYPE:-unavailable}"

        # ----------------------------------------------------
        # NETWORK
        # ----------------------------------------------------

        run "USB HARDWARE" lsusb

        run "NETWORK INTERFACES" ip -brief address

        run "NETWORK LINKS" ip -brief link

        run "WIRELESS INTERFACES" iw dev

        run "WIRELESS BLOCK STATUS" rfkill list

        run "NETWORK MANAGER" nmcli device status

        # ----------------------------------------------------
        # SSD HEALTH
        # ----------------------------------------------------

        run "NVME DEVICES" nvme list

        for CONTROLLER in /dev/nvme[0-9]; do

            if [[ -c "$CONTROLLER" ]]; then

                run "NVME HEALTH: $CONTROLLER" \
                    nvme smart-log "$CONTROLLER"

            fi

        done

        if [[ -b "$TARGET_DISK" ]]; then

            run "SMART INFORMATION" \
                smartctl -a "$TARGET_DISK"

        fi

        # ----------------------------------------------------
        # BOOTLOADER
        # ----------------------------------------------------

        run "GRUB VERSION" grub-install --version

        run "GRUB PROBE" grub-probe --version

        run "BOOT FILES" \
            find /boot -maxdepth 3 -type f

        run "EFI FILES" \
            find /boot/efi -maxdepth 3 -type f

        # ----------------------------------------------------
        # INSTALLATION UTILITIES
        # ----------------------------------------------------

        for TOOL in \
            apt-get \
            debootstrap \
            dnf \
            rpm \
            curl \
            wget \
            parted \
            sgdisk \
            mkfs.fat \
            mkfs.ext4 \
            mkfs.xfs \
            mkswap \
            mdadm \
            grub-install \
            efibootmgr \
            nvme \
            smartctl \
            chroot
        do

            if command -v "$TOOL" >/dev/null 2>&1; then

                echo "AVAILABLE: $TOOL"

            else

                echo "MISSING: $TOOL"

            fi

        done

        # ----------------------------------------------------
        # SYSTEM ENVIRONMENT
        # ----------------------------------------------------

        run "TIMEZONE" timedatectl

        run "CURRENT TIME" date

        run "LIVE MEDIA" findmnt /cdrom

        run "ROOT CAPACITY" df -h /

        # ----------------------------------------------------
        # STORAGE PERCENTAGES
        # ----------------------------------------------------

        if [[ -b "$TARGET_DISK" ]]; then

            DISK_BYTES=$(blockdev --getsize64 "$TARGET_DISK")

            echo
            echo "SSD PERCENTAGE CALCULATIONS"

            for PERCENT in 1 5 10 15 20 25 30 40 50; do

                awk -v size="$DISK_BYTES" \
                    -v percent="$PERCENT" \
                    'BEGIN {
                        printf "%2d%% = %.2f GiB\n",
                        percent,
                        size * percent / 100 / 1073741824
                    }'

            done

        fi

        echo
        echo "PHASE 0 DISCOVERY COMPLETE."

    }

    # --------------------------------------------------------
    # PHASE 0.5: EXECUTION AND REPORT
    # --------------------------------------------------------

    main 2>&1 | tee "$REPORT"

    MAIN_STATUS=${PIPESTATUS[0]}

    # --------------------------------------------------------
    # PHASE 0.6: TEST LOOP
    # --------------------------------------------------------

    echo
    echo "========== PHASE 0 TEST LOOP =========="

    FAILURES=0

    if [[ -s "$REPORT" ]]; then
        echo "PASS: Report exists."
    else
        echo "FAIL: Report missing."
        FAILURES=$((FAILURES + 1))
    fi

    if [[ -b "$TARGET_DISK" ]]; then
        echo "PASS: Target SSD exists."
    else
        echo "FAIL: Target SSD missing."
        FAILURES=$((FAILURES + 1))
    fi

    if command -v lsblk >/dev/null 2>&1; then
        echo "PASS: Storage discovery available."
    else
        echo "FAIL: lsblk unavailable."
        FAILURES=$((FAILURES + 1))
    fi

    if [[ -d /sys/firmware/efi ]]; then
        echo "PASS: UEFI boot detected."
    else
        echo "WARNING: UEFI boot not detected."
    fi

    if [[ "$MAIN_STATUS" -eq 0 ]]; then
        echo "PASS: Discovery execution."
    else
        echo "FAIL: Discovery execution."
        FAILURES=$((FAILURES + 1))
    fi

    # --------------------------------------------------------
    # PHASE 0.7: FINAL RESULT
    # --------------------------------------------------------

    echo
    echo "=========================================="

    echo "REPORT: $REPORT"

    if [[ "$FAILURES" -eq 0 ]]; then

        echo "PHASE 0: PASSED"

    else

        echo "PHASE 0: FAILED"
        echo "FAILURES: $FAILURES"

    fi

    echo
    echo "NO PARTITIONS MODIFIED."
    echo "NO FILESYSTEMS FORMATTED."
    echo "NO RAID ARRAYS MODIFIED."

    echo "=========================================="

fi

