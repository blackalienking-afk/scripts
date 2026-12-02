#!/usr/bin/env bash

# ============================================================
# LINUX ULTIMATE TASK SELECTOR
# Version: 3.0
# Interface: Dialog / Whiptail
# Supported: Debian, Ubuntu, Mint, Pop!_OS, Fedora, RHEL,
#            Rocky, AlmaLinux, CentOS, Arch, Manjaro,
#            EndeavourOS, openSUSE, SLES, Alpine
# ============================================================

VERSION="3.0"
LOG="/var/log/linux-ultimate-setup.log"

GREEN='\033[0;32m'
BLUE='\033[0;34m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

PM=""
DISTRO=""
PRETTY_NAME=""
UI=""
PKGS=()

TMP_DIR=$(mktemp -d)
UI_OUT="$TMP_DIR/ui.out"
CMD_OUT="$TMP_DIR/command.out"

# ============================================================
# LOGGING
# ============================================================

log() {
    echo "[+] $1" | tee -a "$LOG"
}

info() {
    echo -e "${BLUE}[*] $1${NC}"
}

warn() {
    echo -e "${YELLOW}[!] $1${NC}"
    echo "[!] $1" >> "$LOG"
}

error() {
    echo -e "${RED}[-] $1${NC}"
    echo "[-] $1" >> "$LOG"
}

run_logged() {
    echo
    echo "COMMAND: $*" | tee -a "$LOG"
    echo "----------------------------------------"

    "$@" > "$CMD_OUT" 2>&1
    RC=$?

    cat "$CMD_OUT"
    cat "$CMD_OUT" >> "$LOG"

    if [[ $RC -eq 0 ]]; then
        log "Command completed successfully."
    else
        error "Command failed with exit code $RC"
    fi

    return "$RC"
}

# ============================================================
# ROOT CHECK
# ============================================================

if [[ "$EUID" -ne 0 ]]; then
    echo "Run this script as root:"
    echo "sudo bash linux-ultimate.sh"
    exit 1
fi

if [[ ! -r /etc/os-release ]]; then
    echo "Cannot identify Linux distribution."
    exit 1
fi

touch "$LOG"

source /etc/os-release

DISTRO="${ID,,}"
PRETTY_NAME="${PRETTY_NAME:-$DISTRO}"

log "=========================================="
log "LINUX ULTIMATE TASK SELECTOR v$VERSION"
log "Distribution: $PRETTY_NAME"
log "=========================================="

# ============================================================
# DISTRIBUTION DETECTION
# ============================================================

detect_package_manager() {

    case "$DISTRO" in

        ubuntu|debian|linuxmint|pop|elementary|zorin)
            PM="apt"
            ;;

        fedora|rhel|rocky|almalinux|centos|ol)
            PM="dnf"
            ;;

        arch|manjaro|endeavouros)
            PM="pacman"
            ;;

        opensuse*|sles)
            PM="zypper"
            ;;

        alpine)
            PM="apk"
            ;;

        *)
            case " ${ID_LIKE:-} " in
                *debian*|*ubuntu*)
                    PM="apt"
                    ;;
                *fedora*|*rhel*)
                    PM="dnf"
                    ;;
                *arch*)
                    PM="pacman"
                    ;;
                *suse*)
                    PM="zypper"
                    ;;
                *)
                    error "Unsupported distribution: $DISTRO"
                    exit 1
                    ;;
            esac
            ;;
    esac

    log "Package manager: $PM"
}

detect_package_manager

# ============================================================
# INSTALL DIALOG IF NECESSARY
# ============================================================

install_dialog() {

    if command -v dialog >/dev/null 2>&1; then
        UI="dialog"
        return 0
    fi

    if command -v whiptail >/dev/null 2>&1; then
        UI="whiptail"
        return 0
    fi

    echo "Installing Dialog terminal interface..."

    case "$PM" in
        apt)
            run_logged apt-get update
            run_logged apt-get install -y dialog
            ;;
        dnf)
            run_logged dnf install -y dialog
            ;;
        pacman)
            run_logged pacman -S --needed --noconfirm dialog
            ;;
        zypper)
            run_logged zypper --non-interactive install dialog
            ;;
        apk)
            run_logged apk add dialog
            ;;
    esac

    if command -v dialog >/dev/null 2>&1; then
        UI="dialog"
        return 0
    fi

    if command -v whiptail >/dev/null 2>&1; then
        UI="whiptail"
        return 0
    fi

    error "Unable to install Dialog or Whiptail."
    return 1
}

