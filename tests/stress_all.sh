#!/usr/bin/env bash
# Comprehensive 11-stage NOVA stress, performance, security, resilience & safety suite (`make stress`).
# Audits every feature, dependency, frame-jank benchmark, memory/FD/CPU soak, security permissions,
# resilience/corruption recovery, 3-tier isolated lock fallback, structured error log, and coredumps.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_DIR"

START_TS="$(date "+%Y-%m-%d %H:%M:%S")"
WORK_TMP="$(mktemp -d /tmp/nova-stress-all-XXXXXX)"
LOCK_LOG_DIR="$WORK_TMP/lock-logs"
mkdir -p "$LOCK_LOG_DIR"
QS_AUDIT_LOG="$WORK_TMP/qs-live.log"
DAEMON_URL="http://127.0.0.1:47920"
TOK_FILE="${HOME}/.local/share/nova/ipc.token"
STAGE_DIR="$WORK_TMP/stage-prefix"

cleanup() {
    rm -rf "$WORK_TMP"
}
trap cleanup EXIT

echo "================================================================"
echo "NOVA FULL 11-STAGE STRESS, PERF & SAFETY SUITE ($START_TS)"
echo "================================================================"

echo "=== [STRESS 1/11] Dependencies, Qt ABI & binary hardening ==="
for cmd in qs qml6 qmllint hyprctl python3 gcc cargo curl readelf flock; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "FAIL: Missing required dependency: $cmd"
        exit 1
    fi
done
test -r /etc/pam.d/login || { echo "FAIL: /etc/pam.d/login not readable"; exit 1; }
QS_VER="$(qs --version 2>&1 || true)"
if printf '%s\n' "$QS_VER" | grep -qE 'built against Qt|must be rebuilt'; then
    echo "FAIL: Quickshell/Qt ABI mismatch detected:"
    echo "$QS_VER"
    exit 1
fi
make check-binary
echo "Dependencies & Qt ABI OK ($QS_VER)"

echo "=== [STRESS 2/11] Static lint & qmllint ==="
make lint
qmllint -I /usr/lib/qt6/qml \
    shell/shell.qml \
    shell/lock_entry.qml \
    shell/lock_fallback.qml \
    shell/services/FaultGuard.qml \
    shell/services/LockService.qml \
    shell/services/WallpaperService.qml \
    shell/services/IslandIpc.qml \
    shell/modules/lock/LockScreenHost.qml \
    shell/modules/lock/LockScreenSurface.qml \
    shell/modules/island/NovaIsland.qml \
    shell/modules/island/SystemTab.qml \
    shell/modules/island/AppsTab.qml \
    shell/modules/island/tasks/MonitorFocusView.qml \
    shell/modules/capture/CaptureAnnotateWindow.qml \
    shell/modules/capture/CaptureOverlayWindow.qml \
    shell/modules/capture/AnnotateStage.qml \
    shell/modules/capture/AnnotateBottomDock.qml \
    shell/modules/bar/TopBar.qml \
    shell/modules/overview/WorkspaceOverviewWindow.qml \
    shell/modules/settings/NovaSettingsWindow.qml \
    shell/modules/settings/system/AppearanceSubPage.qml \
    tests/qml/test_fault_guard.qml \
    tests/qml/test_lock_service.qml \
    tests/qml/test_lock_dots.qml
echo "Lint & qmllint OK"

echo "=== [STRESS 3/11] Rust daemon, C sysmon burst, JS & QML unit tests ==="
make test-daemon
make test-sysmon
python3 - <<'PY'
import json, subprocess
cmds = ["STATIC", "QUICK", "SAMPLE", "BOGUS_CMD", "INSPECT notanumber", "INSPECT 999999999"] * 8 + ["QUICK", "QUIT"]
proc = subprocess.run(
    ["./shell/scripts/nova-sysmon"],
    input="\n".join(cmds) + "\n",
    text=True,
    capture_output=True,
    timeout=15,
)
assert proc.returncode == 0, f"sysmon burst exited {proc.returncode}: {proc.stderr}"
lines = [l for l in proc.stdout.splitlines() if l.strip()]
for l in lines:
    json.loads(l)
assert len(lines) >= 20, f"expected >=20 JSON responses, got {len(lines)}"
print(f"nova-sysmon burst OK ({len(lines)} valid JSON responses, rc=0)")
PY
make test-js
make test-qml

echo "=== [STRESS 4/11] Installer dry-run & staging prefix ==="
./install.sh --dry-run >/dev/null
./install.sh --prefix "$STAGE_DIR" --skip-build --skip-service --init-config >/dev/null
test -x "$STAGE_DIR/.local/share/nova/bin/nova-lock"
test -x "$STAGE_DIR/.local/share/nova/bin/nova-daemon"
test -L "$STAGE_DIR/.config/quickshell/nova"
test -f "$STAGE_DIR/.config/systemd/user/nova-daemon.service"
echo "Installer staging OK (incl. nova-lock)"

