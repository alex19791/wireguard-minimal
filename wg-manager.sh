#!/bin/bash
# Interactive management of the wg0 server. Run on the VPS with sudo.
set -euo pipefail
umask 077
export WG_HIDE_KEYS=always

VPN=wg0
CONF=/etc/wireguard/wg0.conf
UNIT=wg-quick@wg0.service
LOCK=/run/lock/wg-client-add.lock

[[ $EUID -eq 0 ]] || { echo "Run with sudo." >&2; exit 1; }
[[ -f $CONF ]] || { echo "Server configuration not found." >&2; exit 1; }
command -v wg >/dev/null || { echo "WireGuard tools not found." >&2; exit 1; }

show_clients() {
    local data key ips i=0
    data=$(wg show "$VPN" allowed-ips) || return 1
    if [[ -z $data ]]; then
        echo "No registered clients."
        return
    fi
    printf '%-5s %-23s %s\n' No. AllowedIPs PublicKey
    while read -r key ips; do
        i=$((i+1))
        printf '%-5s %-23s %s\n' "$i" "$ips" "$key"
    done <<< "$data"
}

show_handshakes() {
    local data key ts now age
    data=$(wg show "$VPN" latest-handshakes) || return 1
    [[ -n $data ]] || { echo "No registered clients."; return; }
    now=$(date +%s)
    while read -r key ts; do
        if [[ $ts == 0 ]]; then
            printf '%s  never\n' "$key"
        else
            age=$((now-ts))
            printf '%s  %s (%s seconds ago)\n' "$key" "$(date -d "@$ts" '+%F %T %Z')" "$age"
        fi
    done <<< "$data"
    echo "Handshake age indicates recent activity, not guaranteed connectivity."
}

show_traffic() {
    local data key rx tx
    data=$(wg show "$VPN" transfer) || return 1
    [[ -n $data ]] || { echo "No registered clients."; return; }
    printf '%-44s %12s %12s\n' PublicKey RX TX
    while read -r key rx tx; do
        printf '%-44s %12s %12s\n' "$key" \
            "$(numfmt --to=iec-i --suffix=B "$rx")" \
            "$(numfmt --to=iec-i --suffix=B "$tx")"
    done <<< "$data"
    echo "Counters are from the server perspective and reset when a peer/interface is recreated."
}

remove_locked() (
    local key=$1 data tmp
    exec 9>"$LOCK"
    flock -x 9 || exit 1
    data=$(wg show "$VPN" peers) || exit 1
    if ! grep -Fxq -- "$key" <<< "$data"; then
        echo "Peer no longer exists; nothing changed." >&2
        exit 1
    fi

    tmp=$(mktemp /etc/wireguard/.wg-manager.XXXXXXXX)
    trap 'rm -f -- "$tmp"' EXIT

    # Drop exactly one matching Peer section. Preserve the Interface and other peers.
    if ! awk -v target="$key" '
        function flush() {
            if (section == "peer" && pub == target) removed++
            else printf "%s", block
            block=""; pub=""
        }
        /^[[:space:]]*\[[^]]+\][[:space:]]*([#;].*)?$/ {
            flush()
            section=tolower($0)
            sub(/^[[:space:]]*\[/,"",section)
            sub(/\].*$/,"",section)
            gsub(/[[:space:]]/,"",section)
        }
        {
            block=block $0 "\n"
            if (section == "peer" && $0 ~ /^[[:space:]]*PublicKey[[:space:]]*=/) {
                pub=$0
                sub(/^[^=]*=/,"",pub)
                sub(/[#;].*$/,"",pub)
                gsub(/[[:space:]]/,"",pub)
            }
        }
        END { flush(); if (removed != 1) exit 1 }
    ' "$CONF" > "$tmp"; then
        echo "Could not identify exactly one matching peer in configuration." >&2
        exit 1
    fi
    chmod 600 "$tmp" || exit 1

    # Remove the live peer without restarting other connections.
    if ! wg set "$VPN" peer "$key" remove; then
        echo "Live removal failed; saved configuration unchanged." >&2
        exit 1
    fi
    if ! mv -f -- "$tmp" "$CONF"; then
        echo "Could not save changes; trying to restore the previous live configuration." >&2
        if ! wg-quick strip "$CONF" | wg syncconf "$VPN" /dev/stdin; then
            echo "Rollback failed. Inspect the server configuration before restarting." >&2
        fi
        exit 1
    fi
    echo "Peer removed from live interface and saved configuration."
)

remove_client() {
    local data choice i key ips answer
    local -a rows
    data=$(wg show "$VPN" allowed-ips) || return 1
    [[ -n $data ]] || { echo "No registered clients."; return; }
    mapfile -t rows <<< "$data"
    for i in "${!rows[@]}"; do
        printf '%s. %s\n' "$((i+1))" "${rows[$i]}"
    done
    read -r -p "Client number to remove (0 cancels): " choice || return 0
    [[ $choice =~ ^[0-9]{1,4}$ ]] || { echo "Invalid number."; return 0; }
    choice=$((10#$choice))
    (( choice != 0 )) || return 0
    if (( choice > ${#rows[@]} )); then
        echo "Invalid number."
        return 0
    fi
    read -r key ips <<< "${rows[choice-1]}"
    [[ $key =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo "Invalid public key."; return 1; }
    printf 'Selected peer: %s (%s)\n' "$key" "$ips"
    read -r -p "Type REMOVE to revoke access: " answer || return 0
    [[ $answer == REMOVE ]] || { echo "Cancelled."; return 0; }
    remove_locked "$key"
}

restart_vpn() {
    local answer
    echo "Warning: all VPN connections may be interrupted."
    echo "Do not restart if your SSH session depends on this tunnel."
    read -r -p "Type RESTART to continue: " answer || return 0
    [[ $answer == RESTART ]] || { echo "Cancelled."; return 0; }
    (
        exec 9>"$LOCK"
        flock -x 9 && systemctl restart "$UNIT"
    )
}

while true; do
    cat <<'MENU'

WIREGUARD MINIMAL - MANAGEMENT
==============================
1. List clients
2. Last handshake
3. Traffic statistics
4. Remove client
5. Server status
6. Restart WireGuard

0. Exit
MENU
    read -r -p "Select option: " option || exit 0
    case "$option" in
        1) show_clients || echo "Unable to list clients." >&2 ;;
        2) show_handshakes || echo "Unable to read handshakes." >&2 ;;
        3) show_traffic || echo "Unable to read traffic counters." >&2 ;;
        4) remove_client || echo "Removal did not complete successfully." >&2 ;;
        5) systemctl is-active "$UNIT" || true
           systemctl is-enabled "$UNIT" || true
           wg show "$VPN" || true ;;
        6) restart_vpn || echo "Restart failed." >&2 ;;
        0) exit 0 ;;
        *) echo "Invalid option." ;;
    esac
done