install_dialog

# ============================================================
# TASK DEFINITIONS
# ============================================================

TASK_IDS=(
    UPDATE
    BASE
    BUILD
    PYTHON
    NODE
    JAVA
    NETWORK
    DNS
    MONITOR
    SECURITY
    DOCKER
    PODMAN
    TERMINAL
    STORAGE
    NGINX
    DATABASE
    VIRTUALIZATION
    DESKTOP
    DIAGNOSTICS
)

TASK_LABELS=(
    "System Update and Upgrade"
    "Basic Linux Utilities"
    "C/C++ Development Tools"
    "Python Development Environment"
    "Node.js and NPM"
    "Java Development Kit"
    "Networking and SSH Tools"
    "DNS Utilities"
    "System Monitoring Tools"
    "Security Utilities"
    "Docker Engine and Compose"
    "Podman and Compose"
    "ZSH / Fish / Tmux"
    "Storage and Backup Utilities"
    "Nginx Web Server"
    "PostgreSQL / SQLite / Redis"
    "QEMU / KVM / Libvirt"
    "Flatpak"
    "System Diagnostics"
)

TASK_COUNT=${#TASK_IDS[@]}

SELECTED=()
RESULTS=()

for ((i=0; i<TASK_COUNT; i++)); do
    SELECTED[$i]="OFF"
    RESULTS[$i]="NOT RUN"
done

# Default selections
SELECTED[0]="ON"
SELECTED[1]="ON"

# ============================================================
# PACKAGE MAPPING
# ============================================================

get_packages() {

    local TASK="$1"

    PKGS=()

    case "$PM:$TASK" in

        # ----------------------------------------------------
        # BASIC UTILITIES
        # ----------------------------------------------------

        apt:BASE)
            PKGS=(git curl wget vim nano htop
                ca-certificates unzip zip tar rsync)
            ;;

        dnf:BASE)
            PKGS=(git curl wget vim-enhanced nano htop
                ca-certificates unzip zip tar rsync)
            ;;

        pacman:BASE)
            PKGS=(git curl wget vim nano htop
                ca-certificates unzip zip tar rsync)
            ;;

        zypper:BASE)
            PKGS=(git curl wget vim nano htop
                ca-certificates unzip zip tar rsync)
            ;;

        apk:BASE)
            PKGS=(git curl wget vim nano htop
                ca-certificates unzip zip tar rsync)
            ;;

        # ----------------------------------------------------
        # C/C++ DEVELOPMENT
        # ----------------------------------------------------

        apt:BUILD)
            PKGS=(build-essential cmake ninja-build)
            ;;

        dnf:BUILD)
            PKGS=(gcc gcc-c++ make cmake ninja-build)
            ;;

        pacman:BUILD)
            PKGS=(base-devel cmake ninja)
            ;;

        zypper:BUILD)
            PKGS=(gcc gcc-c++ make cmake ninja)
            ;;

        apk:BUILD)
            PKGS=(build-base cmake ninja)
            ;;

        # ----------------------------------------------------
        # PYTHON
        # ----------------------------------------------------

        apt:PYTHON)
            PKGS=(python3 python3-pip python3-venv)
            ;;

        dnf:PYTHON)
            PKGS=(python3 python3-pip)
            ;;

        pacman:PYTHON)
            PKGS=(python python-pip)
            ;;

        zypper:PYTHON)
            PKGS=(python3 python3-pip)
            ;;

        apk:PYTHON)
            PKGS=(python3 py3-pip)
            ;;

        # ----------------------------------------------------
        # NODE.JS
        # ----------------------------------------------------

        apt:NODE|dnf:NODE|pacman:NODE|zypper:NODE)
            PKGS=(nodejs npm)
            ;;

        apk:NODE)
            PKGS=(nodejs npm)
            ;;

        # ----------------------------------------------------
        # JAVA
        # ----------------------------------------------------

        apt:JAVA)
            PKGS=(default-jdk)
            ;;

        dnf:JAVA)
            PKGS=(java-17-openjdk-devel)
            ;;

        pacman:JAVA)
            PKGS=(jdk-openjdk)
            ;;

        zypper:JAVA)
            PKGS=(java-17-openjdk-devel)
            ;;

        apk:JAVA)
            PKGS=(openjdk17)
            ;;

        # ----------------------------------------------------
        # NETWORKING
        # ----------------------------------------------------

        apt:NETWORK)
            PKGS=(openssh-client openssh-server traceroute
                tcpdump nmap iperf3 net-tools iproute2)
            ;;

        dnf:NETWORK)
            PKGS=(openssh-clients openssh-server traceroute
                tcpdump nmap iperf3 net-tools iproute)
            ;;

        pacman:NETWORK)
            PKGS=(openssh traceroute tcpdump nmap
                iperf3 net-tools iproute2)
            ;;

        zypper:NETWORK)
            PKGS=(openssh-clients openssh-server traceroute
                tcpdump nmap iperf3 net-tools iproute2)
            ;;

        apk:NETWORK)
            PKGS=(openssh-client openssh-server traceroute
                tcpdump nmap iperf3 net-tools iproute2)
            ;;

        # ----------------------------------------------------
        # DNS
        # ----------------------------------------------------

        apt:DNS)
            PKGS=(dnsutils)
            ;;

        dnf:DNS)
            PKGS=(bind-utils)
            ;;

        pacman:DNS)
            PKGS=(bind)
            ;;

        zypper:DNS)
            PKGS=(bind-utils)
            ;;

        apk:DNS)
            PKGS=(bind-tools)
            ;;

        # ----------------------------------------------------
        # MONITORING
        # ----------------------------------------------------

        apt:MONITOR)
            PKGS=(htop iotop sysstat lsof strace)
            ;;

        dnf:MONITOR)
            PKGS=(htop iotop sysstat lsof strace)
            ;;

        pacman:MONITOR)
            PKGS=(htop iotop sysstat lsof strace)
            ;;

        zypper:MONITOR)
            PKGS=(htop iotop sysstat lsof strace)
            ;;

        apk:MONITOR)
            PKGS=(htop iotop sysstat lsof strace)
            ;;

        # ----------------------------------------------------
        # SECURITY
        # ----------------------------------------------------

        apt:SECURITY)
            PKGS=(fail2ban ca-certificates gnupg acl sudo)
            ;;

        dnf:SECURITY)
            PKGS=(fail2ban ca-certificates gnupg2 acl sudo)
            ;;

        pacman:SECURITY)
            PKGS=(fail2ban ca-certificates gnupg acl sudo)
            ;;

        zypper:SECURITY)
            PKGS=(fail2ban ca-certificates gpg2 acl sudo)
            ;;

        apk:SECURITY)
            PKGS=(fail2ban ca-certificates gnupg acl sudo)
            ;;

        # ----------------------------------------------------
        # DOCKER
        # ----------------------------------------------------

        apt:DOCKER)
            PKGS=(docker.io docker-compose)
            ;;

        dnf:DOCKER)
            PKGS=(moby-engine docker-compose)
            ;;

        pacman:DOCKER)
            PKGS=(docker docker-compose)
            ;;

        zypper:DOCKER)
            PKGS=(docker docker-compose)
            ;;

        apk:DOCKER)
            PKGS=(docker docker-cli-compose)
            ;;

        # ----------------------------------------------------
        # PODMAN
        # ----------------------------------------------------

        apt:PODMAN)
            PKGS=(podman podman-compose)
            ;;

        dnf:PODMAN)
            PKGS=(podman podman-compose)
            ;;

        pacman:PODMAN)
            PKGS=(podman podman-compose)
            ;;

        zypper:PODMAN)
            PKGS=(podman podman-compose)
            ;;

        apk:PODMAN)
            PKGS=(podman podman-compose)
            ;;

        # ----------------------------------------------------
        # TERMINAL
        # ----------------------------------------------------

        apt:TERMINAL|dnf:TERMINAL|pacman:TERMINAL|zypper:TERMINAL|apk:TERMINAL)
            PKGS=(zsh fish tmux)
            ;;

        # ----------------------------------------------------
        # STORAGE
        # ----------------------------------------------------

        apt:STORAGE|dnf:STORAGE|pacman:STORAGE|zypper:STORAGE|apk:STORAGE)
            PKGS=(rsync parted smartmontools e2fsprogs dosfstools)
            ;;

        # ----------------------------------------------------
        # NGINX
        # ----------------------------------------------------

        apt:NGINX|dnf:NGINX|pacman:NGINX|zypper:NGINX|apk:NGINX)
            PKGS=(nginx)
            ;;

        # ----------------------------------------------------
        # DATABASES
        # ----------------------------------------------------

        apt:DATABASE)
            PKGS=(postgresql sqlite3 redis-server)
            ;;

        dnf:DATABASE)
            PKGS=(postgresql-server sqlite redis)
            ;;

        pacman:DATABASE)
            PKGS=(postgresql sqlite redis)
            ;;

        zypper:DATABASE)
            PKGS=(postgresql-server sqlite3 redis)
            ;;

        apk:DATABASE)
            PKGS=(postgresql sqlite redis)
            ;;

        # ----------------------------------------------------
        # VIRTUALIZATION
        # ----------------------------------------------------

        apt:VIRTUALIZATION)
            PKGS=(qemu-system-x86 qemu-utils
                libvirt-daemon-system libvirt-clients virtinst)
            ;;

        dnf:VIRTUALIZATION)
            PKGS=(qemu-kvm libvirt virt-install)
            ;;

        pacman:VIRTUALIZATION)
            PKGS=(qemu-full libvirt virt-install)
            ;;

        zypper:VIRTUALIZATION)
            PKGS=(qemu-kvm libvirt virt-install)
            ;;

        apk:VIRTUALIZATION)
            PKGS=(qemu-system-x86_64 libvirt)
            ;;

        # ----------------------------------------------------
        # DESKTOP
        # ----------------------------------------------------

        apt:DESKTOP|dnf:DESKTOP|pacman:DESKTOP|zypper:DESKTOP|apk:DESKTOP)
            PKGS=(flatpak)
            ;;

    esac
}

