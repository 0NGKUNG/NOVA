#!/usr/bin/env bash
# Isolated nested Hyprland 3-tier lock-screen stress harness (12 scenarios).
# NEVER locks the user's real desktop! Launches directly on hidden workspace
# special:nova_lock_test (silent) so crash/SIGKILL tests never flash on screen,
# and cleans up ONLY processes scoped to WAYLAND_DISPLAY=$TEST_WD.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$HERE/../.." && pwd)"
NOVA_LOCK="$REPO_DIR/shell/scripts/nova-lock"
PRIMARY_QML="$REPO_DIR/shell/lock_entry.qml"
FALLBACK_QML="$REPO_DIR/shell/lock_fallback.qml"
CFG="$HERE/nested-hypr.lua"

LOG_DIR="${NOVA_LOCK_LOG_DIR:-$(mktemp -d /tmp/nova-stress-lock-XXXXXX)}"
mkdir -p "$LOG_DIR"
export NOVA_LOCK_LOG_DIR="$LOG_DIR"
ERRORS_JSONL="$LOG_DIR/errors.jsonl"
HYPR_LOG="$LOG_DIR/isolated-hypr.log"

RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
HYPR_PID=""
ACTIVE_SUP_PID=""
STANDBY_SUP_PID=""
ORIG_WAYLAND="${WAYLAND_DISPLAY:-}"
ORIG_HYPR_SIG="${HYPRLAND_INSTANCE_SIGNATURE:-}"

find_test_pid() {
    local qml_path="$1"
    python3 - "$TEST_WD" "$qml_path" <<'PY'
import os, sys
wd, qml_path = sys.argv[1], sys.argv[2]
target_env = f"WAYLAND_DISPLAY={wd}".encode()
my_pid = os.getpid()
for pid in os.listdir("/proc"):
    if not pid.isdigit() or int(pid) == my_pid:
        continue
    try:
        argv = [a.decode("utf-8", "replace") for a in open(f"/proc/{pid}/cmdline", "rb").read().split(b"\x00") if a]
        if len(argv) < 3 or os.path.basename(argv[0]) != "qs" or "ipc" in argv:
            continue
        if "-p" not in argv or qml_path not in argv:
            continue
        env = open(f"/proc/{pid}/environ", "rb").read().split(b"\x00")
        if target_env in env:
            print(pid)
            raise SystemExit(0)
    except OSError:
        continue
raise SystemExit(1)
PY
}

has_test_proc() {
    find_test_pid "$1" >/dev/null 2>&1
}

kill_test_procs() {
    python3 - "$TEST_WD" "$PRIMARY_QML" "$FALLBACK_QML" <<'PY'
import os, signal, sys
wd, p_qml, f_qml = sys.argv[1:4]
target_env = f"WAYLAND_DISPLAY={wd}".encode()
my_pid = os.getpid()
ppid = os.getppid()
for pid in os.listdir("/proc"):
    if not pid.isdigit() or int(pid) in (my_pid, ppid):
        continue
    try:
        argv = [a.decode("utf-8", "replace") for a in open(f"/proc/{pid}/cmdline", "rb").read().split(b"\x00") if a]
        cmd = " ".join(argv)
        if p_qml not in cmd and f_qml not in cmd and "nova-lock" not in cmd:
            continue
        env = open(f"/proc/{pid}/environ", "rb").read().split(b"\x00")
        if target_env in env:
            os.kill(int(pid), signal.SIGKILL)
    except OSError:
        continue
PY
}

