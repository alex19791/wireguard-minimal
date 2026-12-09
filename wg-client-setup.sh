#!/bin/bash
# Run as your normal user on Raspberry Pi OS / Debian / Ubuntu.
set -euo pipefail
umask 077

[[ $EUID -ne 0 ]] || { echo "Run as a normal user, not sudo." >&2; exit 1; }
read -rp "Server public IPv4 address: " SERVER
read -rp "SSH username [root]: " USERNAME
USERNAME=${USERNAME:-root}
read -rp "Client number (2-254) [2]: " HOST
HOST=${HOST:-2}
[[ $SERVER =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || { echo "Expected an IPv4 address." >&2; exit 1; }
IFS=. read -r -a OCTETS <<< "$SERVER"
for o in "${OCTETS[@]}"; do
    (( 10#$o <= 255 )) || { echo "Invalid IPv4 address." >&2; exit 1; }
done
[[ $USERNAME =~ ^[a-zA-Z_][a-zA-Z0-9_-]*$ ]] || { echo "Invalid SSH username." >&2; exit 1; }
[[ $HOST =~ ^[0-9]{1,3}$ ]] && (( 10#$HOST >= 2 && 10#$HOST <= 254 )) || { echo "Invalid client number." >&2; exit 1; }
HOST=$((10#$HOST))
TARGET="$USERNAME@$SERVER"
CONF=/etc/wireguard/wg0.conf
printf '[1/7] SSH target: %s\n' "$TARGET"
echo "[1/7] Checking local sudo permissions..."
sudo -v
if sudo test -e "$CONF" || ip link show wg0 >/dev/null 2>&1; then
    echo "wg0 already exists; refusing to overwrite." >&2
    exit 1
fi

echo "[2/7] Installing local dependencies..."
sudo apt-get update
sudo apt-get install -y wireguard-tools openssh-client
# wg-quick uses the resolvconf interface for DNS.
if ! command -v resolvconf >/dev/null; then
    sudo apt-get install -y openresolv
fi

WORK=$(mktemp -d)
REMOTE=""
SOCKET="$WORK/ssh"
cleanup() {
    if [[ -n $REMOTE ]]; then
        ssh -S "$SOCKET" -o BatchMode=yes "$TARGET" "rm -f -- '$REMOTE'" >/dev/null 2>&1 || true
    fi
    ssh -S "$SOCKET" -O exit "$TARGET" >/dev/null 2>&1 || true
    rm -rf -- "$WORK"
}
trap cleanup EXIT

# Keep one SSH connection for the key exchange. Do not bypass host-key checks.
echo "[3/7] Opening SSH connection to $TARGET..."
ssh -o StrictHostKeyChecking=ask -M -N -f -S "$SOCKET" "$TARGET"
ssh -S "$SOCKET" -O check "$TARGET"
remote_ssh() {
    ssh -S "$SOCKET" -o ControlMaster=no -o BatchMode=yes "$@"
}
echo "[4/7] Checking server files and reading server public key..."
remote_ssh "$TARGET" 'test -x /usr/local/sbin/wg-client-add || test -f /usr/local/sbin/wg-client-add'
SERVER_KEY=$(remote_ssh "$TARGET" 'cat /etc/wireguard-server.pub')
[[ $SERVER_KEY =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo "Invalid server public key." >&2; exit 1; }

echo "[5/7] Generating client keys locally..."
wg genkey > "$WORK/private"
wg pubkey < "$WORK/private" > "$WORK/public"
wg genpsk > "$WORK/psk"
PUB=$(cat "$WORK/public")

cat > "$WORK/wg0.conf" <<CONFIG
[Interface]
PrivateKey = $(cat "$WORK/private")
Address = 10.77.0.$HOST/32
DNS = 9.9.9.9

[Peer]
PublicKey = $SERVER_KEY
PresharedKey = $(cat "$WORK/psk")
Endpoint = $SERVER:51820
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25
CONFIG

# Upload only the PSK over SSH to a mode-600 temporary file.
echo "[6/7] Registering peer on server..."
REMOTE=$(remote_ssh "$TARGET" 'umask 077; mktemp /tmp/wg-psk.XXXXXXXXXX')
[[ $REMOTE =~ ^/tmp/wg-psk\.[A-Za-z0-9]{10}$ ]] || { REMOTE=""; echo "Invalid remote temporary filename." >&2; exit 1; }
remote_ssh "$TARGET" "cat > '$REMOTE'" < "$WORK/psk"

# A TTY lets sudo prompt for a password, while stdin carries the PSK.
ADMIN=sudo
[[ $USERNAME != root ]] || ADMIN=""
remote_ssh -t "$TARGET" "$ADMIN /usr/local/sbin/wg-client-add '$PUB' '$HOST' < '$REMOTE'"
remote_ssh "$TARGET" "rm -f -- '$REMOTE'"
REMOTE=""
ssh -S "$SOCKET" -O exit "$TARGET"

echo "[7/7] Saving local configuration..."
sudo install -d -m 700 /etc/wireguard
sudo install -m 600 "$WORK/wg0.conf" "$CONF"
echo "Client configuration saved to $CONF."
echo "Start with: sudo wg-quick up wg0"
echo "Verify the handshake before enabling autostart."