echo "=== [STRESS 5/11] Live nova-daemon auth & malformed JSON fuzz ==="
DAEMON_PID_BEFORE="$(systemctl --user show -p MainPID --value nova-daemon.service 2>/dev/null || echo 0)"
if [[ "$DAEMON_PID_BEFORE" -gt 0 && -r "$TOK_FILE" ]]; then
    TOK="$(tr -d '\r\n' < "$TOK_FILE")"
    UNAUTH_CODE="$(curl -s -o /dev/null -w "%{http_code}" "$DAEMON_URL/api/system/hypr/monitors" || echo 000)"
    test "$UNAUTH_CODE" = "401" -o "$UNAUTH_CODE" = "403" || { echo "FAIL: unauth returned $UNAUTH_CODE"; exit 1; }
    OK_CODE="$(curl -s -o /dev/null -w "%{http_code}" -H "X-Nova-Token: $TOK" "$DAEMON_URL/api/system/hypr/monitors")"
    test "$OK_CODE" = "200" || { echo "FAIL: auth monitors returned $OK_CODE"; exit 1; }
    for bad in '{' 'not-json' '[]' '""' '{"cmd":123}'; do
        curl -s -o /dev/null -X POST -H "X-Nova-Token: $TOK" -H "Content-Type: application/json" -d "$bad" "$DAEMON_URL/api/system/hypr/dispatch" || true
    done
    for bad in '[]' '"bad"'; do
        SHOT_CODE="$(curl -s -o /dev/null -w "%{http_code}" -X POST -H "X-Nova-Token: $TOK" -H "Content-Type: application/json" -d "$bad" "$DAEMON_URL/api/capture/screenshot")"
        test "$SHOT_CODE" = "400" || { echo "FAIL: screenshot non-object payload $bad returned HTTP $SHOT_CODE (expected 400)"; exit 1; }
    done
    DAEMON_PID_AFTER="$(systemctl --user show -p MainPID --value nova-daemon.service)"
    test "$DAEMON_PID_BEFORE" = "$DAEMON_PID_AFTER" || { echo "FAIL: nova-daemon restarted during fuzz ($DAEMON_PID_BEFORE -> $DAEMON_PID_AFTER)"; exit 1; }
    echo "nova-daemon auth & fuzz OK (pid stable: $DAEMON_PID_BEFORE)"
else
    echo "WARN: nova-daemon not active or token missing; skipping live HTTP fuzz"
fi

echo "=== [STRESS 6/11] Live NOVA Shell E2E + deep 14-feature functional suite ==="
make test-e2e
python3 tests/stress_features.py
qs -c nova ipc call island osd volume >/dev/null
qs -c nova ipc call island osd brightness >/dev/null

echo "=== [STRESS 7/11] Performance, Frame-Jank & 50-Cycle Memory/FD/CPU Soak ==="
python3 tests/stress_perf.py

echo "=== [STRESS 8/11] Security, Permissions, Traversal, Injection & Secret-Leak Audit ==="
python3 tests/stress_security.py

echo "=== [STRESS 9/11] Resilience, Config Corruption, TH/EN Layout, Concurrency & Focus ==="
python3 tests/stress_resilience.py

HEALTH_JSON="$(qs -c nova ipc call island debug_health)"
LOCK_JSON="$(qs -c nova ipc call island debug_lock_state)"
python3 - "$HEALTH_JSON" "$LOCK_JSON" <<'PY'
import json, sys
h = json.loads(sys.argv[1])
lk = json.loads(sys.argv[2])
assert h.get("healthy") is True and h.get("faultCount") == 0, f"FaultGuard reported faults: {h}"
assert lk.get("isolatedProcess") is True, f"LockService is NOT isolated: {lk}"
print("Shell health & lock isolation OK:", h, lk)
PY

echo "=== [STRESS 10/11] Silent isolated 12-scenario 3-tier lock & crash-fallback stress ==="
NOVA_LOCK_LOG_DIR="$LOCK_LOG_DIR" bash tests/nested/stress_lock.sh

echo "=== [STRESS 11/11] Strict log anomaly & coredump audit ==="
qs log -c nova --no-color -t 300 >"$QS_AUDIT_LOG" 2>&1 || true
python3 tests/log_audit.py \
    --allow-selftest \
    --log "qs-live:$QS_AUDIT_LOG" \
    --allow-injected-log "lock-primary:$LOCK_LOG_DIR/lock-last.log" \
    --log "lock-fallback:$LOCK_LOG_DIR/lock-fallback-last.log" \
    --errors-jsonl "$LOCK_LOG_DIR/errors.jsonl" \
    --expected-faults 10 \
    --max-faults 20 \
    --since "$START_TS" \
    --journal-unit nova-daemon.service

echo "================================================================"
echo "ALL 11 NOVA STRESS, PERF, SECURITY & SAFETY STAGES PASSED"
echo "================================================================"