cleanup() {
    set +e
    if [[ -n "$ACTIVE_SUP_PID" ]] && kill -0 "$ACTIVE_SUP_PID" 2>/dev/null; then
        kill "$ACTIVE_SUP_PID" 2>/dev/null || true
    fi
    if [[ -n "$STANDBY_SUP_PID" ]] && kill -0 "$STANDBY_SUP_PID" 2>/dev/null; then
        kill "$STANDBY_SUP_PID" 2>/dev/null || true
    fi
    if [[ -n "${TEST_WD:-}" && "$TEST_WD" != "$ORIG_WAYLAND" ]]; then
        kill_test_procs
        rm -f "${RUNTIME_DIR}/nova-lock-standby-${TEST_WD}.pid" 2>/dev/null || true
    fi
    if [[ -n "$HYPR_PID" ]] && kill -0 "$HYPR_PID" 2>/dev/null; then
        kill "$HYPR_PID" 2>/dev/null || true
        sleep 0.4
        kill -9 "$HYPR_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT INT TERM

echo "=== [LOCK STRESS] Using log dir: $LOG_DIR ==="

BEFORE_SOCKS="$(ls -1 "$RUNTIME_DIR" 2>/dev/null | grep -E '^wayland-[0-9]+$' | sort || true)"
BEFORE_HYPR="$(ls -1 "$RUNTIME_DIR/hypr" 2>/dev/null | sort || true)"

# Launch nested Hyprland directly on hidden special:nova_lock_test from frame 0
# (Hyprland 0.57 Lua syntax: hl.dsp.exec_cmd with workspace silent rule)
PID_FILE="$LOG_DIR/hypr.pid"
rm -f "$PID_FILE"
if [[ -n "$ORIG_HYPR_SIG" ]]; then
    HYPRLAND_INSTANCE_SIGNATURE="$ORIG_HYPR_SIG" hyprctl dispatch \
        "hl.dsp.exec_cmd(\"[workspace special:nova_lock_test silent] bash -c 'echo \$\$ > $PID_FILE; exec Hyprland -c $CFG >$HYPR_LOG 2>&1'\")" >/dev/null 2>&1
    for _ in $(seq 1 30); do
        if [[ -s "$PID_FILE" ]]; then
            HYPR_PID="$(cat "$PID_FILE")"
            break
        fi
        sleep 0.1
    done
else
    setsid Hyprland -c "$CFG" >"$HYPR_LOG" 2>&1 &
    HYPR_PID=$!
fi

if [[ -z "$HYPR_PID" ]]; then
    echo "FAIL: Failed to obtain nested Hyprland PID"
    exit 1
fi

TEST_WD=""
TEST_SIG=""
for _ in $(seq 1 40); do
    if ! kill -0 "$HYPR_PID" 2>/dev/null; then
        break
    fi
    AFTER_SOCKS="$(ls -1 "$RUNTIME_DIR" 2>/dev/null | grep -E '^wayland-[0-9]+$' | sort || true)"
    NEW_WD="$(comm -13 <(printf '%s\n' "$BEFORE_SOCKS") <(printf '%s\n' "$AFTER_SOCKS") | head -n 1 || true)"
    AFTER_HYPR="$(ls -1 "$RUNTIME_DIR/hypr" 2>/dev/null | sort || true)"
    NEW_SIG="$(comm -13 <(printf '%s\n' "$BEFORE_HYPR") <(printf '%s\n' "$AFTER_HYPR") | head -n 1 || true)"
    if [[ -n "$NEW_WD" && -n "$NEW_SIG" && -S "$RUNTIME_DIR/$NEW_WD" ]]; then
        TEST_WD="$NEW_WD"
        TEST_SIG="$NEW_SIG"
        break
    fi
    sleep 0.2
done

if [[ -z "$TEST_WD" || -z "$TEST_SIG" ]]; then
    echo "FAIL: Isolated Hyprland did not come up (see $HYPR_LOG)"
    cat "$HYPR_LOG" | tail -n 30 || true
    exit 1
fi
if [[ "$TEST_WD" == "$ORIG_WAYLAND" || "$TEST_SIG" == "$ORIG_HYPR_SIG" ]]; then
    echo "CRITICAL: Refusing to run against host Wayland/Hyprland session!"
    exit 1
fi

export WAYLAND_DISPLAY="$TEST_WD"
export HYPRLAND_INSTANCE_SIGNATURE="$TEST_SIG"
echo "=== [LOCK STRESS] Isolated Hyprland ready silently (pid=$HYPR_PID, display=$TEST_WD) ==="

wait_lock_state() {
    local qml="$1"
    local expr="$2"
    local tries="${3:-50}"
    local out=""
    for _ in $(seq 1 "$tries"); do
        out="$(qs -p "$qml" ipc call lock debug_state 2>/dev/null || true)"
        if [[ -n "$out" ]]; then
            if python3 - "$out" "$expr" <<'PY' 2>/dev/null; then
import json, sys
s = json.loads(sys.argv[1])
ok = eval(sys.argv[2], {"__builtins__": {}}, {"s": s})
raise SystemExit(0 if ok else 1)
PY
                printf '%s' "$out"
                return 0
            fi
        fi
        sleep 0.15
    done
    echo "FAIL: Timed out waiting for lock state ($expr). Last: $out" >&2
    return 1
}

wait_sup_exit() {
    local pid="$1"
    local want_rc="${2:-0}"
    for _ in $(seq 1 60); do
        if ! kill -0 "$pid" 2>/dev/null; then
            local rc=0
            wait "$pid" || rc=$?
            if [[ "$rc" -ne "$want_rc" ]]; then
                echo "FAIL: supervisor pid $pid exited rc=$rc (expected $want_rc)" >&2
                return 1
            fi
            return 0
        fi
        sleep 0.1
    done
    echo "FAIL: supervisor pid $pid did not exit in time" >&2
    return 1
}

# Confirm nested Hyprland starts with allow_session_lock_restore = false
INIT_RESTORE="$(hyprctl getoption misc:allow_session_lock_restore 2>/dev/null || true)"
echo "  nested initial allow_session_lock_restore: $(printf '%s' "$INIT_RESTORE" | tr '\n' ' ')"

# ---- Scenario 1/12: Cold lock -> empty submit -> type/clear -> simulated fail -> clean unlock ----
echo "=== [LOCK 1/12] Cold lock + typing + empty submit + simulated auth fail + clean unlock ==="
NOVA_LOCK_TEST_MODE=1 "$NOVA_LOCK" &
ACTIVE_SUP_PID=$!

ST="$(wait_lock_state "$PRIMARY_QML" 's.get("locked") is True and s.get("secure") is True and s.get("inPlaceFallback") is False')"
echo "  acquired lock: $ST"

qs -p "$PRIMARY_QML" ipc call lock test_submit >/dev/null
wait_lock_state "$PRIMARY_QML" 's.get("locked") is True and s.get("hasStatusMessage") is True' >/dev/null
echo "  empty submit rejected cleanly: OK"

qs -p "$PRIMARY_QML" ipc call lock test_type "abcdef" >/dev/null
qs -p "$PRIMARY_QML" ipc call lock test_type "abc" >/dev/null
qs -p "$PRIMARY_QML" ipc call lock test_clear >/dev/null
wait_lock_state "$PRIMARY_QML" 's.get("locked") is True and s.get("hasStatusMessage") is False' >/dev/null
echo "  type/backspace/clear stayed locked cleanly: OK"

qs -p "$PRIMARY_QML" ipc call lock test_type "wrong_pass_ui_check" >/dev/null
qs -p "$PRIMARY_QML" ipc call lock test_auth_fail >/dev/null
ST="$(wait_lock_state "$PRIMARY_QML" 's.get("failedAttempts", 0) >= 1 and s.get("authenticating") is False and s.get("locked") is True and s.get("hasStatusMessage") is True' 50)"
echo "  simulated auth failure handled (zero pam_faillock impact): $ST"

qs -p "$PRIMARY_QML" ipc call lock test_unlock >/dev/null
wait_sup_exit "$ACTIVE_SUP_PID" 0
ACTIVE_SUP_PID=""
grep -q '\[NOVA-LOCK\] UNLOCKED_CLEANLY' "$LOG_DIR/lock-last.log"
echo "  clean unlock verified: OK"

# Prove nova-lock dynamically enabled misc:allow_session_lock_restore and misc:session_lock_xray!
AFTER_RESTORE="$(hyprctl getoption misc:allow_session_lock_restore 2>/dev/null || true)"
printf '%s\n' "$AFTER_RESTORE" | grep -q 'bool: true' || { echo "FAIL: nova-lock did NOT auto-enable allow_session_lock_restore! Got: $AFTER_RESTORE" >&2; exit 1; }
echo "  dynamic allow_session_lock_restore auto-enable verified: bool: true"
AFTER_XRAY="$(hyprctl getoption misc:session_lock_xray 2>/dev/null || true)"
printf '%s\n' "$AFTER_XRAY" | grep -q 'bool: true' || { echo "FAIL: nova-lock did NOT auto-enable session_lock_xray! Got: $AFTER_XRAY" >&2; exit 1; }
echo "  dynamic session_lock_xray auto-enable verified: bool: true"

# ---- Scenario 2/12: Rapid 3x lock/unlock stress loop ----
echo "=== [LOCK 2/12] Rapid 3x lock/unlock stress loop ==="
for i in 1 2 3; do
    NOVA_LOCK_TEST_MODE=1 "$NOVA_LOCK" &
    ACTIVE_SUP_PID=$!
    wait_lock_state "$PRIMARY_QML" 's.get("locked") is True and s.get("secure") is True' >/dev/null
    qs -p "$PRIMARY_QML" ipc call lock test_unlock >/dev/null
    wait_sup_exit "$ACTIVE_SUP_PID" 0
    ACTIVE_SUP_PID=""
    echo "  cycle $i OK"
done

# ---- Scenario 3/12: Duplicate lock guard ----
echo "=== [LOCK 3/12] Duplicate lock guard ==="
NOVA_LOCK_TEST_MODE=1 "$NOVA_LOCK" &
ACTIVE_SUP_PID=$!
wait_lock_state "$PRIMARY_QML" 's.get("locked") is True and s.get("secure") is True' >/dev/null
DUP_RC=0
NOVA_LOCK_TEST_MODE=1 "$NOVA_LOCK" || DUP_RC=$?
if [[ "$DUP_RC" -ne 0 ]]; then
    echo "FAIL: duplicate nova-lock returned rc=$DUP_RC" >&2
    exit 1
fi
wait_lock_state "$PRIMARY_QML" 's.get("locked") is True and s.get("secure") is True' >/dev/null
qs -p "$PRIMARY_QML" ipc call lock test_unlock >/dev/null
wait_sup_exit "$ACTIVE_SUP_PID" 0
ACTIVE_SUP_PID=""
echo "  duplicate lock safely focused existing instance & exited 0: OK"

# ---- Scenario 4/12: Tier 2 injected startup crash -> Safe-Mode fallback takeover ----
echo "=== [LOCK 4/12] Tier 2 injected startup crash -> Safe-Mode fallback takeover ==="
rm -f "$ERRORS_JSONL"
NOVA_LOCK_TEST_MODE=1 NOVA_LOCK_FORCE_FAULT=1 "$NOVA_LOCK" &
ACTIVE_SUP_PID=$!
ST="$(wait_lock_state "$FALLBACK_QML" 's.get("mode") == "fallback" and s.get("locked") is True and s.get("secure") is True')"
echo "  fallback lock acquired: $ST"
qs -p "$FALLBACK_QML" ipc call lock test_unlock >/dev/null
wait_sup_exit "$ACTIVE_SUP_PID" 0
ACTIVE_SUP_PID=""
grep -q '\[NOVA-LOCK-FALLBACK\] UNLOCKED_CLEANLY' "$LOG_DIR/lock-fallback-last.log"
test -s "$ERRORS_JSONL"
echo "  startup crash logged & recovered via fallback: OK"

# ---- Scenario 5/12: Tier 2 mid-lock SIGKILL crash -> Safe-Mode fallback takeover ----
echo "=== [LOCK 5/12] Tier 2 mid-lock SIGKILL crash -> Safe-Mode fallback takeover ==="
NOVA_LOCK_TEST_MODE=1 "$NOVA_LOCK" &
ACTIVE_SUP_PID=$!
wait_lock_state "$PRIMARY_QML" 's.get("locked") is True and s.get("secure") is True' >/dev/null
LOCK_QS_PID="$(find_test_pid "$PRIMARY_QML" || true)"
if [[ -z "$LOCK_QS_PID" ]]; then
    echo "FAIL: could not locate primary lock qs PID for SIGKILL test" >&2
    exit 1
fi
kill -9 "$LOCK_QS_PID"
ST="$(wait_lock_state "$FALLBACK_QML" 's.get("mode") == "fallback" and s.get("locked") is True and s.get("secure") is True')"
echo "  post-SIGKILL fallback reacquired lock: $ST"
qs -p "$FALLBACK_QML" ipc call lock test_unlock >/dev/null
wait_sup_exit "$ACTIVE_SUP_PID" 0
ACTIVE_SUP_PID=""
grep -q '\[NOVA-LOCK-FALLBACK\] UNLOCKED_CLEANLY' "$LOG_DIR/lock-fallback-last.log"
echo "  SIGKILL crash logged & recovered via fallback: OK"

# ---- Scenario 6/12: Long >20-char password overflow (+N) & rapid backspace storm ----
echo "=== [LOCK 6/12] Long password (>20 chars) + rapid backspace storm ==="
NOVA_LOCK_TEST_MODE=1 "$NOVA_LOCK" &
ACTIVE_SUP_PID=$!
wait_lock_state "$PRIMARY_QML" 's.get("locked") is True and s.get("secure") is True' >/dev/null
for pw in "1234567890123456789012345" "123456789012345678901234567890" "123456789012345678901" "12345678901234567890" "12345" ""; do
    qs -p "$PRIMARY_QML" ipc call lock test_type "$pw" >/dev/null
    sleep 0.04
done
wait_lock_state "$PRIMARY_QML" 's.get("locked") is True and s.get("secure") is True' >/dev/null
qs -p "$PRIMARY_QML" ipc call lock test_unlock >/dev/null
wait_sup_exit "$ACTIVE_SUP_PID" 0
ACTIVE_SUP_PID=""
echo "  long password overflow & backspace storm OK"

# ---- Scenario 7/12: Tier 2 startup hang watchdog -> kill hung primary & fallback takeover ----
echo "=== [LOCK 7/12] Tier 2 startup hang watchdog -> Safe-Mode fallback takeover ==="
NOVA_LOCK_TEST_MODE=1 NOVA_LOCK_FORCE_HANG=1 NOVA_LOCK_STARTUP_TIMEOUT=2 "$NOVA_LOCK" &
ACTIVE_SUP_PID=$!
ST="$(wait_lock_state "$FALLBACK_QML" 's.get("mode") == "fallback" and s.get("locked") is True and s.get("secure") is True' 80)"
echo "  watchdog killed hung primary & fallback took over: $ST"
qs -p "$FALLBACK_QML" ipc call lock test_unlock >/dev/null
wait_sup_exit "$ACTIVE_SUP_PID" 0
ACTIVE_SUP_PID=""
grep -q 'startup watchdog timeout' "$ERRORS_JSONL"
echo "  hang watchdog logged & recovered cleanly: OK"

# ---- Scenario 8/12: Tier 2 fallback retry resilience after fallback SIGKILL ----
echo "=== [LOCK 8/12] Tier 2 fallback retry resilience after fallback SIGKILL ==="
NOVA_LOCK_TEST_MODE=1 NOVA_LOCK_FORCE_FAULT=1 "$NOVA_LOCK" &
ACTIVE_SUP_PID=$!
wait_lock_state "$FALLBACK_QML" 's.get("mode") == "fallback" and s.get("locked") is True and s.get("secure") is True' >/dev/null
FB_PID_1="$(find_test_pid "$FALLBACK_QML" || true)"
if [[ -z "$FB_PID_1" ]]; then
    echo "FAIL: could not locate fallback qs PID for retry test" >&2
    exit 1
fi
kill -9 "$FB_PID_1"
sleep 0.4
ST="$(wait_lock_state "$FALLBACK_QML" 's.get("mode") == "fallback" and s.get("locked") is True and s.get("secure") is True' 80)"
echo "  fallback retried after SIGKILL & reacquired lock: $ST"
qs -p "$FALLBACK_QML" ipc call lock test_unlock >/dev/null
wait_sup_exit "$ACTIVE_SUP_PID" 0
ACTIVE_SUP_PID=""
grep -q 'Safe Mode fallback attempt 1/' "$ERRORS_JSONL"
echo "  fallback retry logged & unlocked cleanly: OK"

# ---- Scenario 9/12: Tier 1 0ms in-place Safe Mode on UI Loader.Error (zero process death!) ----
echo "=== [LOCK 9/12] Tier 1 0ms in-place Safe Mode on UI Loader.Error ==="
NOVA_LOCK_TEST_MODE=1 NOVA_LOCK_FORCE_UI_ERROR=1 "$NOVA_LOCK" &
ACTIVE_SUP_PID=$!
ST="$(wait_lock_state "$PRIMARY_QML" 's.get("locked") is True and s.get("secure") is True and s.get("inPlaceFallback") is True')"
echo "  0ms in-place Safe Mode engaged in SAME process: $ST"
if has_test_proc "$FALLBACK_QML"; then
    echo "FAIL: Tier 2 fallback should NOT have launched during Tier 1 in-place recovery!" >&2
    exit 1
fi
qs -p "$PRIMARY_QML" ipc call lock test_unlock >/dev/null
wait_sup_exit "$ACTIVE_SUP_PID" 0
ACTIVE_SUP_PID=""
grep -q '\[NOVA-LOCK\] UNLOCKED_CLEANLY' "$LOG_DIR/lock-last.log"
echo "  Tier 1 in-place Safe Mode unlocked cleanly (0 process death, 0 Hyprland error page): OK"

# ---- Scenario 10/12: Tier 3 pre-flight Qt ABI mismatch refusal ----
echo "=== [LOCK 10/12] Tier 3 pre-flight Qt ABI mismatch refusal ==="
ABI_RC=0
NOVA_LOCK_FORCE_ABI_MISMATCH=1 NOVA_LOCK_DISABLE_PARACHUTE=1 "$NOVA_LOCK" || ABI_RC=$?
if [[ "$ABI_RC" -ne 1 ]]; then
    echo "FAIL: expected rc=1 on ABI mismatch refusal, got rc=$ABI_RC" >&2
    exit 1
fi
grep -q 'Quickshell/Qt ABI mismatch detected' "$ERRORS_JSONL"
if has_test_proc "$PRIMARY_QML" || has_test_proc "$FALLBACK_QML"; then
    echo "FAIL: lock process launched despite ABI mismatch pre-flight failure!" >&2
    exit 1
fi
echo "  Tier 3 ABI mismatch refused safely & logged critical: OK"

# ---- Scenario 11/12: Warm standby instant lock + reuse + mid-lock SIGKILL -> Tier 2 fallback ----
echo "=== [LOCK 11/12] Warm standby instant lock + reuse + mid-lock SIGKILL fallback ==="
NOVA_LOCK_TEST_MODE=1 "$NOVA_LOCK" --standby &
STANDBY_SUP_PID=$!
SB_PID_FILE="${RUNTIME_DIR}/nova-lock-standby-${TEST_WD}.pid"
SB_PID=""
for _ in $(seq 1 60); do
    if [[ -s "$SB_PID_FILE" ]]; then
        CAND="$(tr -d '[:space:]' < "$SB_PID_FILE")"
        if [[ "$CAND" =~ ^[0-9]+$ ]] && [[ "$(qs ipc --pid "$CAND" call lock ping 2>/dev/null || true)" == "pong" ]]; then
            SB_PID="$CAND"
            break
        fi
    fi
    sleep 0.1
done
if [[ -z "$SB_PID" ]]; then
    echo "FAIL: warm standby did not become ready on $TEST_WD" >&2
    cat "$LOG_DIR/lock-standby.log" >&2 || true
    exit 1
fi
echo "  warm standby ready (pid=$SB_PID): OK"

T0_MS="$(python3 -c 'import time; print(int(time.monotonic()*1000))')"
NOVA_LOCK_TEST_MODE=1 "$NOVA_LOCK" &
ACTIVE_SUP_PID=$!
SECURED=0
ST=""
for _ in $(seq 1 60); do
    ST="$(qs ipc --pid "$SB_PID" call lock debug_state 2>/dev/null || true)"
    if [[ -n "$ST" ]] && printf '%s' "$ST" | python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); raise SystemExit(0 if d.get("locked") and d.get("secure") else 1)' 2>/dev/null; then
        SECURED=1
        break
    fi
    sleep 0.05
