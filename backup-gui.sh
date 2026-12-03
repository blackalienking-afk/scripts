#!/bin/bash
cd ~ || exit 1

CHOICES=$(whiptail --title "Home Backup (TUI)" --checklist \
"Select folders to sync (Space to toggle, Enter to start):" 18 65 8 \
"Desktop" "" ON \
"Documents" "" ON \
"Downloads" "" OFF \
"Music" "" ON \
"Pictures" "" ON \
"Videos" "" ON \
"Public" "" OFF \
"Templates" "" OFF 3>&1 1>&2 2>&3)

[ -z "$CHOICES" ] && exit 0
eval "TARGETS=($CHOICES)"

TOTAL=$(find "${TARGETS[@]}" -not -path '*/.*' -not -name "*.iso" 2>/dev/null | wc -l)
[ "$TOTAL" -eq 0 ] && TOTAL=1

zip -1 \
  --no-compress .jpg:.jpeg:.png:.mp4:.mkv:.mp3:.zip:.gz \
  --recurse-paths \
  --filesync \
  --symlinks \
  myarchive.zip \
  "${TARGETS[@]}" \
  --exclude ".*" "*/.*" "*.iso" | \
awk -v total="$TOTAL" '{
  pct = int((NR / total) * 100);
  if (pct > 100) pct = 100;
  print pct;
  fflush();
}' | whiptail --gauge "Syncing files to myarchive.zip..." 8 65 0
