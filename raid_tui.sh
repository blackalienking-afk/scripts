sudo mkdir -p /data && (mountpoint -q /data || sudo mount -L SHARED_DATA /data 2>/dev/null || true)
sudo tee /data/raid_tui.sh >/dev/null <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -ne 0 ]]; then exec sudo bash "$0" "$@"; fi

# Ensure whiptail (newt) is installed on whichever OS we booted into
if ! command -v whiptail >/dev/null 2>&1; then
    if command -v apt-get >/dev/null 2>&1; then apt-get update -qq && apt-get install -y -qq whiptail
    elif command -v dnf >/dev/null 2>&1; then dnf install -y -q newt
    elif command -v apk >/dev/null 2>&1; then apk add --no-cache newt
    fi
fi

OS_NAME=$(grep '^PRETTY_NAME=' /etc/os-release | cut -d= -f2 | tr -d '"')

while true; do
    CHOICE=$(whiptail --title "RAID 10 Multi-OS Control Center ($OS_NAME)" \
        --menu "Use Arrow Keys + Enter to select an action:" 20 74 9 \
        "1" "Check RAID 10 Array Health & Disk Usage (/dev/md0)" \
        "2" "Run Full System Upgrade & Cleanup (Current OS)" \
        "3" "Switch Current OS to Full Desktop GUI Mode (Graphical)" \
        "4" "Switch Current OS to Headless Server CLI Mode (Multi-User)" \
        "5" "Fix Shared /data Permissions Across All 4 OSes (UID 1000)" \
        "6" "Configure Wi-Fi Connection (Interactive TUI)" \
        "7" "View Saved Deployment Credentials (/data/DEPLOY_CREDENTIALS.txt)" \
        "8" "Update Master GRUB Boot Menu (Ubuntu Only)" \
        "9" "Reboot System" \
        3>&1 1>&2 2>&3) || break

    case "$CHOICE" in
        "1")
            INFO=$(printf "=== RAID 10 STATUS ===\n%s\n\n=== STORAGE USAGE ===\n%s" \
                "$(cat /proc/mdstat)" "$(df -h / /boot/efi /data 2>/dev/null)")
            whiptail --title "RAID 10 & Storage Health" --msgbox "$INFO" 22 78
            ;;
        "2")
            clear
            echo "=== Running Full System Upgrade on $OS_NAME ==="
            if command -v apt-get >/dev/null 2>&1; then
                apt-get update && apt-get full-upgrade -y && apt-get autoremove -y
            elif command -v dnf >/dev/null 2>&1; then
                dnf upgrade --refresh -y && dnf autoremove -y
            elif command -v apk >/dev/null 2>&1; then
                apk update && apk upgrade --available
            fi
            read -rp "Upgrade complete. Press Enter to return to TUI..."
            ;;
        "3")
            if command -v systemctl >/dev/null 2>&1; then
                systemctl set-default graphical.target
                whiptail --title "GUI Mode Enabled" --msgbox "Default boot target set to GRAPHICAL (Desktop GUI).\nReboot to start the desktop environment." 10 60
            else
                whiptail --title "Notice" --msgbox "Alpine Linux is configured as minimal CLI." 8 50
            fi
            ;;
        "4")
            if command -v systemctl >/dev/null 2>&1; then
                systemctl set-default multi-user.target
                whiptail --title "CLI Mode Enabled" --msgbox "Default boot target set to MULTI-USER (Headless CLI).\nReboot to boot directly into terminal mode." 10 60
            else
                whiptail --title "Notice" --msgbox "Alpine Linux is already running in CLI mode." 8 50
            fi
            ;;
        "5")
            chown -R 1000:1000 /data
            chmod 1777 /data
            whiptail --title "Permissions Updated" --msgbox "/data ownership set to UID 1000:1000 with sticky read/write (1777) for all 4 OSes." 10 65
            ;;
        "6")
            if command -v nmtui >/dev/null 2>&1; then
                nmtui
            elif command -v wpa_passphrase >/dev/null 2>&1; then
                SSID=$(whiptail --inputbox "Enter Wi-Fi SSID:" 8 50 3>&1 1>&2 2>&3) || continue
                PSK=$(whiptail --passwordbox "Enter Wi-Fi Password:" 8 50 3>&1 1>&2 2>&3) || continue
                wpa_passphrase "$SSID" "$PSK" > /etc/wpa_supplicant/wpa_supplicant.conf
                rc-service wpa_supplicant restart 2>/dev/null || true
                whiptail --title "Wi-Fi Configured" --msgbox "Saved Wi-Fi credentials for $SSID." 8 50
            fi
            ;;
        "7")
            CREDS=$(cat /data/DEPLOY_CREDENTIALS.txt 2>/dev/null || echo "No credentials file found at /data/DEPLOY_CREDENTIALS.txt")
            whiptail --title "Deployment Credentials" --msgbox "$CREDS" 12 65
            ;;
        "8")
            if command -v update-grub >/dev/null 2>&1; then
                clear && update-grub && read -rp "GRUB updated. Press Enter to return..."
            else
                whiptail --title "Not Ubuntu" --msgbox "Master GRUB is managed from Ubuntu. Boot into Ubuntu to run update-grub." 9 60
            fi
            ;;
        "9")
            if whiptail --title "Confirm Reboot" --yesno "Reboot the laptop now?" 8 40; then
                reboot
            fi
            ;;
    esac
done
EOF
sudo chmod +x raid_tui.sh