done
if [[ "$SECURED" -ne 1 ]]; then
    echo "FAIL: warm standby lock 1 did not reach locked+secure! Last state: $ST" >&2
    cat "$LOG_DIR/lock-standby.log" >&2 || true
    exit 1
fi
T1_MS="$(python3 -c 'import time; print(int(time.monotonic()*1000))')"
WARM_MS=$(( T1_MS - T0_MS ))
echo "  warm standby lock acquired in ${WARM_MS}ms: $ST"
qs ipc --pid "$SB_PID" call lock test_unlock >/dev/null
wait_sup_exit "$ACTIVE_SUP_PID" 0
ACTIVE_SUP_PID=""
if [[ "$(qs ipc --pid "$SB_PID" call lock ping 2>/dev/null || true)" != "pong" ]]; then
    echo "FAIL: standby did not stay alive after clean unlock" >&2
    exit 1
fi
echo "  warm standby reused cleanly (still pong after unlock): OK"

# Lock 2 -> SIGKILL standby mid-lock -> Tier 2 fallback must take over!
NOVA_LOCK_TEST_MODE=1 "$NOVA_LOCK" &
ACTIVE_SUP_PID=$!
SECURED=0
ST=""
for _ in $(seq 1 60); do
    ST="$(qs ipc --pid "$SB_PID" call lock debug_state 2>/dev/null || true)"
    if [[ -n "$ST" ]] && printf '%s' "$ST" | python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); raise SystemExit(0 if d.get("locked") and d.get("secure") else 1)' 2>/dev/null; then
        SECURED=1
        break
    fi
    sleep 0.05
