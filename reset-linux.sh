#!/bin/bash
# Remove only the configuration created by our Linux client installers.
# Run on the client from its local console. Never run on the VPN server.
set -euo pipefail

CONF=/etc/wireguard/wg0.conf
RULES=/etc/wireguard/wg-killswitch.nft
UNIT=wg-killswitch.service
UNITFILE=/etc/systemd/system/$UNIT
VPNUNIT=wg-quick@wg0.service

[[ $EUID -eq 0 ]] || { echo "Run with sudo." >&2; exit 1; }
if [[ -f $CONF ]]; then
    if ! grep -Eq '^[[:space:]]*Endpoint[[:space:]]*=' "$CONF" ||
        grep -Eq '^[[:space:]]*ListenPort[[:space:]]*=' "$CONF"; then
        echo "This does not look like our Linux client configuration. Aborting." >&2
        exit 1
    fi
elif ip link show wg0 >/dev/null 2>&1; then
    echo "wg0 exists without our configuration. Aborting." >&2
    exit 1
fi

echo "This deletes the local VPN configuration and its private key and PSK."
echo "It also removes our kill switch; direct internet access will be restored."
echo "Use a local console. No other VPN profiles or firewall tables are removed."
read -r -p "Type RESET to continue: " ANSWER </dev/tty
[[ $ANSWER == RESET ]] || { echo "Cancelled."; exit 1; }

echo "[1/4] Stopping and disabling WireGuard..."
if [[ -f $CONF ]]; then
    systemctl disable --now "$VPNUNIT"
    if ip link show wg0 >/dev/null 2>&1; then
        wg-quick down wg0
    fi
fi
if ip link show wg0 >/dev/null 2>&1; then
    echo "wg0 still exists. Configuration has not been deleted." >&2
    exit 1
fi

echo "[2/4] Removing our kill switch..."
if [[ -f $UNITFILE ]]; then
    systemctl disable --now "$UNIT"
fi
if command -v nft >/dev/null; then
    if nft list table inet wg_killswitch >/dev/null 2>&1; then
        nft delete table inet wg_killswitch
    fi
fi
rm -f -- "$UNITFILE" "$RULES"
systemctl daemon-reload

echo "[3/4] Removing the old client configuration..."
rm -f -- "$CONF"

echo "[4/4] Checking cleanup..."
[[ ! -e $CONF && ! -e $RULES && ! -e $UNITFILE ]]
if command -v nft >/dev/null && nft list table inet wg_killswitch >/dev/null 2>&1; then
    echo "Kill switch table still exists." >&2
    exit 1
fi
echo "Client configuration removed. Direct internet is no longer blocked by our VPN."
echo "Packages, Git repository, other network settings and SSH trust records were kept."
echo "After reinstalling the VPS, verify its new SSH host key before reconnecting."
