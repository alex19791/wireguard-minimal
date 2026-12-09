#!/bin/bash
# Run from a local console as a normal user.
set -euo pipefail
[[ $EUID -ne 0 ]] || { echo "Run as your normal user, without sudo." >&2; exit 1; }
cd -- "$(dirname -- "$0")"
bash -n wg-client-setup.sh
bash -n wg-killswitch.sh
echo "Use a local keyboard/monitor: the optional kill switch blocks LAN access."
bash wg-client-setup.sh
sudo systemctl start wg-quick@wg0
# Probe the server inside the VPN and check that a handshake was established.
echo "Checking tunnel..."
if ! ping -I wg0 -c 3 -W 3 10.77.0.1; then
    echo "Tunnel not verified. Configuration saved; inspect sudo wg show." >&2
    echo "Autostart and kill switch have not been enabled by this installer." >&2
    exit 1
fi
sudo wg show wg0 latest-handshakes
sudo systemctl enable wg-quick@wg0
echo "VPN autostart enabled."
read -r -p "Install persistent kill switch now? [y/N]: " answer
if [[ $answer == y || $answer == Y ]]; then
    sudo bash wg-killswitch.sh install
fi
echo "Linux client ready. Verify external IP and DNS/IPv6 leaks."
