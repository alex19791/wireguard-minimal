#!/bin/bash
# Add one peer to the existing wg0 server. Public key and host number
# are arguments; the optional shared secret is read from standard input.
set -euo pipefail
umask 077

[[ $EUID -eq 0 ]] || { echo "Run as root." >&2; exit 1; }
[[ $# -eq 2 ]] || { echo "Usage: wg-client-add.sh PUBLIC_KEY HOST_NUMBER" >&2; exit 1; }
PUB=$1
HOST=$2
[[ $PUB =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo "Invalid public key." >&2; exit 1; }
[[ $HOST =~ ^[0-9]{1,3}$ ]] && (( 10#$HOST >= 2 && 10#$HOST <= 254 )) || { echo "Invalid host number." >&2; exit 1; }
IP="10.77.0.$((10#$HOST))/32"
CONF=/etc/wireguard/wg0.conf
[[ -f $CONF ]] || { echo "Missing server configuration." >&2; exit 1; }

# PSK is sent through SSH, never as a command-line argument.
IFS= read -r PSK
[[ $PSK =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo "Invalid preshared key." >&2; exit 1; }

exec 9>/run/lock/wg-client-add.lock
flock -x 9
PEERS=$(wg show wg0 allowed-ips)
if grep -Fq "PublicKey = $PUB" "$CONF" || grep -Fq "AllowedIPs = $IP" "$CONF" ||
   printf '%s\n' "$PEERS" | awk -v pub="$PUB" -v ip="$IP" '
     $1 == pub { found=1 }
     { for(i=2;i<=NF;i++) { gsub(/,/, "", $i); if($i==ip) found=1 } }
     END { exit !found }'; then
    echo "Peer or address already exists; refusing to overwrite." >&2
    exit 1
fi

TMP=$(mktemp /etc/wireguard/.wg0.XXXXXXXX)
trap 'rm -f -- "$TMP"' EXIT
cat "$CONF" > "$TMP"
printf '\n[Peer]\nPublicKey = %s\nPresharedKey = %s\nAllowedIPs = %s\n' "$PUB" "$PSK" "$IP" >> "$TMP"
chmod 600 "$TMP"

# Apply live without restarting the tunnel, then persist.
wg set wg0 peer "$PUB" preshared-key /dev/stdin allowed-ips "$IP" <<< "$PSK"
if ! mv -f -- "$TMP" "$CONF"; then
    wg set wg0 peer "$PUB" remove
    echo "Failed to save configuration." >&2
    exit 1
fi
unset PSK
echo "Peer added: $IP"
