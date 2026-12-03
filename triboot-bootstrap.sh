#!/usr/bin/env bash
# HELL Bootstrapper: conservative RHEL + Kali planning and verified Tails USB writer.
# Default: plan only. No partitioning, formatting, LVM changes, internal-disk installs,
# EFI-entry edits, bootloader installation, Secure Boot changes, or automatic reboots.

SCRIPT_VERSION="1.0.0"
umask 077
MODE="plan"
STATE_DIR=""
TAILS_TARGET_REQUESTED=""
TAILS_IMAGE_REQUESTED=""
KALI_ISO_REQUESTED=""
VERIFY_KALI_ISO=0
KALI_ISO_VERIFIED=0
KALI_ISO_VERIFICATION_STATUS="not requested"
KALI_ISO_PATH="not verified"
KALI_ISO_SHA256="not verified"
WRITE_TAILS_USB=0
PREPARE_TAILS=0

PROJECTS_MOUNT="/mnt/projects"
KALI_MIN_FREE_BYTES=$((30 * 1024 * 1024 * 1024))
TAILS_MIN_USB_BYTES=8000000000
TAILS_METADATA_URL="https://tails.net/install/v2/Tails/amd64/stable/latest.json"
TAILS_GUIDANCE_URL="https://tails.net/install/linux/index.en.html"
KALI_GUIDANCE_URL="https://www.kali.org/docs/installation/hard-disk-install/"
KALI_CHECKSUM_GUIDANCE_URL="https://www.kali.org/docs/introduction/download-images-securely/"
KALI_CHECKSUMS_URL="https://cdimage.kali.org/current/SHA256SUMS"
KALI_SIGNING_KEY_URL="https://archive.kali.org/archive-key.asc"
KALI_SIGNING_FINGERPRINT="827C8569F2518CC677FECA1AED65462EC8D5E4C5"

EFFECTIVE_UID="$(id -u)"
STATE_DIR="${HELL_STATE_DIR:-/var/tmp/hell-bootstrapper-${EFFECTIVE_UID}}"

LOG_FILE=""
REPORT_JSON=""
PLAN_FILE=""
RUN_ID=""
LSBLK_F_JSON=""
LSBLK_JSON=""
DF_OUTPUT=""
PROJECTS_FINDMNT=""
PROJECTS_SOURCE="unknown"
PROJECTS_TARGET="unknown"
PROJECTS_FSTYPE="unknown"
PROJECTS_OPTIONS="unknown"
PROJECTS_DEVICE=""
PROJECTS_SAFE=0
SYSTEM_STORAGE_IDENTIFIED=1
UEFI_MODE="unknown"
SECURE_BOOT="unknown"
RHEL_RELEASE="unknown"
RHEL_IDENTIFIED=0
OS_RELEASE="unknown"
EFIBOOTMGR_OUTPUT="unavailable"
MOKUTIL_OUTPUT="unavailable"
GRUBBY_OUTPUT="unavailable"
GRUBENV_OUTPUT="unavailable"
BOOT_MOUNT_OUTPUT="unavailable"
EFI_MOUNT_OUTPUT="unavailable"
PVS_OUTPUT="unavailable"
VGS_OUTPUT="unavailable"
LVS_OUTPUT="unavailable"
PARTED_AVAILABLE=0
JQ_AVAILABLE=0
INSPECTION_BLOCKERS=""
FREE_CANDIDATES_JSON='[]'
INTERNAL_DISKS_JSON='[]'
PROJECTS_GUARD_DEVICES=""
GUARD_DEVICES=""
LVM_INVENTORY_COMPLETE=1

log() {
    local message="$*"
    if [[ -n "$LOG_FILE" ]]; then
        if ! printf '%s\n' "$message" >> "$LOG_FILE"; then
            printf 'FATAL: cannot append to log: %s\n' "$LOG_FILE" >&2
            return 1
        fi
    fi
    printf '%s\n' "$message"
}

add_blocker() {
    local message="$*"
    if [[ -z "$INSPECTION_BLOCKERS" ]]; then
        INSPECTION_BLOCKERS="$message"
    else
        INSPECTION_BLOCKERS+=$'\n'"$message"
    fi
    log "BLOCKER: $message"
}

fail() {
    log "FATAL: $*"
    return 1
}

run_capture() {
    local output_var="$1"
    shift
    local display="" arg output rc
    for arg in "$@"; do
        printf -v display '%s%q ' "$display" "$arg"
    done
    log "[CMD] ${display% }" || return 1
    output="$("$@" 2>&1)"
    rc=$?
    if [[ -n "$output" ]]; then
        if ! printf '%s\n' "$output" >> "$LOG_FILE"; then
            printf 'FATAL: cannot append command output to log.\n' >&2
            return 1
        fi
        printf '%s\n' "$output"
    fi
    log "[RC] $rc" || return 1
    if (( rc != 0 )); then
        log "[ERROR] command failed with rc=$rc: ${display% }" || return 1
        return "$rc"
    fi
    printf -v "$output_var" '%s' "$output"
    return 0
}

run_optional_capture() {
    local output_var="$1"
    shift
    if ! command -v "$1" >/dev/null 2>&1; then
        printf -v "$output_var" '%s' "unavailable: command '$1' not installed"
        log "[SKIP] command not installed: $1"
        return 0
    fi
    local display="" arg output rc
    for arg in "$@"; do
        printf -v display '%s%q ' "$display" "$arg"
    done
    log "[CMD optional] ${display% }" || return 1
    output="$("$@" 2>&1)"
    rc=$?
    if [[ -n "$output" ]]; then
        if ! printf '%s\n' "$output" >> "$LOG_FILE"; then
            printf 'FATAL: cannot append command output to log.\n' >&2
            return 1
        fi
        printf '%s\n' "$output"
    fi
    log "[RC optional] $rc" || return 1
    if (( rc != 0 )); then
        printf -v "$output_var" '%s' "command failed (rc=$rc): ${display% }"$'\n'"$output"
        log "[WARNING] optional command failed: ${display% }"
        return 0
    fi
    if [[ -z "$output" ]]; then output="(no output)"; fi
    printf -v "$output_var" '%s' "$output"
    return 0
}

usage() {
    cat <<'USAGE'
HELL Bootstrapper - fail-closed storage and boot inspection

Usage:
  ./hell-bootstrap.sh [inspect|plan|execute] [options]

Modes:
  inspect              Collect and report machine state; no installation or disk writes.
  plan                 Default. Inspect plus report independently verified unallocated extents.
  execute              Same safety checks; still will not install Kali or alter boot configuration.

Options:
  --state-dir PATH     Store logs and reports here (must not be inside /mnt/projects).
  --prepare-tails      Download the current official Tails USB image and verify official SHA-256.
  --write-tails-usb    In execute mode only: write the verified Tails .img to an explicit USB disk.
  --tails-usb DEVICE   Explicit canonical whole-device path selected from the current lsblk output.
  --image PATH         Existing Tails image; must exactly match the current official image checksum.
  --verify-kali-iso PATH  Verify a local Kali ISO against the current signed official SHA256SUMS manifest.
  --help               Show this help.

Safety boundaries:
  * /mnt/projects must be an exact, mounted, unambiguously block-backed mount.
  * Any physical disk backing /mnt/projects is excluded from candidate targets.
  * Tails writing requires --write-tails-usb, root privileges, a detected USB/removable whole disk,
    no mounted descendants, explicit device display, and two exact interactive confirmations.
  * Kali installation, partition writes/resizes, LVM changes, and bootloader/EFI modifications are
    never executed by this script. Any suitable free extent is a manual-review candidate only.
USAGE
}