# ============================================================
# PACKAGE INSTALLATION
# ============================================================

install_packages() {

    local TASK="$1"

    get_packages "$TASK"

    if [[ ${#PKGS[@]} -eq 0 ]]; then
        error "No package mapping for $TASK"
        return 1
    fi

    log "Installing task: $TASK"
    log "Packages: ${PKGS[*]}"

    case "$PM" in

        apt)
            run_logged env DEBIAN_FRONTEND=noninteractive \
                apt-get install -y --no-install-recommends "${PKGS[@]}"
            ;;

        dnf)
            run_logged dnf install -y "${PKGS[@]}"
            ;;

        pacman)
            run_logged pacman -S --needed --noconfirm "${PKGS[@]}"
            ;;

        zypper)
            run_logged zypper --non-interactive install "${PKGS[@]}"
            ;;

        apk)
            run_logged apk add "${PKGS[@]}"
            ;;

    esac
}

# ============================================================
# SYSTEM UPDATE
# ============================================================

system_update() {

    log "Starting system update."

    case "$PM" in

        apt)
            run_logged apt-get update || return 1
            run_logged apt-get upgrade -y
            ;;

        dnf)
            run_logged dnf upgrade -y
            ;;

        pacman)
            run_logged pacman -Syu --noconfirm
            ;;

        zypper)
            run_logged zypper refresh || return 1
            run_logged zypper update -y
            ;;

        apk)
            run_logged apk update || return 1
            run_logged apk upgrade
            ;;

    esac
}

