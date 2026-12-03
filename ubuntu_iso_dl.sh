#!/usr/bin/env bash
#!/usr/bin/env bash
sudo apt update
sudo apt install curl -y
set -e

# Ensure required tools exist
for cmd in curl wget grep sort; do
    if ! command -v $cmd >/dev/null 2>&1; then
        echo "Missing $cmd — installing..."
        sudo apt update && sudo apt install -y $cmd
    fi
done

set -e

# ===== CONFIG =====
BASE_URL="https://cdimage.ubuntu.com"
DOWNLOAD_DIR="."
FLAVORS=(
  "ubuntu"
  "kubuntu"
  "xubuntu"
  "lubuntu"
  "ubuntu-mate"
  "ubuntu-budgie"
  "ubuntu-studio"
  "ubuntu-cinnamon"
  "ubuntu-unity"
  "edubuntu"
)

# ===== SETUP =====
mkdir -p "$DOWNLOAD_DIR"
cd "$DOWNLOAD_DIR"

echo "Downloading latest Ubuntu ISOs..."

for flavor in "${FLAVORS[@]}"; do
    echo "Checking $flavor..."

    # Get latest release folder (e.g., 24.04.1, 26.04)
    LATEST=$(curl -s "${BASE_URL}/${flavor}/releases/" \
        | grep -Eo '[0-9]{2}\.[0-9]{2}(\.[0-9]+)?/' \
        | sort -V \
        | tail -n 1)

    if [[ -z "$LATEST" ]]; then
        echo "Skipping $flavor (no release found)"
        continue
    fi

    ISO_URL="${BASE_URL}/${flavor}/releases/${LATEST}release/"

    # Find ISO filename
    ISO_NAME=$(curl -s "$ISO_URL" | grep -Eo "${flavor}.*desktop-amd64.iso" | head -n 1)

    if [[ -z "$ISO_NAME" ]]; then
        echo "No ISO found for $flavor"
        continue
    fi

    echo "Downloading $ISO_NAME..."
    wget -nc "${ISO_URL}${ISO_NAME}"

    # ===== CLEAN OLD ISOs =====
    echo "Cleaning old ISOs for $flavor..."
    ls ${flavor}*-desktop-amd64.iso 2>/dev/null | grep -v "$ISO_NAME" | xargs -r rm -f

done

echo "Done."
