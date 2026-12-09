#!/bin/bash
# Persistent outbound kill switch for a standalone Linux WireGuard client.
# Run on the client from its LOCAL console, not over SSH.
set -euo pipefail

UNIT=wg-killswitch.service
UNITFILE=/etc/systemd/system/$UNIT
RULES=/etc/wireguard/wg-killswitch.nft
CONF=/etc/wireguard/wg0.conf
TABLE=wg_killswitch

[[ $EUID -eq 0 ]] || { echo "Run with sudo." >&2; exit 1; }

case "${1:-}" in
status)
    systemctl is-enabled "$UNIT" || true
    systemctl is-active "$UNIT" || true
    nft list table inet "$TABLE"
    exit
    ;;
off)
    [[ -f $UNITFILE && -f $RULES ]] || { echo "Our kill switch is not installed." >&2; exit 1; }
    # Keep rules in place until the service is disabled.
    systemctl disable --now "$UNIT"
    if nft list table inet "$TABLE" >/dev/null 2>&1; then
        nft delete table inet "$TABLE"
    fi
    echo "Kill switch OFF. Direct internet traffic is now possible."
    exit
    ;;
on)
    [[ -f $UNITFILE && -f $RULES ]] || { echo "Install first." >&2; exit 1; }
    nft -c -f "$RULES"
    systemctl enable "$UNIT"
    systemctl restart "$UNIT"
    nft list table inet "$TABLE" >/dev/null
    echo "Kill switch ON."
    exit
    ;;
install) ;;
*) echo "Usage: sudo bash $0 {install|on|off|status}"; exit 1 ;;
esac

[[ -f $CONF ]] || { echo "Missing client configuration: $CONF" >&2; exit 1; }
wg show wg0 >/dev/null 2>&1 || { echo "Start wg0 and verify VPN access first." >&2; exit 1; }
[[ ! -e $RULES && ! -e $UNITFILE ]] || { echo "Already installed; use on/off/status." >&2; exit 1; }

# Only the single numeric IPv4 endpoint is supported in this version.
ENDPOINT=$(awk -F= '/^[[:space:]]*Endpoint[[:space:]]*=/ {gsub(/[[:space:]]/,"",$2); print $2}' "$CONF")
[[ $ENDPOINT =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}:[0-9]{1,5}$ ]] || {
    echo "Expected exactly one numeric IPv4 endpoint in wg0.conf." >&2; exit 1;
}
IP=${ENDPOINT%:*}
PORT=${ENDPOINT##*:}
IFS=. read -r -a OCTETS <<< "$IP"
for o in "${OCTETS[@]}"; do
    (( 10#$o <= 255 )) && [[ $o == "$((10#$o))" ]] || { echo "Invalid endpoint IP." >&2; exit 1; }
done
(( 10#$PORT >= 1 && 10#$PORT <= 65535 )) || { echo "Invalid endpoint port." >&2; exit 1; }
PORT=$((10#$PORT))

echo "VPN endpoint: $IP:$PORT"
echo "WARNING: Direct internet, IPv6 outside wg0, LAN access and forwarded traffic will be blocked."
echo "DHCPv4 and UDP to the WireGuard endpoint are allowed."
echo "Use a local keyboard/monitor; SSH to this client may be disconnected."
read -r -p "Type YES to install: " ANSWER </dev/tty
[[ $ANSWER == YES ]] || { echo "Cancelled."; exit 1; }

if ! command -v nft >/dev/null; then
    apt-get update
    apt-get install -y nftables
fi

# Avoid competing firewall managers which may flush our rules.
for svc in nftables.service ufw.service firewalld.service; do
    if systemctl is-active --quiet "$svc" || systemctl is-enabled --quiet "$svc" 2>/dev/null; then
        echo "Existing firewall service: $svc. Review it before installing." >&2
        exit 1
    fi
done
if nft list table inet "$TABLE" >/dev/null 2>&1; then
    echo "Firewall table already exists; refusing to overwrite." >&2
    exit 1
fi

umask 077
WORK=$(mktemp -d)
ROLLBACK=1
cleanup() {
    rc=$?
    if (( ROLLBACK )); then
        systemctl disable --now "$UNIT" >/dev/null 2>&1 || true
        nft delete table inet "$TABLE" >/dev/null 2>&1 || true
        rm -f -- "$UNITFILE" "$RULES"
        systemctl daemon-reload || true
    fi
    rm -rf -- "$WORK"
    exit "$rc"
}
trap cleanup EXIT

# Atomic batch: only our table is modified; no global flush.
cat > "$WORK/rules.nft" <<NFT
add table inet $TABLE
flush table inet $TABLE
table inet $TABLE {
    chain output {
        type filter hook output priority filter; policy drop;
        oifname "lo" accept
        oifname "wg0" accept
        ip daddr $IP udp dport $PORT accept
        meta nfproto ipv4 udp sport 68 udp dport 67 accept
        counter drop
    }
    chain forward {
        type filter hook forward priority filter; policy drop;
    }
}
NFT

NFTBIN=$(command -v nft)
cat > "$WORK/service" <<SERVICE
[Unit]
Description=WireGuard client outbound kill switch
DefaultDependencies=no
After=local-fs.target systemd-modules-load.service
Wants=network-pre.target
Before=network-pre.target NetworkManager.service systemd-networkd.service dhcpcd.service networking.service wg-quick@wg0.service shutdown.target
Conflicts=shutdown.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$NFTBIN -f $RULES

[Install]
WantedBy=multi-user.target
SERVICE

nft -c -f "$WORK/rules.nft"
install -o root -g root -m 600 "$WORK/rules.nft" "$RULES"
install -o root -g root -m 644 "$WORK/service" "$UNITFILE"
systemctl daemon-reload
systemctl enable --now "$UNIT"
nft list table inet "$TABLE" >/dev/null
ROLLBACK=0
echo "Kill switch installed and enabled."
echo "Emergency disable: sudo bash $0 off"