# ============================================================
# SYSTEM DIAGNOSTICS
# ============================================================

diagnostics() {

    log "Collecting system diagnostics."

    clear

    echo "=========================================="
    echo "         SYSTEM DIAGNOSTICS"
    echo "=========================================="

    echo
    echo "HOSTNAME"
    hostname

    echo
    echo "DISTRIBUTION"
    cat /etc/os-release

    echo
    echo "KERNEL"
    uname -a

    echo
    echo "ARCHITECTURE"
    uname -m

    echo
    echo "CPU"
    lscpu 2>/dev/null

    echo
    echo "MEMORY"
    free -h 2>/dev/null

    echo
    echo "STORAGE"
    df -h

    echo
    echo "BLOCK DEVICES"
    lsblk 2>/dev/null

    echo
    echo "PCI DEVICES"
    lspci 2>/dev/null

    echo
    echo "USB DEVICES"
    lsusb 2>/dev/null

    echo
    echo "NETWORK INTERFACES"
    ip address 2>/dev/null

    echo
    echo "NETWORK ROUTES"
    ip route 2>/dev/null

    echo
    echo "LISTENING PORTS"
    ss -tulpn 2>/dev/null

    echo
    echo "FILESYSTEM"
    mount | head -20

    echo
    echo "=========================================="

    read -r -p "Press ENTER to return to menu..."
}