done
if [[ "$SECURED" -ne 1 ]]; then
    echo "FAIL: warm standby lock 2 did not reach locked+secure! Last state: $ST" >&2
    cat "$LOG_DIR/lock-standby.log" >&2 || true
    exit 1
fi
kill -9 "$SB_PID" 2>/dev/null || true
wait "$STANDBY_SUP_PID" 2>/dev/null || true
STANDBY_SUP_PID=""
FB_ST="$(wait_lock_state "$FALLBACK_QML" 's.get("locked") is True and s.get("secure") is True' 60)"
echo "  post-standby-SIGKILL fallback took over: $FB_ST"
qs -p "$FALLBACK_QML" ipc call lock test_unlock >/dev/null
wait_sup_exit "$ACTIVE_SUP_PID" 0
ACTIVE_SUP_PID=""
echo "  standby SIGKILL recovery verified: OK"

# ---- Scenario 12/12: Production security gate (test IPC disabled without NOVA_LOCK_TEST_MODE=1) ----
echo "=== [LOCK 12/12] Security gate (test IPC disabled in production mode) ==="
env -u NOVA_LOCK_TEST_MODE "$NOVA_LOCK" &
ACTIVE_SUP_PID=$!
wait_lock_state "$PRIMARY_QML" 's.get("locked") is True and s.get("secure") is True' >/dev/null
RES="$(qs -p "$PRIMARY_QML" ipc call lock test_unlock 2>/dev/null || true)"
if [[ "$RES" != "disabled" ]]; then
    echo "FAIL: test_unlock was NOT disabled without NOVA_LOCK_TEST_MODE=1 (got: $RES)" >&2
    exit 1
