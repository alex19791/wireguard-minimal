#!/bin/bash
# Run on a clean Debian/Ubuntu VPS.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Run with sudo." >&2; exit 1; }
cd -- "$(dirname -- "$0")"
for f in wg-install.sh wg-client-add.sh wg-manager.sh; do
    bash -n "$f"
done
# This installer is intentionally for fresh servers, not an upgrade.
[[ ! -e /etc/wireguard/wg0.conf ]] || { echo "Existing wg0 configuration: nothing changed." >&2; exit 1; }
bash wg-install.sh
umask 077
wg show wg0 public-key > /etc/wireguard-server.pub
chmod 644 /etc/wireguard-server.pub
install -o root -g root -m 700 wg-client-add.sh /usr/local/sbin/wg-client-add
install -o root -g root -m 700 wg-manager.sh /usr/local/sbin/wg-manager
systemctl is-active --quiet wg-quick@wg0
systemctl is-enabled --quiet wg-quick@wg0
echo "Server ready. Allow UDP 51820 in your provider firewall if required."
echo "Management command: sudo wg-manager"