parse_args() {
    local first_mode_seen=0
    while (($#)); do
        case "$1" in
            inspect|plan|execute)
                if (( first_mode_seen )); then
                    fail "multiple modes supplied" || return 1
                fi
                MODE="$1"
                first_mode_seen=1
                shift
                ;;
            --state-dir)
                if (($# < 2)); then fail "--state-dir needs a path" || return 1; fi
                STATE_DIR="$2"
                shift 2
                ;;
            --prepare-tails)
                PREPARE_TAILS=1
                shift
                ;;
            --write-tails-usb)
                WRITE_TAILS_USB=1
                shift
                ;;
            --tails-usb)
                if (($# < 2)); then fail "--tails-usb needs a device path" || return 1; fi
                TAILS_TARGET_REQUESTED="$2"
                shift 2
                ;;
            --image)
                if (($# < 2)); then fail "--image needs a path" || return 1; fi
                TAILS_IMAGE_REQUESTED="$2"
                shift 2
                ;;
            --verify-kali-iso)
                if (($# < 2)); then fail "--verify-kali-iso needs a file path" || return 1; fi
                KALI_ISO_REQUESTED="$2"
                VERIFY_KALI_ISO=1
                shift 2
                ;;
            --help|-h)
                usage
                return 2
                ;;
            *)
                fail "unknown argument: $1" || return 1
                ;;
        esac
    done
    if (( WRITE_TAILS_USB )); then
        if [[ "$MODE" != "execute" ]]; then fail "--write-tails-usb is allowed only in execute mode" || return 1; fi
        if [[ -z "$TAILS_TARGET_REQUESTED" ]]; then fail "--write-tails-usb requires --tails-usb followed by an explicit canonical whole-device path" || return 1; fi
    fi
    if [[ -n "$TAILS_TARGET_REQUESTED" && $WRITE_TAILS_USB -eq 0 ]]; then
        fail "--tails-usb alone is informational; add --write-tails-usb to request a guarded write" || return 1
    fi
    if (( PREPARE_TAILS )) && [[ "$MODE" != "execute" ]]; then
        fail "--prepare-tails is allowed only in execute mode" || return 1
    fi
    if [[ -n "$TAILS_IMAGE_REQUESTED" && $WRITE_TAILS_USB -eq 0 && $PREPARE_TAILS -eq 0 ]]; then
        fail "--image needs --prepare-tails or --write-tails-usb" || return 1
    fi
    return 0
}

setup_state_dir() {
    local state_real projects_real
    state_real="$(realpath -m -- "$STATE_DIR" 2>/dev/null)"
    if [[ -z "$state_real" ]]; then
        fail "could not canonicalize state directory: $STATE_DIR" || return 1
    fi
    projects_real="$(realpath -m -- "$PROJECTS_MOUNT" 2>/dev/null)"
    if [[ "$state_real" == "$projects_real" || "$state_real" == "$projects_real/"* ]]; then
        fail "state directory must not be inside $PROJECTS_MOUNT: $state_real" || return 1
    fi
    if ! mkdir -p -- "$state_real"; then
        fail "cannot create state directory: $state_real" || return 1
    fi
    if ! chmod 0700 -- "$state_real"; then
        fail "cannot restrict state directory permissions to 0700: $state_real" || return 1
    fi
    STATE_DIR="$state_real"
    RUN_ID="$(date +%Y%m%dT%H%M%S%N%z)"
    LOG_FILE="$STATE_DIR/hell-bootstrapper-${RUN_ID}.log"
    REPORT_JSON="$STATE_DIR/inspection-report-${RUN_ID}.json"
    PLAN_FILE="$STATE_DIR/plan-${RUN_ID}.txt"
    if ! : > "$LOG_FILE"; then
        printf 'FATAL: cannot write log: %s\n' "$LOG_FILE" >&2
        return 1
    fi
    log "HELL Bootstrapper $SCRIPT_VERSION"
    log "Mode: $MODE"
    log "State directory: $STATE_DIR"
    log "No internal-disk or bootloader changes are enabled by this script."
    return 0
}

canonical_block_device() {
    local source="${1%%\[*}" resolved
    [[ "$source" == /dev/* ]] || return 1
    resolved="$(readlink -f -- "$source" 2>/dev/null)" || return 1
    [[ -b "$resolved" ]] || return 1
    printf '%s' "$resolved"
}

get_ancestry() {
    local device="$1" output rc
    output="$(lsblk -s -nrpo PATH -- "$device" 2>&1)"
    rc=$?
    if (( rc != 0 )); then
        log "[ERROR] lsblk ancestry failed for $device: $output"
        return "$rc"
    fi
    printf '%s\n' "$output"
}

is_in_list() {
    local needle="$1" list="$2" line
    while IFS= read -r line; do
        [[ -n "$line" && "$line" == "$needle" ]] && return 0
    done <<< "$list"
    return 1
}

# Run before creating any log/report files. This prevents even the bootstrapper's
# local state files from being written onto the filesystem mounted at /mnt/projects.
preflight_storage_guard() {
    local output rc projects_source projects_target projects_fstype projects_options
    local projects_device projects_ancestry btrfs_output btrfs_rc btrfs_devices
    local state_real projects_real state_probe state_mount_output state_source state_target state_fstype state_device

    printf '%s\n' '===== PRE-FLIGHT (read-only; no state files created yet): df -h ====='
    df -h
    rc=$?
    if (( rc != 0 )); then
        printf 'STOP: df -h failed with status %s; no state files or disk changes were made.\n' "$rc" >&2
        return 1
    fi
    printf '%s\n' '===== PRE-FLIGHT (read-only; no state files created yet): lsblk -f ====='
    lsblk -f
    rc=$?
    if (( rc != 0 )); then
        printf 'STOP: lsblk -f failed with status %s; no state files or disk changes were made.\n' "$rc" >&2
        return 1
    fi

    output="$(findmnt -rn -M "$PROJECTS_MOUNT" -o SOURCE,TARGET,FSTYPE,OPTIONS 2>&1)"
    rc=$?
    if (( rc != 0 )) || [[ -z "$output" ]]; then
        printf 'STOP: %s is not an exact, positively identified mountpoint. No report/log files were created and no disk/boot changes were made.\n' "$PROJECTS_MOUNT" >&2
        [[ -n "$output" ]] && printf '%s\n' "$output" >&2
        return 1
    fi
    IFS=$' \t' read -r projects_source projects_target projects_fstype projects_options <<< "$output"
    if [[ "$projects_target" != "$PROJECTS_MOUNT" ]]; then
        printf 'STOP: %s did not resolve to an exact mountpoint (reported target: %s). No state files were created.\n' "$PROJECTS_MOUNT" "${projects_target:-unknown}" >&2
        return 1
    fi
    projects_source="${projects_source%%\[*}"
    projects_device="$(canonical_block_device "$projects_source" 2>/dev/null)"
    if [[ -z "$projects_device" ]]; then
        printf 'STOP: cannot resolve the actual block device backing %s (source: %s). No state files were created.\n' "$PROJECTS_MOUNT" "$projects_source" >&2
        return 1
    fi

    if [[ "$projects_fstype" == "btrfs" ]]; then
        if ! command -v btrfs >/dev/null 2>&1; then
            printf 'STOP: btrfs-progs is unavailable; cannot verify every device backing %s. No state files were created.\n' "$PROJECTS_MOUNT" >&2
            return 1
        fi
        btrfs_output="$(btrfs filesystem show --raw "$PROJECTS_MOUNT" 2>&1)"
        btrfs_rc=$?
        if (( btrfs_rc != 0 )); then
            printf 'STOP: could not enumerate Btrfs backing devices for %s. No state files were created.\n%s\n' "$PROJECTS_MOUNT" "$btrfs_output" >&2
            return 1
        fi
        btrfs_devices="$(awk '/Total devices/ {print $3; exit}' <<< "$btrfs_output")"
        if [[ ! "$btrfs_devices" =~ ^[0-9]+$ ]] || (( btrfs_devices != 1 )); then
            printf 'STOP: %s uses Btrfs with %s backing devices; multi-device/ambiguous storage requires manual review before any log/report writes.\n' "$PROJECTS_MOUNT" "${btrfs_devices:-unknown}" >&2
            return 1
        fi
    fi
    projects_ancestry="$(get_ancestry "$projects_device" 2>/dev/null)"
    rc=$?
    if (( rc != 0 )) || [[ -z "$projects_ancestry" ]]; then
        printf 'STOP: could not establish the complete backing-device ancestry for %s. No state files were created.\n' "$PROJECTS_MOUNT" >&2
        return 1
    fi

    state_real="$(realpath -m -- "$STATE_DIR" 2>/dev/null)"
    projects_real="$(realpath -m -- "$PROJECTS_MOUNT" 2>/dev/null)"
    if [[ -z "$state_real" || -z "$projects_real" ]]; then
        printf 'STOP: could not canonicalize the state-directory path or protected mount path. No state files were created.\n' >&2
        return 1
    fi
    if [[ "$state_real" == "$projects_real" || "$state_real" == "$projects_real/"* ]]; then
        printf 'STOP: state directory resolves inside %s (%s). Choose a different state directory.\n' "$PROJECTS_MOUNT" "$state_real" >&2
        return 1
    fi

    state_probe="$state_real"
    while [[ ! -e "$state_probe" && "$state_probe" != "/" ]]; do
        state_probe="$(dirname -- "$state_probe")"
    done
    if [[ ! -e "$state_probe" ]]; then
        printf 'STOP: no existing ancestor found for state directory %s. No state files were created.\n' "$state_real" >&2
        return 1
    fi
    state_mount_output="$(findmnt -rn -T "$state_probe" -o SOURCE,TARGET,FSTYPE 2>/dev/null)"
    rc=$?
    if (( rc != 0 )) || [[ -z "$state_mount_output" ]]; then
        printf 'STOP: cannot identify the filesystem that would contain state directory %s. No state files were created.\n' "$state_real" >&2
        return 1
    fi
    IFS=$' \t' read -r state_source state_target state_fstype <<< "$state_mount_output"
    if [[ "$state_fstype" == "tmpfs" || "$state_fstype" == "ramfs" ]]; then
        printf 'PRE-FLIGHT PASS: %s resolves to %s (%s); state files will be kept in memory, not on the protected block device.\n' "$PROJECTS_MOUNT" "$projects_device" "$projects_fstype"
        return 0
    fi
    state_source="${state_source%%\[*}"
    state_device="$(canonical_block_device "$state_source" 2>/dev/null)"
    if [[ -z "$state_device" ]]; then
        printf 'STOP: state filesystem source (%s, %s) cannot be proven separate from the protected block device. Choose an identifiable separate state filesystem. No state files were created.\n' "${state_source:-unknown}" "${state_fstype:-unknown}" >&2
        return 1
    fi
    if [[ "$state_device" == "$projects_device" ]]; then
        printf 'STOP: state directory would be written to the same block device/filesystem source as %s (%s). Choose a different state filesystem. No state files were created.\n' "$PROJECTS_MOUNT" "$projects_device" >&2
        return 1
    fi
    printf 'PRE-FLIGHT PASS: protected mount %s -> %s (%s); state path resolves through %s (%s), a different block-device source.\n' "$PROJECTS_MOUNT" "$projects_device" "$projects_fstype" "$state_device" "$state_fstype"
    return 0
}

add_mount_ancestry_to_guards() {
    local mount_path="$1" mount_source source_device ancestry rc
    if [[ ! -e "$mount_path" ]]; then
        log "[SKIP] optional mount path does not exist: $mount_path"
        return 0
    fi
    if ! mount_source="$(findmnt -rn -T "$mount_path" -o SOURCE 2>/dev/null)"; then
        log "[WARNING] cannot identify storage source for mount path $mount_path"
        SYSTEM_STORAGE_IDENTIFIED=0
        return 0
    fi
    mount_source="${mount_source%%\[*}"
    source_device="$(canonical_block_device "$mount_source" 2>/dev/null)"
    if [[ -z "$source_device" ]]; then
        log "[WARNING] $mount_path source is not an identifiable block device: $mount_source"
        SYSTEM_STORAGE_IDENTIFIED=0
        return 0
    fi
    ancestry="$(get_ancestry "$source_device")"
    rc=$?
    if (( rc != 0 )) || [[ -z "$ancestry" ]]; then
        log "[WARNING] unable to establish device ancestry for $mount_path ($source_device)"
        SYSTEM_STORAGE_IDENTIFIED=0
        return 0
    fi
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        if ! is_in_list "$line" "$GUARD_DEVICES"; then
            GUARD_DEVICES+="${GUARD_DEVICES:+$'\n'}$line"
        fi
    done <<< "$ancestry"
    return 0
}

inspect_system() {
    local projects_storage_unambiguous=1
    local local_btrfs_output local_btrfs_rc local_btrfs_devices
    log "===== STARTUP INSPECTION: df -h =====" || return 1
    run_capture DF_OUTPUT df -h || return 1
    log "===== STARTUP INSPECTION: lsblk -f =====" || return 1
    run_capture LSBLK_F_JSON lsblk -f || return 1

    log "===== Extended block-device inventory =====" || return 1
    if ! command -v jq >/dev/null 2>&1; then
        add_blocker "jq is not installed; structured inventory/report generation cannot be trusted. Install jq and rerun." || return 1
        JQ_AVAILABLE=0
    else
        JQ_AVAILABLE=1
    fi
    run_capture LSBLK_JSON lsblk -J -o PATH,NAME,TYPE,SIZE,FSTYPE,MOUNTPOINTS,UUID,PARTUUID,PTTYPE,PKNAME,TRAN,RM,MODEL || return 1

    log "===== Firmware / Secure Boot =====" || return 1
    if [[ -d /sys/firmware/efi ]]; then
        UEFI_MODE="UEFI"
        log "Booted in UEFI mode."
        if command -v mokutil >/dev/null 2>&1; then
            run_optional_capture MOKUTIL_OUTPUT mokutil --sb-state || return 1
            if [[ "$MOKUTIL_OUTPUT" == *"SecureBoot enabled"* ]]; then
                SECURE_BOOT="enabled"
            elif [[ "$MOKUTIL_OUTPUT" == *"SecureBoot disabled"* ]]; then
                SECURE_BOOT="disabled"
            else
                SECURE_BOOT="unknown"
                add_blocker "Secure Boot status could not be positively established by mokutil." || return 1
            fi
        else
            MOKUTIL_OUTPUT="unavailable: mokutil not installed"
            SECURE_BOOT="unknown"
            add_blocker "mokutil is missing; Secure Boot status is unknown. No boot change will be attempted." || return 1
        fi
        run_optional_capture EFIBOOTMGR_OUTPUT efibootmgr -v || return 1
    else
        UEFI_MODE="Legacy BIOS (no /sys/firmware/efi)"
        SECURE_BOOT="not applicable in current boot mode / not detectable from this boot"
        MOKUTIL_OUTPUT="not queried: current boot is not UEFI"
        EFIBOOTMGR_OUTPUT="not applicable: current boot is not UEFI"
        log "Booted without /sys/firmware/efi; current boot mode is legacy BIOS or EFI runtime is unavailable."
    fi

    log "===== Operating system / RHEL =====" || return 1
    if [[ -r /etc/redhat-release ]]; then
        run_capture RHEL_RELEASE cat /etc/redhat-release || return 1
    else
        RHEL_RELEASE="/etc/redhat-release not present"
    fi
    if [[ -r /etc/os-release ]]; then
        run_capture OS_RELEASE cat /etc/os-release || return 1
    else
        OS_RELEASE="/etc/os-release not present"
    fi
    if [[ "$RHEL_RELEASE" == *"Red Hat Enterprise Linux"* ]] && grep -Eq '^ID="?rhel"?$' <<< "$OS_RELEASE"; then
        RHEL_IDENTIFIED=1
        log "RHEL identity positively established from /etc/redhat-release and ID=rhel."
    else
        RHEL_IDENTIFIED=0
        add_blocker "RHEL was not positively identified. Required: /etc/redhat-release contains 'Red Hat Enterprise Linux' and /etc/os-release has ID=rhel. No planning or write mode may proceed." || return 1
    fi

    log "===== Bootloader / boot mounts =====" || return 1
    run_optional_capture GRUBBY_OUTPUT grubby --default-kernel || return 1
    run_optional_capture GRUBENV_OUTPUT grub2-editenv list || return 1
    run_optional_capture BOOT_MOUNT_OUTPUT findmnt -rn -T /boot -o SOURCE,TARGET,FSTYPE,OPTIONS || return 1
    run_optional_capture EFI_MOUNT_OUTPUT findmnt -rn -M /boot/efi -o SOURCE,TARGET,FSTYPE,OPTIONS || return 1

    log "===== LVM inspection =====" || return 1
    run_optional_capture PVS_OUTPUT pvs --reportformat json -o pv_name,pv_size,pv_free,vg_name || return 1
    run_optional_capture VGS_OUTPUT vgs --reportformat json -o vg_name,vg_size,vg_free,pv_count,lv_count || return 1
    run_optional_capture LVS_OUTPUT lvs -a --reportformat json -o lv_name,vg_name,lv_size,lv_attr,devices || return 1
    if (( JQ_AVAILABLE )); then
        local has_lvm_nodes
        has_lvm_nodes="$(jq -r '[.. | objects | select(.type? == "lvm")] | length > 0' <<< "$LSBLK_JSON")"
        if [[ "$has_lvm_nodes" == "true" ]]; then
            if [[ "$PVS_OUTPUT" == unavailable:* || "$VGS_OUTPUT" == unavailable:* || "$LVS_OUTPUT" == unavailable:* || "$PVS_OUTPUT" == command\ failed* || "$VGS_OUTPUT" == command\ failed* || "$LVS_OUTPUT" == command\ failed* ]]; then
                LVM_INVENTORY_COMPLETE=0
                add_blocker "LVM devices were detected but complete pvs/vgs/lvs inventory could not be collected; internal-disk candidate planning is blocked." || return 1
            fi
        fi
    fi

    log "===== Required mount: /mnt/projects =====" || return 1
    if run_capture PROJECTS_FINDMNT findmnt -rn -M "$PROJECTS_MOUNT" -o SOURCE,TARGET,FSTYPE,OPTIONS; then
        PROJECTS_SOURCE="$(awk 'NR==1 {print $1}' <<< "$PROJECTS_FINDMNT")"
        PROJECTS_TARGET="$(awk 'NR==1 {print $2}' <<< "$PROJECTS_FINDMNT")"
        PROJECTS_FSTYPE="$(awk 'NR==1 {print $3}' <<< "$PROJECTS_FINDMNT")"
        PROJECTS_OPTIONS="$(awk 'NR==1 {print $4}' <<< "$PROJECTS_FINDMNT")"
        if [[ "$PROJECTS_TARGET" != "$PROJECTS_MOUNT" ]]; then
            add_blocker "$PROJECTS_MOUNT is not an exact mountpoint; source was reported as $PROJECTS_TARGET." || return 1
        else
            PROJECTS_DEVICE="$(canonical_block_device "$PROJECTS_SOURCE" 2>/dev/null)"
            if [[ -z "$PROJECTS_DEVICE" ]]; then
                projects_storage_unambiguous=0
                add_blocker "$PROJECTS_MOUNT source is not an unambiguous block device: $PROJECTS_SOURCE. All planning/writes are blocked." || return 1
            elif [[ "$PROJECTS_FSTYPE" == "btrfs" ]]; then
                if command -v btrfs >/dev/null 2>&1; then
                    local_btrfs_output="$(btrfs filesystem show --raw "$PROJECTS_MOUNT" 2>&1)"
                    local_btrfs_rc=$?
                    log "[CMD] btrfs filesystem show --raw $PROJECTS_MOUNT"
                    log "$local_btrfs_output"
                    log "[RC] $local_btrfs_rc"
                    if (( local_btrfs_rc != 0 )); then
                        projects_storage_unambiguous=0
                        add_blocker "Could not enumerate all devices backing the btrfs filesystem at $PROJECTS_MOUNT." || return 1
                    fi
                    # A multi-device Btrfs filesystem is deliberately treated as ambiguous for automatic target planning.
                    local_btrfs_devices
                    local_btrfs_devices="$(awk '/Total devices/ {print $3; exit}' <<< "$local_btrfs_output")"
                    if [[ "$local_btrfs_devices" =~ ^[0-9]+$ ]] && (( local_btrfs_devices > 1 )); then
                        projects_storage_unambiguous=0
                        add_blocker "The $PROJECTS_MOUNT Btrfs filesystem spans $local_btrfs_devices devices; automatic target planning is blocked pending manual storage review." || return 1
                    elif [[ ! "$local_btrfs_devices" =~ ^[0-9]+$ ]]; then
                        projects_storage_unambiguous=0
                        add_blocker "Could not establish the number of devices backing the Btrfs filesystem at $PROJECTS_MOUNT." || return 1
                    fi
                else
                    projects_storage_unambiguous=0
                    add_blocker "btrfs utility unavailable; cannot establish all devices backing $PROJECTS_MOUNT." || return 1
                fi
            fi
            if (( projects_storage_unambiguous )); then
                PROJECTS_SAFE=1
                log "Protected mount: $PROJECTS_TARGET source=$PROJECTS_SOURCE device=$PROJECTS_DEVICE fs=$PROJECTS_FSTYPE"
            else
                PROJECTS_SAFE=0
                log "Protected mount validation failed; no planning or write operation may proceed."
            fi
        fi
    else
        PROJECTS_FINDMNT="not mounted or could not be identified by findmnt -M"
        PROJECTS_SOURCE="unknown"
        PROJECTS_TARGET="unknown"
        PROJECTS_FSTYPE="unknown"
        PROJECTS_OPTIONS="unknown"
        add_blocker "$PROJECTS_MOUNT is not mounted as an exact mountpoint. Stop and mount/identify it before planning or execution." || return 1
    fi

    # Build a physical-device guard list from /mnt/projects and the current OS/boot sources.
    GUARD_DEVICES=""
    PROJECTS_GUARD_DEVICES=""
    if (( PROJECTS_SAFE )); then
        local projects_ancestry projects_ancestry_rc guard_line
        projects_ancestry="$(get_ancestry "$PROJECTS_DEVICE")"
        projects_ancestry_rc=$?
        if (( projects_ancestry_rc != 0 )) || [[ -z "$projects_ancestry" ]]; then
            PROJECTS_SAFE=0
            add_blocker "Could not establish the full device ancestry of $PROJECTS_MOUNT." || return 1
        else
            while IFS= read -r guard_line; do
                [[ -n "$guard_line" ]] || continue
                if ! is_in_list "$guard_line" "$PROJECTS_GUARD_DEVICES"; then PROJECTS_GUARD_DEVICES+="${PROJECTS_GUARD_DEVICES:+$'\n'}$guard_line"; fi
                if ! is_in_list "$guard_line" "$GUARD_DEVICES"; then GUARD_DEVICES+="${GUARD_DEVICES:+$'\n'}$guard_line"; fi
            done <<< "$projects_ancestry"
        fi
    fi
    add_mount_ancestry_to_guards / || return 1
    add_mount_ancestry_to_guards /boot || return 1
    add_mount_ancestry_to_guards /boot/efi || return 1
    if (( SYSTEM_STORAGE_IDENTIFIED == 0 )); then
        add_blocker "At least one system/boot mount source could not be tied to a block device; destructive USB targeting will be disabled." || return 1
    fi

    log "===== Protected /mnt/projects device ancestry =====" || return 1
    if [[ -n "$PROJECTS_GUARD_DEVICES" ]]; then log "$PROJECTS_GUARD_DEVICES" || return 1; else log "No project guard devices established." || return 1; fi
    log "===== Protected project plus current OS/boot device ancestry =====" || return 1
    if [[ -n "$GUARD_DEVICES" ]]; then log "$GUARD_DEVICES" || return 1; else log "No guard devices established." || return 1; fi
    return 0
}

build_disk_plan() {
    local disk_rows disk_path disk_rm disk_tran disk_size disk_model disk_path_real parted_output parted_rc
    local table_type free_summary free_size free_start free_end free_bytes qualifies excluded_reason
    INTERNAL_DISKS_JSON='[]'
    FREE_CANDIDATES_JSON='[]'
    if (( PROJECTS_SAFE == 0 )); then
        log "Plan generation skipped because /mnt/projects safety conditions are not met."
        return 0
    fi
    if (( RHEL_IDENTIFIED == 0 )); then
        log "Plan generation skipped because RHEL identity was not positively established."
        return 0
    fi
    if (( JQ_AVAILABLE == 0 )); then
        log "Plan generation blocked because jq is unavailable."
        return 0
    fi
    if (( LVM_INVENTORY_COMPLETE == 0 )); then
        log "Plan generation blocked because detected LVM storage was not completely inventoried."
        return 0
    fi
    if ! command -v parted >/dev/null 2>&1; then
        PARTED_AVAILABLE=0
        add_blocker "parted is unavailable; no unallocated free-space claim will be made." || return 1
        return 0
    fi
    PARTED_AVAILABLE=1
    disk_rows="$(jq -r '.blockdevices[] | select(.type == "disk") | [.path, (if .rm == true or .rm == 1 then "1" else "0" end), (.tran // ""), (.size // "unknown"), (.model // "")] | @tsv' <<< "$LSBLK_JSON")"
    local query_rc=$?
    if (( query_rc != 0 )); then
        add_blocker "Could not query structured disk inventory with jq." || return 1
        return 0
    fi
    while IFS=$'\t' read -r disk_path disk_rm disk_tran disk_size disk_model; do
        [[ -n "$disk_path" ]] || continue
        disk_path_real="$(readlink -f -- "$disk_path" 2>/dev/null)"
        if [[ -z "$disk_path_real" || ! -b "$disk_path_real" ]]; then
            log "[SKIP] Disk path did not resolve to a block device: $disk_path"
            continue
        fi
        excluded_reason=""
        case "$disk_tran" in
            ata|sata|nvme) ;;
            *) excluded_reason="storage transport is not positively classified as an accepted internal-disk transport (RM=$disk_rm TRAN=${disk_tran:-unknown})" ;;
        esac
        if [[ "$disk_rm" != "0" ]]; then
            excluded_reason="device reports removable media (RM=$disk_rm)"
        elif [[ -n "$excluded_reason" ]]; then
            : # Fail closed when the transport is unknown or not on the explicit allowlist.
        elif is_in_list "$disk_path_real" "$PROJECTS_GUARD_DEVICES"; then
            excluded_reason="contains/backing device for /mnt/projects; excluded to protect the entire project storage device"
        fi
        if [[ -n "$excluded_reason" ]]; then
            log "Disk excluded from Kali candidate planning: $disk_path_real ($excluded_reason)"
            if (( JQ_AVAILABLE )); then
                INTERNAL_DISKS_JSON="$(jq -c --arg device "$disk_path_real" --arg size "$disk_size" --arg model "$disk_model" --arg transport "$disk_tran" --arg removable "$disk_rm" --arg reason "$excluded_reason" '. + [{device:$device,size:$size,model:$model,transport:$transport,removable:$removable,eligible_for_free_space_scan:false,reason:$reason}]' <<< "$INTERNAL_DISKS_JSON")"
                [[ $? -eq 0 ]] || { add_blocker "Failed to build disk inventory JSON." || return 1; }
            fi
            continue
        fi
        log "===== Read-only partition/free-space scan: $disk_path_real =====" || return 1
        parted_output="$(parted --script --machine "$disk_path_real" unit B print free 2>&1)"
        parted_rc=$?
        log "[CMD] parted --script --machine $disk_path_real unit B print free" || return 1
        if [[ -n "$parted_output" ]]; then log "$parted_output" || return 1; fi
        log "[RC] $parted_rc" || return 1
        if (( parted_rc != 0 )); then
            add_blocker "parted could not inspect $disk_path_real (rc=$parted_rc); no free space will be claimed for it." || return 1
            continue
        fi
        table_type="$(awk -F: 'NR==2 {gsub(/;.*/, "", $6); print $6}' <<< "$parted_output")"
        free_summary="$(awk -F: '$5 ~ /^free;?$/ { s=$4; st=$2; en=$3; gsub(/B|;/, "", s); gsub(/B|;/, "", st); gsub(/B|;/, "", en); if ((s+0) > max) { max=s+0; start=st; end=en } } END { if (max>0) printf "%.0f|%s|%s", max, start, end; else print "0||" }' <<< "$parted_output")"
        free_size="${free_summary%%|*}"
        free_start="${free_summary#*|}"
        free_end="${free_start#*|}"
        free_start="${free_start%%|*}"
        free_bytes="${free_size:-0}"
        qualifies=false
        if [[ "$free_bytes" =~ ^[0-9]+$ ]] && (( free_bytes >= KALI_MIN_FREE_BYTES )) && [[ "$table_type" == "gpt" || "$table_type" == "msdos" ]]; then
            qualifies=true
            FREE_CANDIDATES_JSON="$(jq -c --arg device "$disk_path_real" --arg size "$disk_size" --arg model "$disk_model" --arg table "$table_type" --arg start "$free_start" --arg end "$free_end" --argjson bytes "$free_bytes" --argjson threshold "$KALI_MIN_FREE_BYTES" '. + [{device:$device,size:$size,model:$model,partition_table:$table,largest_unallocated_extent_start_bytes:$start,largest_unallocated_extent_end_bytes:$end,largest_unallocated_extent_bytes:$bytes,largest_unallocated_extent_gib:($bytes/1073741824),required_minimum_bytes:$threshold,meets_space_threshold:true,execution_status:"manual_installer_review_required_no_disk_changes"}]' <<< "$FREE_CANDIDATES_JSON")"
            [[ $? -eq 0 ]] || { add_blocker "Failed to build free-space candidate JSON." || return 1; }
            log "POTENTIAL Kali candidate: $disk_path_real; largest free extent=$free_bytes bytes; table=$table_type; manual review only." || return 1
        else
            if [[ "$table_type" != "gpt" && "$table_type" != "msdos" ]]; then
                log "No candidate: partition table '$table_type' on $disk_path_real is not an affirmatively supported recognized table."
            else
                log "No candidate: largest confirmed unallocated extent on $disk_path_real is ${free_bytes} bytes; required ${KALI_MIN_FREE_BYTES}."
            fi
        fi
        INTERNAL_DISKS_JSON="$(jq -c --arg device "$disk_path_real" --arg size "$disk_size" --arg model "$disk_model" --arg transport "$disk_tran" --arg removable "$disk_rm" --arg table "$table_type" --argjson free_bytes "${free_bytes:-0}" --argjson qualifies "$qualifies" '. + [{device:$device,size:$size,model:$model,transport:$transport,removable:$removable,eligible_for_free_space_scan:true,partition_table:$table,largest_unallocated_extent_bytes:$free_bytes,meets_space_threshold:$qualifies,reason:(if $qualifies then "potential only; installation and bootloader impact still require manual review" else "no verified free extent meeting threshold" end)}]' <<< "$INTERNAL_DISKS_JSON")"
        [[ $? -eq 0 ]] || { add_blocker "Failed to build internal disk JSON." || return 1; }
    done <<< "$disk_rows"
    return 0
}

write_reports() {
    local host_name timestamp json_rc human_plan
    host_name="$(hostname -f 2>/dev/null)"
    if [[ -z "$host_name" ]]; then host_name="$(hostname 2>/dev/null)"; fi
    timestamp="$(date --iso-8601=seconds 2>/dev/null)"
    if [[ -z "$timestamp" ]]; then timestamp="unknown"; fi
    if (( JQ_AVAILABLE == 0 )); then
        log "Cannot create JSON report because jq is missing; raw log preserved at $LOG_FILE"
        return 0
    fi
    local blockers_json
    blockers_json="$(jq -Rn '[inputs | select(length>0)]' <<< "$INSPECTION_BLOCKERS")"
    if [[ -z "$blockers_json" ]]; then blockers_json='[]'; fi
    jq -n \
        --arg schema_version "1.0" \
        --arg script_version "$SCRIPT_VERSION" \
        --arg generated_at "$timestamp" \
        --arg hostname "$host_name" \
        --arg mode "$MODE" \
        --arg state_dir "$STATE_DIR" \
        --arg log_file "$LOG_FILE" \
        --arg projects_mount "$PROJECTS_MOUNT" \
        --arg projects_source "$PROJECTS_SOURCE" \
        --arg projects_target "$PROJECTS_TARGET" \
        --arg projects_fstype "$PROJECTS_FSTYPE" \
        --arg projects_options "$PROJECTS_OPTIONS" \
        --arg projects_device "$PROJECTS_DEVICE" \
        --arg projects_safe "$PROJECTS_SAFE" \
        --arg boot_mode "$UEFI_MODE" \
        --arg secure_boot "$SECURE_BOOT" \
        --arg rhel_release "$RHEL_RELEASE" \
        --arg os_release "$OS_RELEASE" \
        --argjson rhel_identified "$RHEL_IDENTIFIED" \
        --arg efibootmgr "$EFIBOOTMGR_OUTPUT" \
        --arg mokutil "$MOKUTIL_OUTPUT" \
        --arg grubby "$GRUBBY_OUTPUT" \
        --arg grubenv "$GRUBENV_OUTPUT" \
        --arg boot_mount "$BOOT_MOUNT_OUTPUT" \
        --arg efi_mount "$EFI_MOUNT_OUTPUT" \
        --arg pvs "$PVS_OUTPUT" \
        --arg vgs "$VGS_OUTPUT" \
        --arg lvs "$LVS_OUTPUT" \
        --argjson lvm_inventory_complete "$LVM_INVENTORY_COMPLETE" \
        --arg df_h "$DF_OUTPUT" \
        --arg lsblk_f "$LSBLK_F_JSON" \
        --arg projects_findmnt "$PROJECTS_FINDMNT" \
        --argjson internal_disks "$INTERNAL_DISKS_JSON" \
        --argjson free_candidates "$FREE_CANDIDATES_JSON" \
        --argjson blockers "$blockers_json" \
        --argjson lsblk_json "${LSBLK_JSON:-null}" \
        --argjson parted_available "$PARTED_AVAILABLE" \
        --argjson jq_available "$JQ_AVAILABLE" \
        --arg tails_guidance "$TAILS_GUIDANCE_URL" \
        --arg kali_guidance "$KALI_GUIDANCE_URL" \
        --arg kali_checksum_guidance "$KALI_CHECKSUM_GUIDANCE_URL" \
        --arg kali_iso_verification_status "$KALI_ISO_VERIFICATION_STATUS" \
        --arg kali_iso_path "$KALI_ISO_PATH" \
        --arg kali_iso_sha256 "$KALI_ISO_SHA256" \
        '{schema_version:$schema_version,script_version:$script_version,generated_at:$generated_at,host:$hostname,mode:$mode,artifacts:{state_dir:$state_dir,log_file:$log_file},inspection:{df_h:$df_h,lsblk_f:$lsblk_f,lsblk_json:$lsblk_json,rhel_release:$rhel_release,os_release:$os_release,rhel_identified:($rhel_identified==1),boot:{current_mode:$boot_mode,secure_boot:$secure_boot,efibootmgr:$efibootmgr,grubby_default_kernel:$grubby,grub2_editenv:$grubenv,boot_mount:$boot_mount,efi_mount:$efi_mount},lvm:{pvs:$pvs,vgs:$vgs,lvs:$lvs,inventory_complete:($lvm_inventory_complete==1)}},protected_mount:{mountpoint:$projects_mount,mounted:(($projects_safe|tonumber)==1),source:$projects_source,target:$projects_target,filesystem:$projects_fstype,options:$projects_options,block_device:$projects_device,findmnt_output:$projects_findmnt},planning:{parted_available:(($parted_available|tonumber)==1),jq_available:(($jq_available|tonumber)==1),min_contiguous_unallocated_bytes:32212254720,internal_disks:$internal_disks,potential_kali_targets:$free_candidates,kali_installation_automated:false,reason:"Free extents are read-only observations, not authorization. This script never partitions disks, installs Kali, modifies EFI entries, or installs a bootloader."},tails:{official_guidance:$tails_guidance,verified_image_required:true,ventoy_assumed_compatible:false,usb_write_requires_explicit_interactive_confirmation:true,internal_install_permitted:false},kali_iso_verification:{status:$kali_iso_verification_status,path:$kali_iso_path,sha256:$kali_iso_sha256},official_guidance:{kali_install:$kali_guidance,kali_image_verification:$kali_checksum_guidance},blockers:$blockers}' > "$REPORT_JSON"
    json_rc=$?
    if (( json_rc != 0 )); then
        log "FATAL: JSON report generation failed (rc=$json_rc)."
        return "$json_rc"
    fi
    if ! jq empty "$REPORT_JSON" >/dev/null 2>&1; then
        fail "generated JSON report failed jq validation: $REPORT_JSON" || return 1
    fi
    human_plan="HELL BOOTSTRAPPER PLAN
Generated: $timestamp
Host: $host_name
Mode: $MODE

SAFETY GATES
- RHEL positively identified: $RHEL_IDENTIFIED
- /mnt/projects mounted exactly: $PROJECTS_SAFE
- /mnt/projects source: $PROJECTS_SOURCE
- /mnt/projects filesystem: $PROJECTS_FSTYPE
- current boot mode: $UEFI_MODE
- Secure Boot: $SECURE_BOOT
- current RHEL release: $RHEL_RELEASE
- state directory: $STATE_DIR

KALI
- Minimum contiguous unallocated-space threshold: 30 GiB (planner threshold, not a promise that the installer will fit).
- Confirmed potential targets are listed in $REPORT_JSON.
- No partition resize/move/create/write is executed.
- No internal-disk installation is executed. A human must review the installer partition screen and bootloader plan.
- Do not shrink XFS. If room requires shrinking/moving any existing partition or volume, stop for manual preparation.
- Kali documentation says Secure Boot must be disabled; this script will not change Secure Boot or boot settings.
- Verify a local Kali installer image before booting it by passing --verify-kali-iso followed by the exact absolute path of the downloaded .iso.

TAILS
- Official Tails USB .img is used; ISO files are not accepted as a USB image by this writer.
- Tails official guidance calls for a USB stick of at least 8 GB; writer enforces 8,000,000,000 bytes of capacity.
- Official SHA-256 metadata is fetched from tails.net and the downloaded image hash is checked before any USB write.
- Ventoy compatibility is not assumed or claimed.
- USB writing is unavailable unless execute mode, explicit target, current image verification, removable+USB checks, no mounted descendants, and two exact confirmations all pass.
- No internal Tails installation is attempted.

REPORTS
- JSON: $REPORT_JSON
- Log: $LOG_FILE
- Plan: $PLAN_FILE

BLOCKERS
${INSPECTION_BLOCKERS:-None recorded.}"
    if ! printf '%s\n' "$human_plan" > "$PLAN_FILE"; then
        fail "could not write plan file: $PLAN_FILE" || return 1
    fi
    log "JSON report: $REPORT_JSON" || return 1
    log "Plan file: $PLAN_FILE" || return 1
    log "===== PLAN SUMMARY =====" || return 1
    log "$human_plan" || return 1
    return 0
}

validate_tails_metadata() {
    local metadata_file="$1" version url checksum size
    if ! command -v jq >/dev/null 2>&1; then fail "jq is required to validate Tails official metadata" || return 1; fi
    if ! jq -e '."product-name" == "Tails" and (.installations | type == "array" and length > 0)' "$metadata_file" >/dev/null 2>&1; then
        fail "downloaded metadata is not valid official Tails metadata" || return 1
    fi
    version="$(jq -r '.installations[0].version // empty' "$metadata_file")"
    url="$(jq -r '[.installations[]."installation-paths"[] | select(.type == "img") | ."target-files"[] | .url][0] // empty' "$metadata_file")"
    checksum="$(jq -r '[.installations[]."installation-paths"[] | select(.type == "img") | ."target-files"[] | .sha256][0] // empty' "$metadata_file")"
    size="$(jq -r '[.installations[]."installation-paths"[] | select(.type == "img") | ."target-files"[] | .size][0] // empty' "$metadata_file")"
    if [[ -z "$version" || "$url" != https://download.tails.net/* || "$url" != *.img || ! "$checksum" =~ ^[a-fA-F0-9]{64}$ || ! "$size" =~ ^[0-9]+$ ]]; then
        fail "Tails metadata fields failed host, image-extension, checksum, or size validation" || return 1
    fi
    TAILS_META_VERSION="$version"
    TAILS_META_URL="$url"
    TAILS_META_SHA256="${checksum,,}"
    TAILS_META_SIZE="$size"
    return 0
}


verify_kali_iso() {
    local iso_path iso_name sha_manifest sig_manifest key_file gnupg_home rc output fingerprints
    local expected_hash actual_hash expected_count
    command -v curl >/dev/null 2>&1 || { fail "curl is required for official Kali manifest/key retrieval" || return 1; }
    command -v gpg >/dev/null 2>&1 || { fail "gpg is required to authenticate the official Kali checksum manifest" || return 1; }
    command -v sha256sum >/dev/null 2>&1 || { fail "sha256sum is required to verify the Kali ISO" || return 1; }
    command -v awk >/dev/null 2>&1 || { fail "awk is required to parse the official Kali manifest" || return 1; }
    iso_path="$(realpath -e -- "$KALI_ISO_REQUESTED" 2>/dev/null)"
    if [[ -z "$iso_path" || ! -f "$iso_path" || "$iso_path" != *.iso ]]; then
        KALI_ISO_VERIFICATION_STATUS="failed: path is not an existing .iso file"
        KALI_ISO_PATH="$KALI_ISO_REQUESTED"
        fail "--verify-kali-iso must point to an existing regular .iso file" || return 1
    fi
    iso_name="$(basename -- "$iso_path")"
    sha_manifest="$(mktemp "$STATE_DIR/kali-SHA256SUMS.XXXXXX")" || { fail "cannot create temporary Kali manifest path" || return 1; }
    sig_manifest="$(mktemp "$STATE_DIR/kali-SHA256SUMS.gpg.XXXXXX")" || { fail "cannot create temporary Kali signature path" || return 1; }
    key_file="$(mktemp "$STATE_DIR/kali-archive-key.XXXXXX")" || { fail "cannot create temporary Kali key path" || return 1; }
    gnupg_home="$(mktemp -d "$STATE_DIR/kali-gnupg.XXXXXX")" || { fail "cannot create isolated temporary GPG home" || return 1; }
    if ! chmod 0700 -- "$gnupg_home"; then fail "could not restrict temporary GPG home permissions" || return 1; fi

    log "===== Verify local Kali ISO against the signed current official manifest =====" || return 1
    log "ISO path: $iso_path" || return 1
    log "Pinned signing fingerprint from current Kali verification guidance: $KALI_SIGNING_FINGERPRINT" || return 1
    log "[CMD] curl --fail --location --proto '=https' --proto-redir '=https' -o $key_file $KALI_SIGNING_KEY_URL" || return 1
    curl --fail --location --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 120 --output "$key_file" "$KALI_SIGNING_KEY_URL"
    rc=$?
    log "[RC] Kali key download: $rc" || return 1
    if (( rc != 0 )); then KALI_ISO_VERIFICATION_STATUS="failed: signing key download"; fail "official Kali signing key download failed" || return 1; fi

    log "[CMD] curl --fail --location --proto '=https' --proto-redir '=https' -o $sha_manifest $KALI_CHECKSUMS_URL" || return 1
    curl --fail --location --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 180 --output "$sha_manifest" "$KALI_CHECKSUMS_URL"
    rc=$?
    log "[RC] Kali manifest download: $rc" || return 1
    if (( rc != 0 )); then KALI_ISO_VERIFICATION_STATUS="failed: manifest download"; fail "official Kali SHA256SUMS manifest download failed" || return 1; fi

    log "[CMD] curl --fail --location --proto '=https' --proto-redir '=https' -o $sig_manifest ${KALI_CHECKSUMS_URL}.gpg" || return 1
    curl --fail --location --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 120 --output "$sig_manifest" "${KALI_CHECKSUMS_URL}.gpg"
    rc=$?
    log "[RC] Kali manifest signature download: $rc" || return 1
    if (( rc != 0 )); then KALI_ISO_VERIFICATION_STATUS="failed: manifest signature download"; fail "official Kali checksum signature download failed" || return 1; fi

    log "[CMD] gpg --homedir $gnupg_home --batch --import $key_file" || return 1
    output="$(gpg --homedir "$gnupg_home" --batch --import "$key_file" 2>&1)"
    rc=$?
    log "$output" || return 1
    log "[RC] GPG key import: $rc" || return 1
    if (( rc != 0 )); then KALI_ISO_VERIFICATION_STATUS="failed: key import"; fail "could not import Kali verification key" || return 1; fi
    fingerprints="$(gpg --homedir "$gnupg_home" --batch --with-colons --fingerprint 2>/dev/null | awk -F: '$1 == "fpr" {print toupper($10)}')"
    if ! is_in_list "$KALI_SIGNING_FINGERPRINT" "$fingerprints"; then
        KALI_ISO_VERIFICATION_STATUS="failed: signing key fingerprint mismatch"
        fail "imported Kali public key does not contain the expected published fingerprint $KALI_SIGNING_FINGERPRINT" || return 1
    fi

    log "[CMD] gpg --homedir $gnupg_home --batch --status-fd 1 --verify $sig_manifest $sha_manifest" || return 1
    output="$(gpg --homedir "$gnupg_home" --batch --status-fd 1 --verify "$sig_manifest" "$sha_manifest" 2>&1)"
    rc=$?
    log "$output" || return 1
    log "[RC] GPG manifest verification: $rc" || return 1
    if (( rc != 0 )) || ! awk -v fp="$KALI_SIGNING_FINGERPRINT" '$1 == "[GNUPG:]" && $2 == "VALIDSIG" {for (i=3; i<=NF; i++) if (toupper($i) == fp) ok=1} END {exit !ok}' <<< "$output"; then
        KALI_ISO_VERIFICATION_STATUS="failed: manifest signature was not authenticated by the pinned key"
        fail "Kali SHA256SUMS signature validation failed or did not match the pinned official fingerprint" || return 1
    fi

    expected_count="$(awk -v f="$iso_name" '($2 == f || ($2 ~ /^\*/ && substr($2, 2) == f)) {n++} END {print n+0}' "$sha_manifest")"
    if [[ "$expected_count" != "1" ]]; then
        KALI_ISO_VERIFICATION_STATUS="failed: ISO filename was not uniquely present in signed manifest"
        fail "the ISO filename '$iso_name' is not present exactly once in the authenticated current manifest; verify release/version and official download source" || return 1
    fi
    expected_hash="$(awk -v f="$iso_name" '($2 == f || ($2 ~ /^\*/ && substr($2, 2) == f)) {print tolower($1)}' "$sha_manifest")"
    if [[ ! "$expected_hash" =~ ^[a-f0-9]{64}$ ]]; then KALI_ISO_VERIFICATION_STATUS="failed: malformed manifest hash"; fail "manifest SHA-256 field was malformed" || return 1; fi
    log "[CMD] sha256sum $iso_path" || return 1
    actual_hash="$(sha256sum -- "$iso_path" 2>&1)"
    rc=$?
    log "$actual_hash" || return 1
    log "[RC] sha256sum: $rc" || return 1
    if (( rc != 0 )); then KALI_ISO_VERIFICATION_STATUS="failed: local SHA-256 computation"; fail "could not compute local Kali ISO SHA-256" || return 1; fi
    actual_hash="${actual_hash%% *}"
    actual_hash="${actual_hash,,}"
    if [[ "$actual_hash" != "$expected_hash" ]]; then
        KALI_ISO_VERIFICATION_STATUS="failed: local ISO checksum mismatch"
        KALI_ISO_PATH="$iso_path"
        KALI_ISO_SHA256="$actual_hash"
        fail "Kali ISO SHA-256 mismatch. Do not boot/use this ISO." || return 1
    fi

    KALI_ISO_VERIFIED=1
    KALI_ISO_VERIFICATION_STATUS="verified against authenticated official current manifest"
    KALI_ISO_PATH="$iso_path"
    KALI_ISO_SHA256="$actual_hash"
    log "SUCCESS: Kali ISO hash matches the authenticated official checksum manifest." || return 1
    log "Verified ISO SHA-256: $actual_hash" || return 1
    log "Verification files and the isolated GPG home are retained in the private state directory for audit." || return 1
    return 0
}

prepare_verified_tails_image() {
    local metadata_file metadata_tmp image_path image_tmp actual_hash actual_size rc
    command -v curl >/dev/null 2>&1 || { fail "curl is required to retrieve current official Tails metadata/image" || return 1; }
    command -v sha256sum >/dev/null 2>&1 || { fail "sha256sum is required to verify Tails image" || return 1; }
    command -v stat >/dev/null 2>&1 || { fail "stat is required to validate the official image size" || return 1; }
    metadata_file="$STATE_DIR/tails-latest.json"
    log "===== Retrieve official Tails metadata over HTTPS =====" || return 1
    log "[CMD] curl --fail --location --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 120 -o $metadata_file $TAILS_METADATA_URL" || return 1
    metadata_tmp="$(mktemp "$STATE_DIR/tails-metadata.XXXXXX")" || { fail "could not create metadata temporary file" || return 1; }
    curl --fail --location --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 120 --output "$metadata_tmp" "$TAILS_METADATA_URL"
    rc=$?
    log "[RC] curl metadata: $rc" || return 1
    if (( rc != 0 )); then rm -f -- "$metadata_tmp"; fail "official Tails metadata download failed" || return 1; fi
    if ! jq empty "$metadata_tmp" >/dev/null 2>&1; then rm -f -- "$metadata_tmp"; fail "Tails metadata is not valid JSON" || return 1; fi
    if ! mv -f -- "$metadata_tmp" "$metadata_file"; then rm -f -- "$metadata_tmp"; fail "could not store official Tails metadata" || return 1; fi
    if ! validate_tails_metadata "$metadata_file"; then return 1; fi
    log "Official Tails version: $TAILS_META_VERSION" || return 1
    log "Official image URL: $TAILS_META_URL" || return 1
    log "Official SHA-256: $TAILS_META_SHA256" || return 1
    log "Official image bytes: $TAILS_META_SIZE" || return 1

    if [[ -n "$TAILS_IMAGE_REQUESTED" ]]; then
        image_path="$(realpath -e -- "$TAILS_IMAGE_REQUESTED" 2>/dev/null)"
        if [[ -z "$image_path" || ! -f "$image_path" ]]; then fail "--image path does not exist as a regular file" || return 1; fi
    else
        image_path="$STATE_DIR/tails-amd64-${TAILS_META_VERSION}.img"
    fi
    if [[ -e "$image_path" ]]; then
        if [[ ! -f "$image_path" ]]; then fail "image path exists but is not a regular file: $image_path" || return 1; fi
        actual_size="$(stat -c '%s' -- "$image_path" 2>/dev/null)"
        if [[ "$actual_size" != "$TAILS_META_SIZE" ]]; then
            fail "existing image size does not match official metadata; it will not be overwritten: $image_path" || return 1
        fi
        actual_hash="$(sha256sum -- "$image_path" | awk '{print tolower($1)}')"
        if [[ "$actual_hash" != "$TAILS_META_SHA256" ]]; then
            fail "existing image checksum does not match official metadata; it will not be overwritten: $image_path" || return 1
        fi
        log "Reusing image already verified against current official metadata: $image_path" || return 1
    else
        if [[ -n "$TAILS_IMAGE_REQUESTED" ]]; then fail "requested image does not exist: $TAILS_IMAGE_REQUESTED" || return 1; fi
        image_tmp="$(mktemp "$STATE_DIR/tails-image.XXXXXX")" || { fail "could not create image temporary file" || return 1; }
        log "[CMD] curl --fail --location --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 1800 --output $image_tmp $TAILS_META_URL" || return 1
        curl --fail --location --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 1800 --output "$image_tmp" "$TAILS_META_URL"
        rc=$?
        log "[RC] curl image: $rc" || return 1
        if (( rc != 0 )); then rm -f -- "$image_tmp"; fail "official Tails image download failed" || return 1; fi
        actual_size="$(stat -c '%s' -- "$image_tmp" 2>/dev/null)"
        if [[ "$actual_size" != "$TAILS_META_SIZE" ]]; then rm -f -- "$image_tmp"; fail "downloaded image size differs from official metadata" || return 1; fi
        actual_hash="$(sha256sum -- "$image_tmp" | awk '{print tolower($1)}')"
        if [[ "$actual_hash" != "$TAILS_META_SHA256" ]]; then rm -f -- "$image_tmp"; fail "downloaded image SHA-256 differs from official metadata" || return 1; fi
        if ! mv -n -- "$image_tmp" "$image_path"; then rm -f -- "$image_tmp"; fail "could not store verified image without overwriting an existing file" || return 1; fi
        if [[ ! -f "$image_path" ]]; then rm -f -- "$image_tmp"; fail "verified image was not placed at expected path" || return 1; fi
        # Verify final destination again after no-clobber placement.
        actual_hash="$(sha256sum -- "$image_path" | awk '{print tolower($1)}')"
        if [[ "$actual_hash" != "$TAILS_META_SHA256" ]]; then fail "stored image failed final SHA-256 validation" || return 1; fi
        log "Downloaded and verified official Tails image: $image_path" || return 1
    fi
    TAILS_IMAGE_VERIFIED_PATH="$image_path"
    TAILS_IMAGE_VERIFIED_SHA256="$TAILS_META_SHA256"
    TAILS_IMAGE_VERIFIED_BYTES="$TAILS_META_SIZE"
    return 0
}

confirm_exact() {
    local expected="$1" prompt="$2" answer
    if [[ ! -t 0 || ! -t 1 ]]; then
        fail "destructive confirmation requires an interactive terminal; stdin/stdout are not both TTYs" || return 1
    fi
    printf '\n%s\nType exactly: %s\n> ' "$prompt" "$expected"
    IFS= read -r answer
    if [[ "$answer" != "$expected" ]]; then
        fail "confirmation did not match exactly; no write performed" || return 1
    fi
    return 0
}

write_tails_to_usb() {
    local device device_real type tran rm size model child_mounts disk_json tree_has_mounts protect_line image_size actual_head_hash
    if [[ "$MODE" != "execute" ]]; then fail "USB writer cannot run outside execute mode" || return 1; fi
    if (( PROJECTS_SAFE == 0 )); then fail "$PROJECTS_MOUNT safety gate did not pass" || return 1; fi
    if (( SYSTEM_STORAGE_IDENTIFIED == 0 )); then fail "current OS/boot storage ancestry could not be verified" || return 1; fi
    if (( EUID != 0 )); then fail "USB writing requires root; rerun with sudo after reviewing the plan" || return 1; fi
    if [[ ! -t 0 || ! -t 1 ]]; then fail "USB writing requires an interactive terminal" || return 1; fi
    device="$TAILS_TARGET_REQUESTED"
    if [[ "$device" != /dev/* ]]; then fail "USB target must be a canonical /dev/... block-device path" || return 1; fi
    device_real="$(readlink -f -- "$device" 2>/dev/null)"
    if [[ -z "$device_real" || ! -b "$device_real" ]]; then fail "target is not an existing block device: $device" || return 1; fi
    if [[ "$device" != "$device_real" ]]; then
        fail "target path must be canonical. Supplied '$device', canonical path is '$device_real'. Rerun with the canonical path after review." || return 1
    fi
    type="$(lsblk -dnro TYPE -- "$device_real" 2>/dev/null)"
    tran="$(lsblk -dnro TRAN -- "$device_real" 2>/dev/null)"
    rm="$(lsblk -dnro RM -- "$device_real" 2>/dev/null)"
    size="$(lsblk -dnro SIZE -- "$device_real" 2>/dev/null)"
    model="$(lsblk -dnro MODEL -- "$device_real" 2>/dev/null)"
    if [[ "$type" != "disk" ]]; then fail "target must be a whole disk (TYPE=disk), not a partition or mapper device; detected TYPE=$type" || return 1; fi
    if [[ "$tran" != "usb" || "$rm" != "1" ]]; then
        fail "target must positively report TRAN=usb and RM=1; detected TRAN='$tran' RM='$rm'. No fallback/guessing is allowed." || return 1
    fi
    tree_has_mounts="$(lsblk -J -o PATH,TYPE,MOUNTPOINTS -- "$device_real" 2>/dev/null | jq -er '[.. | objects | (.mountpoints // [])[]? | select(. != null and . != "")] | length == 0' 2>/dev/null)"
    if [[ "$tree_has_mounts" != "true" ]]; then fail "target or a descendant has a mountpoint, or mount-state could not be parsed; unmount/review manually and rerun" || return 1; fi

    # Reject any target disk that backs /mnt/projects, /, /boot, or /boot/efi.
    for protect_line in $GUARD_DEVICES; do
        if [[ "$protect_line" == "$device_real" ]]; then
            fail "target is a protected device backing /mnt/projects or the installed OS/boot; refusing write" || return 1
        fi
    done
    # Reverse ancestry checks catch stacked devices when the requested target is a parent disk.
    for protect_line in "$PROJECTS_DEVICE"; do
        if [[ -n "$protect_line" ]]; then
            local ancestry
            ancestry="$(get_ancestry "$protect_line")"
            if [[ $? -ne 0 ]] || is_in_list "$device_real" "$ancestry"; then
                fail "target intersects the protected /mnt/projects storage ancestry; refusing write" || return 1
            fi
        fi
    done

    if ! prepare_verified_tails_image; then return 1; fi
    image_size="$TAILS_IMAGE_VERIFIED_BYTES"
    if [[ ! "$image_size" =~ ^[0-9]+$ ]] || (( image_size < 1 )); then fail "verified image size is invalid" || return 1; fi
    if ! blockdev --getsize64 "$device_real" >/dev/null 2>&1; then fail "cannot positively inspect target capacity with blockdev" || return 1; fi
    local device_bytes
    device_bytes="$(blockdev --getsize64 "$device_real" 2>/dev/null)"
    if [[ ! "$device_bytes" =~ ^[0-9]+$ ]] || (( device_bytes < image_size )); then fail "USB target capacity is less than the verified Tails image size" || return 1; fi
    if (( device_bytes < TAILS_MIN_USB_BYTES )); then fail "official Tails guidance requires an 8 GB minimum USB stick; detected capacity is below 8,000,000,000 bytes" || return 1; fi

    log "" || return 1
    log "==================== DESTRUCTIVE USB WRITE REVIEW ====================" || return 1
    log "Target device: $device_real" || return 1
    log "Transport: $tran ; Removable: $rm ; Type: $type" || return 1
    log "Model: ${model:-unknown}; capacity: $size (${device_bytes} bytes)" || return 1
    log "Verified source image: $TAILS_IMAGE_VERIFIED_PATH" || return 1
    log "Image SHA-256: $TAILS_IMAGE_VERIFIED_SHA256" || return 1
    log "Image size: $image_size bytes" || return 1
    log "Exact write command to be executed:" || return 1
    log "dd if=$(printf '%q' "$TAILS_IMAGE_VERIFIED_PATH") of=$(printf '%q' "$device_real") bs=16M conv=fsync status=progress" || return 1
    log "Impact: overwrites the USB device from byte zero, destroys its existing partition table/filesystems/data, and writes the verified Tails USB image. No rollback is available from this script." || return 1
    log "Protected target: $PROJECTS_MOUNT source=$PROJECTS_SOURCE; project backing disk and OS/boot backing disks are excluded." || return 1
    log "The script does not change UEFI entries, Secure Boot, internal disks, or install Tails internally." || return 1
    log "======================================================================" || return 1

    if ! confirm_exact "ERASE $device_real" "CONFIRMATION 1 OF 2: this action destroys all data on the displayed USB target."; then return 1; fi
    if ! confirm_exact "WRITE VERIFIED TAILS IMAGE $TAILS_IMAGE_VERIFIED_PATH TO $device_real" "CONFIRMATION 2 OF 2: final authorization for the exact verified image and USB target shown above."; then return 1; fi

    log "[DESTRUCTIVE CMD] dd if=$(printf '%q' "$TAILS_IMAGE_VERIFIED_PATH") of=$(printf '%q' "$device_real") bs=16M conv=fsync status=progress" || return 1
    dd if="$TAILS_IMAGE_VERIFIED_PATH" of="$device_real" bs=16M conv=fsync status=progress
    local dd_rc=$?
    log "[RC] dd: $dd_rc" || return 1
    if (( dd_rc != 0 )); then fail "dd failed; USB may be partially written. Do not assume it is bootable." || return 1; fi
    log "[CMD] sync" || return 1
    sync
    local sync_rc=$?
    log "[RC] sync: $sync_rc" || return 1
    if (( sync_rc != 0 )); then fail "sync failed after write; do not remove target until storage state is reviewed" || return 1; fi
    log "[CMD] cmp -n $image_size $TAILS_IMAGE_VERIFIED_PATH $device_real" || return 1
    cmp -n "$image_size" "$TAILS_IMAGE_VERIFIED_PATH" "$device_real"
    local cmp_rc=$?
    log "[RC] cmp: $cmp_rc" || return 1
    if (( cmp_rc != 0 )); then fail "read-back comparison failed; do not assume USB is bootable" || return 1; fi
    log "SUCCESS: the target's initial $image_size bytes exactly match the verified Tails .img image." || return 1
    log "Next: use the firmware's one-time boot menu to try the USB. Ventoy compatibility is not claimed." || return 1
    return 0
}

main() {
    local arg_rc
    parse_args "$@"
    arg_rc=$?
    if (( arg_rc == 2 )); then return 0; fi
    if (( arg_rc != 0 )); then return 2; fi
    if ! preflight_storage_guard; then
        printf 'STOP: storage/state preflight failed. Resolve the reported blocker and rerun; no state files, partitions, filesystems, bootloader files, EFI entries, or firmware settings were changed.\n' >&2
        return 2
    fi
    if ! setup_state_dir; then return 2; fi
    log "===== STARTUP: inspect current machine; no changes to disks or boot behavior =====" || return 2
    if ! inspect_system; then log "Inspection stopped after a critical command/reporting failure." || return 2; fi
    if (( VERIFY_KALI_ISO )); then
        if ! verify_kali_iso; then
            if [[ "$KALI_ISO_VERIFICATION_STATUS" == "not requested" ]]; then KALI_ISO_VERIFICATION_STATUS="failed; inspect log for details"; fi
            add_blocker "Requested Kali ISO verification did not pass. Do not use the specified ISO." || return 2
        fi
    fi
    if ! build_disk_plan; then log "Disk planning stopped after a critical command/reporting failure." || return 2; fi
    if ! write_reports; then return 2; fi

    if (( PROJECTS_SAFE == 0 )); then
        log "STOP: /mnt/projects must be mounted and identified unambiguously before any planning/execute path may proceed." || return 2
        log "No disk or bootloader modification was attempted." || return 2
        return 2
    fi
    if (( RHEL_IDENTIFIED == 0 )); then
        log "STOP: current RHEL installation was not positively identified; no candidate plan or execute path may proceed." || return 2
        log "No disk or bootloader modification was attempted." || return 2
        return 2
    fi
    if (( VERIFY_KALI_ISO )) && (( KALI_ISO_VERIFIED == 0 )); then
        log "STOP: requested Kali ISO verification did not pass. Do not use or boot that ISO." || return 2
        return 2
    fi

    if [[ "$MODE" == "inspect" ]]; then
        log "Inspection complete. No disk writes, installs, bootloader changes, or firmware changes were performed." || return 0
        return 0
    fi
    if [[ "$MODE" == "plan" ]]; then
        log "Planning complete. No disk writes, installs, bootloader changes, or firmware changes were performed." || return 0
        if (( PREPARE_TAILS )); then
            log "NOTE: --prepare-tails has no effect outside execute mode in this build; rerun with execute --prepare-tails after reviewing the plan." || return 0
        fi
        return 0
    fi
    if [[ "$MODE" == "execute" ]]; then
        if (( WRITE_TAILS_USB )); then
            if ! write_tails_to_usb; then return 2; fi
        elif (( PREPARE_TAILS )); then
            if ! prepare_verified_tails_image; then return 2; fi
            log "Verified Tails image prepared; no device was written. Image: $TAILS_IMAGE_VERIFIED_PATH" || return 2
        else
            log "Execute mode performed inspection/planning only. No actionable write flag was supplied." || return 0
        fi
        return 0
    fi
    fail "internal error: unsupported mode $MODE" || return 2
}

main "$@"
