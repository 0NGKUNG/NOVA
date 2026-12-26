#!/usr/bin/env bash
# Safe switcher between NOVA Shell (Quickshell) and Classic Waybar + SwayNC
# Usage:
#   nova-shell-switch.sh nova          # Switch to NOVA Shell (stops Waybar + SwayNC, starts qs -c nova -d)
#   nova-shell-switch.sh classic       # Rollback to Classic Waybar + SwayNC immediately

set -euo pipefail

mode="${1:-nova}"

case "$mode" in
    nova)
        pkill -x waybar 2>/dev/null || true
        pkill -x swaync 2>/dev/null || true
        qs -c nova kill 2>/dev/null || true
        sleep 0.2
        qs -c nova -d >/tmp/nova-shell.log 2>&1
        echo "NOVA Shell started (log: /tmp/nova-shell.log)"
        ;;
    classic)
        qs -c nova kill 2>/dev/null || true
        pkill -f "qs -c nova" 2>/dev/null || true
        sleep 0.2
        if ! pgrep -x waybar >/dev/null; then
            nohup waybar >/dev/null 2>&1 &
            disown
        fi
        if ! pgrep -x swaync >/dev/null; then
            nohup swaync >/dev/null 2>&1 &
            disown
        fi
        echo "Classic Waybar + SwayNC restored"
        ;;
    *)
        echo "Usage: $0 {nova|classic}"
        exit 1
        ;;
esac