fi
RES2="$(qs -p "$PRIMARY_QML" ipc call lock test_type 'pw' 2>/dev/null || true)"
if [[ "$RES2" != "disabled" ]]; then
    echo "FAIL: test_type was NOT disabled without NOVA_LOCK_TEST_MODE=1 (got: $RES2)" >&2
    exit 1
fi
sleep 0.4
wait_lock_state "$PRIMARY_QML" 's.get("locked") is True and s.get("secure") is True' >/dev/null
echo "  production IPC gate blocked test_unlock/test_type & stayed locked: OK"

# Cleanly terminate Scenario 12's isolated compositor and supervisor
kill "$HYPR_PID" 2>/dev/null || true
wait "$ACTIVE_SUP_PID" 2>/dev/null || true
ACTIVE_SUP_PID=""
HYPR_PID=""

if command -v faillock >/dev/null 2>&1; then
    FL_VALID="$(faillock --user "${USER:-$(id -un)}" 2>/dev/null | grep -cE '\bV$' || true)"
    if [[ "$FL_VALID" -ne 0 ]]; then
        echo "FAIL: faillock has $FL_VALID valid failed attempt(s) for user!" >&2
        exit 1
    fi
    echo "  faillock clean (0 valid failed entries): OK"
fi

echo "=== ALL 12 ISOLATED 3-TIER LOCK STRESS SCENARIOS PASSED ==="
