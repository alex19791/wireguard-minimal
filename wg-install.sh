#!/bin/bash
# Minimal WireGuard IPv4 gateway for Ubuntu/Debian with kernel WireGuard.
# Run as root only after reviewing the source and firewall rules.
set -euo pipefail

WAN=""
VPN="wg0"
PORT="51820"
SUBNET="10.77.0.0/24"
ADDRESS="10.77.0.1/24"
CONF="/etc/wireguard/${VPN}.conf"
SYSCTL="/etc/sysctl.d/90-wireguard.conf"

if [[ $EUID -ne 0 ]]; then
    echo "Run this script as root." >&2
    exit 1
fi
if [[ -e "$CONF" || -e "$SYSCTL" ]]; then
    echo "Configuration already exists; refusing to overwrite." >&2
    exit 1
fi
# Ask the local routing table; no network request is made.
WAN=$(ip -4 route get 1.1.1.1 | awk 'NR==1 {for(i=1;i<NF;i++) if($i=="dev") {print $(i+1); break}}')
if [[ ! $WAN =~ ^[a-zA-Z0-9_.-]{1,15}$ || $WAN == "$VPN" || $WAN == lo ]]; then
    echo "Could not safely detect the WAN interface." >&2
    exit 1
fi
echo "Detected WAN interface: $WAN"
if ! ip link show "$WAN" >/dev/null 2>&1; then
    echo "Network interface not found: $WAN" >&2
    exit 1
fi
if ip link show "$VPN" >/dev/null 2>&1; then
    echo "VPN interface already exists." >&2
    exit 1
fi

apt-get update
apt-get install -y wireguard iptables

umask 077
install -d -m 700 /etc/wireguard
PRIVATE_KEY=$(wg genkey)
PUBLIC_KEY=$(printf '%s\n' "$PRIVATE_KEY" | wg pubkey)

printf '%s\n' 'net.ipv4.ip_forward = 1' > "$SYSCTL"
sysctl -p "$SYSCTL"

cat > "$CONF" <<CONFIG
[Interface]
Address = $ADDRESS
ListenPort = $PORT
PrivateKey = $PRIVATE_KEY

PostUp = iptables -w -A INPUT -i $WAN -p udp --dport $PORT -j ACCEPT
PostUp = iptables -w -A FORWARD -i %i -o $WAN -s $SUBNET -j ACCEPT
PostUp = iptables -w -A FORWARD -i $WAN -o %i -d $SUBNET -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
PostUp = iptables -w -t nat -A POSTROUTING -s $SUBNET -o $WAN -j MASQUERADE

PostDown = iptables -w -D INPUT -i $WAN -p udp --dport $PORT -j ACCEPT
PostDown = iptables -w -D FORWARD -i %i -o $WAN -s $SUBNET -j ACCEPT
PostDown = iptables -w -D FORWARD -i $WAN -o %i -d $SUBNET -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
PostDown = iptables -w -t nat -D POSTROUTING -s $SUBNET -o $WAN -j MASQUERADE
CONFIG
chmod 600 "$CONF"
unset PRIVATE_KEY

systemctl enable --now "wg-quick@${VPN}"

printf '\nWireGuard installation completed.\nServer public key: %s\nUDP port: %s\nVPN address: %s\n' "$PUBLIC_KEY" "$PORT" "$ADDRESS"