# ============================================================
# PACKAGE VERIFICATION
# ============================================================

package_installed() {

    local PACKAGE="$1"

    case "$PM" in

        apt)
            dpkg-query -W -f='${Status}' "$PACKAGE" 2>/dev/null |
                grep -q "install ok installed"
            ;;

        dnf|zypper)
            rpm -q "$PACKAGE" >/dev/null 2>&1
            ;;

        pacman)
            pacman -Q "$PACKAGE" >/dev/null 2>&1
            ;;

        apk)
            apk info -e "$PACKAGE" >/dev/null 2>&1
            ;;

    esac
}

verify_task() {

    local TASK="$1"
    local FOUND=0
    local MISSING=0

    get_packages "$TASK"

    echo
    echo "VERIFYING: $TASK"

    for PACKAGE in "${PKGS[@]}"; do

        if package_installed "$PACKAGE"; then
            echo "[OK] $PACKAGE"
            ((FOUND++))
        else
            echo "[MISSING] $PACKAGE"
            ((MISSING++))
        fi

    done

    echo
    echo "Installed: $FOUND"
    echo "Missing: $MISSING"

    if [[ "$MISSING" -eq 0 ]]; then
        return 0
    fi

    return 1
}

# ============================================================
# TASK EXECUTION
# ============================================================

execute_tasks() {

    local TOTAL=0
    local SUCCESS=0
    local FAILED=0
    local SKIPPED=0

    for ((i=0; i<TASK_COUNT; i++)); do
        [[ "${SELECTED[$i]}" == "ON" ]] && ((TOTAL++))
    done

    if [[ "$TOTAL" -eq 0 ]]; then
        warn "No tasks selected."
        return
    fi

    clear

    echo "=========================================="
    echo "         INSTALLATION STARTING"
    echo "=========================================="

    echo "Distribution: $PRETTY_NAME"
    echo "Package Manager: $PM"
    echo "Selected Tasks: $TOTAL"

    read -r -p "Press ENTER to begin installation..."

    for ((i=0; i<TASK_COUNT; i++)); do

        if [[ "${SELECTED[$i]}" != "ON" ]]; then
            continue
        fi

        TASK="${TASK_IDS[$i]}"

        clear

        echo "=========================================="
        echo "TASK $((i+1)) / $TASK_COUNT"
        echo "${TASK_LABELS[$i]}"
        echo "=========================================="

        if [[ "$TASK" == "DIAGNOSTICS" ]]; then

            diagnostics
            RESULTS[$i]="COMPLETED"
            ((SUCCESS++))
            continue

        elif [[ "$TASK" == "UPDATE" ]]; then

            if system_update; then
                RESULTS[$i]="SUCCESS"
                ((SUCCESS++))
            else
                RESULTS[$i]="FAILED"
                ((FAILED++))
            fi

        else

            if install_packages "$TASK"; then

                echo
                echo "Verifying installation..."

                if verify_task "$TASK"; then
                    RESULTS[$i]="SUCCESS"
                    ((SUCCESS++))
                else
                    RESULTS[$i]="PARTIAL"
                    ((FAILED++))
                fi

            else
                RESULTS[$i]="FAILED"
                ((FAILED++))
            fi

        fi

        echo
        echo "Task result: ${RESULTS[$i]}"
        read -r -p "Press ENTER to continue..."

    done

    show_summary "$TOTAL" "$SUCCESS" "$FAILED" "$SKIPPED"
}

# ============================================================
# INSTALLATION SUMMARY
# ============================================================

show_summary() {

    local TOTAL="$1"
    local SUCCESS="$2"
    local FAILED="$3"
    local SKIPPED="$4"

    clear

    echo "=========================================="
    echo "          INSTALLATION SUMMARY"
    echo "=========================================="

    echo
    echo "Distribution: $PRETTY_NAME"
    echo "Package Manager: $PM"

    echo
    echo "Selected: $TOTAL"
    echo "Successful: $SUCCESS"
    echo "Failed/Partial: $FAILED"
    echo "Skipped: $SKIPPED"

    echo
    echo "TASK RESULTS"

    for ((i=0; i<TASK_COUNT; i++)); do

        if [[ "${SELECTED[$i]}" == "ON" ]]; then
            printf "%-35s %s\n" \
                "${TASK_LABELS[$i]}" "${RESULTS[$i]}"
        fi

    done

    echo
    echo "Log: $LOG"

    log "Installation summary: total=$TOTAL success=$SUCCESS failed=$FAILED"

    echo
    read -r -p "Press ENTER to return to menu..."
}

