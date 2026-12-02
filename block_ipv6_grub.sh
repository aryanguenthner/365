#!/usr/bin/env bash

GRUB_FILE="/etc/default/grub"
PARAM="ipv6.disable=1"

# Ensure the script is run as root
if [[ $EUID -ne 0 ]]; then
    echo "[!] Error: Please run this script as root (e.g., sudo ./block_ipv6_grub.sh)"
    exit 1
fi

# Verify GRUB config exists
if [[ ! -f "$GRUB_FILE" ]]; then
    echo "[!] Error: $GRUB_FILE not found."
    exit 1
fi

echo "[*] Checking $GRUB_FILE for '$PARAM'..."

# Check if ipv6.disable=1 already exists on an uncommented GRUB_CMDLINE_LINUX* line
if grep -Eq "^GRUB_CMDLINE_LINUX(_DEFAULT)?=.*\b${PARAM}\b" "$GRUB_FILE"; then
    echo "[+] Status: '$PARAM' is ALREADY configured in $GRUB_FILE. Skipping modification."
    echo "--- Current GRUB Kernel Lines ---"
    grep -E "^GRUB_CMDLINE_LINUX" "$GRUB_FILE"
    echo "---------------------------------"
    exit 0
fi

echo "[*] '$PARAM' not found. Creating backup and updating GRUB configuration..."

# Create a timestamped backup
BACKUP_FILE="${GRUB_FILE}.bak.$(date +%Y%m%d_%H%M%S)"
cp "$GRUB_FILE" "$BACKUP_FILE"
echo "[+] Backup saved to: $BACKUP_FILE"

# Append ipv6.disable=1 inside the quotes of GRUB_CMDLINE_LINUX_DEFAULT
if grep -Eq '^GRUB_CMDLINE_LINUX_DEFAULT="' "$GRUB_FILE"; then
    sed -i -E "s/^(GRUB_CMDLINE_LINUX_DEFAULT=\"[^\"]*)\"/\1 ${PARAM}\"/" "$GRUB_FILE"
    # Clean up any accidental double spaces
    sed -i -E 's/GRUB_CMDLINE_LINUX_DEFAULT=" /GRUB_CMDLINE_LINUX_DEFAULT="/' "$GRUB_FILE"
else
    echo "GRUB_CMDLINE_LINUX_DEFAULT=\"${PARAM}\"" >> "$GRUB_FILE"
fi

echo "--- Updated GRUB Kernel Lines ---"
grep -E "^GRUB_CMDLINE_LINUX" "$GRUB_FILE"
echo "---------------------------------"

echo "[*] Running update-grub..."
if update-grub; then
    echo "[+] Success: GRUB updated successfully."
    echo "[!] Action Required: Reboot your system ('reboot') for the kernel parameter to take effect."
else
    echo "[!] Error: update-grub failed. Restoring backup from $BACKUP_FILE..."
    cp "$BACKUP_FILE" "$GRUB_FILE"
    exit 1
fi
