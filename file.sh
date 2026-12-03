#!/usr/bin/env bash
set -euo pipefail

# Edit these:
LOG_BEFORE="/tmp/reboot_before.log"
LOG_AFTER="/tmp/reboot_after.log"

# ---- BEFORE REBOOT ----
# Put whatever you want here
{
  echo "===== BEFORE REBOOT @ $(date -Is) ====="
  echo "User: $(id -un)"
  echo "Uptime: $(cut -d. -f1 /proc/uptime 2>/dev/null || true)"
  echo
  echo "Running: "
  ps -eo pid,cmd --sort=pid | tail -n 20
  echo
} | tee "$LOG_BEFORE"

# Use a flag file to detect "after reboot" state
FLAG="/tmp/reboot_flag"
echo "reboot pending @ $(date -Is)" > "$FLAG"

echo "Rebooting..."
sync
reboot

# ---- AFTER REBOOT ----
# This part will run ONLY if you set this script to run at startup (e.g., systemd service or cron @reboot).
# Put it in startup hook; do not rely on reaching it after reboot.
if [[ -f "$FLAG" ]]; then
  rm -f "$FLAG"
  {
    echo "===== AFTER REBOOT @ $(date -Is) ====="
    echo "User: $(id -un)"
    echo "Uptime: $(cut -d. -f1 /proc/uptime 2>/dev/null || true)"
    echo
    echo "Running: "
    ps -eo pid,cmd --sort=pid | tail -n 20
    echo
  } | tee -a "$LOG_AFTER"
fi