# ============================================================
# SELECT ALL
# ============================================================

select_all() {

    for ((i=0; i<TASK_COUNT; i++)); do
        SELECTED[$i]="ON"
    done

}

# ============================================================
# SELECT NONE
# ============================================================

select_none() {

    for ((i=0; i<TASK_COUNT; i++)); do
        SELECTED[$i]="OFF"
    done

}

# ============================================================
# CHECKBOX INTERFACE
# ============================================================

selection_menu() {

    local ITEMS=()

    for ((i=0; i<TASK_COUNT; i++)); do

        ITEMS+=(
            "${TASK_IDS[$i]}"
            "${TASK_LABELS[$i]}"
            "${SELECTED[$i]}"
        )

    done

    if [[ "$UI" == "dialog" ]]; then

        dialog \
            --clear \
            --title "LINUX ULTIMATE TASK SELECTOR v$VERSION" \
            --backtitle "$PRETTY_NAME | Package Manager: $PM" \
            --checklist \
            "Select software tasks using SPACE. Press ENTER when finished." \
            25 85 19 \
            "${ITEMS[@]}" \
            2> "$UI_OUT"

    else

        whiptail \
            --title "LINUX ULTIMATE TASK SELECTOR v$VERSION" \
            --backtitle "$PRETTY_NAME | Package Manager: $PM" \
            --checklist \
            "Select software tasks using SPACE. Press ENTER when finished." \
            25 85 19 \
            "${ITEMS[@]}" \
            2> "$UI_OUT"

    fi

    RC=$?

    if [[ "$RC" -eq 0 ]]; then

        CHOICES=$(cat "$UI_OUT")

        for ((i=0; i<TASK_COUNT; i++)); do

            SELECTED[$i]="OFF"

            for CHOICE in $CHOICES; do

                if [[ "$CHOICE" == "${TASK_IDS[$i]}" ]]; then
                    SELECTED[$i]="ON"
                fi

            done

        done

    fi
}

# ============================================================
# MAIN MENU
# ============================================================

main_menu() {

    while true; do

        if [[ "$UI" == "dialog" ]]; then

            dialog \
                --clear \
                --title "LINUX ULTIMATE TASK SELECTOR v$VERSION" \
                --backtitle "$PRETTY_NAME | $PM" \
                --menu \
                "Choose an operation:" \
                18 75 8 \
                1 "Select Software Tasks" \
                2 "Install Selected Tasks" \
                3 "Select ALL Tasks" \
                4 "Deselect ALL Tasks" \
                5 "System Diagnostics" \
                6 "View Installation Log" \
                7 "Exit" \
                2> "$UI_OUT"

        else

            whiptail \
                --title "LINUX ULTIMATE TASK SELECTOR v$VERSION" \
                --backtitle "$PRETTY_NAME | $PM" \
                --menu \
                "Choose an operation:" \
                18 75 8 \
                1 "Select Software Tasks" \
                2 "Install Selected Tasks" \
                3 "Select ALL Tasks" \
                4 "Deselect ALL Tasks" \
                5 "System Diagnostics" \
                6 "View Installation Log" \
                7 "Exit" \
                2> "$UI_OUT"

        fi

        RC=$?

        if [[ "$RC" -ne 0 ]]; then
            break
        fi

        CHOICE=$(cat "$UI_OUT")

        case "$CHOICE" in

            1)
                selection_menu
                ;;

            2)
                execute_tasks
                ;;

            3)
                select_all
                ;;

            4)
                select_none
                ;;

            5)
                diagnostics
                ;;

            6)
                clear
                cat "$LOG"
                echo
                read -r -p "Press ENTER to return..."
                ;;

            7)
                break
                ;;

        esac

    done

    clear

    log "Linux Ultimate Setup exited."

    echo
    echo "LINUX ULTIMATE SETUP"
    echo "Distribution: $PRETTY_NAME"
    echo "Package Manager: $PM"
    echo "Log: $LOG"
    echo
    echo "Goodbye."

}

# ============================================================
# START
# ============================================================

if [[ ! -t 0 || ! -t 1 ]]; then
    error "An interactive terminal is required."
    exit 1
fi

main_menu

rm -rf "$TMP_DIR"

exit 0
