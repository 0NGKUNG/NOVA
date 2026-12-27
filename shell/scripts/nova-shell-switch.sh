#!/usr/bin/env bash
# Safe switcher between NOVA Shell (Quickshell) and Classic Waybar + SwayNC
# Usage:
#   nova-shell-switch.sh nova          # Switch to NOVA Shell (stops Waybar + SwayNC, starts qs -c nova -d)
#   nova-shell-switch.sh classic       # Rollback to Classic Waybar + SwayNC immediately

set -euo pipefail

mode="${1:-nova}"
state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/nova"
log_file="$state_dir/shell.log"

case "$mode" in
    nova)
        if ! command -v qs >/dev/null 2>&1; then
            echo "ERROR: 'qs' (Quickshell) is not installed or not in PATH" >&2
            exit 1
        fi
        mkdir -p "$state_dir"
        chmod 700 "$state_dir" 2>/dev/null || true
        pkill -x waybar 2>/dev/null || true
        pkill -x swaync 2>/dev/null || true
        qs -c nova kill 2>/dev/null || true
        sleep 0.2
        qs -c nova -d >"$log_file" 2>&1
        echo "NOVA Shell started (log: $log_file)"
        ;;
    classic)
        qs -c nova kill 2>/dev/null || true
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
        echo "Usage: $0 {nova|classic}" >&2
        exit 1
        ;;
esac
