#!/usr/bin/env bash
set -euo pipefail

# Real live Wayland E2E regression suite for NOVA Shell & Daemon.
# Verifies:
#   1. Fresh cold-start first expand on "search" (state + real Wayland screenshot pixel check)
#   2. 3x repeated Search open/close including rapid mid-animation reopen
#   3. All 7 tabs live sweep reaching Loader.Ready + visible + opacity >= 0.99
#   4. Wallpaper notch strip: no import card, 0 overflow, exact center-lock on open/next/prev
#   5. Zero QML runtime errors in the active Quickshell session log

TOK_FILE="${HOME}/.local/share/nova/ipc.token"
BASE_URL="http://127.0.0.1:47920"

echo "=== [E2E 1/6] Cold restart qs -c nova ==="
qs kill -c nova 2>/dev/null || pkill -f "qs -c nova" 2>/dev/null || true
sleep 0.6
qs -c nova -d >/dev/null

# Wait ONLY until IPC responds (no blind extra sleep so we test true cold-start expand!)
READY=0
for _ in $(seq 1 50); do
    if qs -c nova ipc call island debug_island_state >/dev/null 2>&1; then
        READY=1
        break
    fi
    sleep 0.1
done
if [ "$READY" -ne 1 ]; then
    echo "FAIL: qs -c nova IPC did not become ready within 5s"
    exit 1
fi

echo "=== [E2E 2/6] Immediate cold-start first expand on Search + real Wayland pixel check ==="
qs -c nova ipc call island open search >/dev/null
sleep 0.35
STATE_JSON="$(qs -c nova ipc call island debug_island_state)"
python3 - "$STATE_JSON" <<'PY'
import json, sys
s = json.loads(sys.argv[1])
assert s.get("open") is True, s
assert s.get("activeTab") == "search", s
assert s.get("displayedTab") == "search", s
assert s.get("pendingExpandReveal") is False, f"still pending reveal at 350ms: {s}"
assert s.get("activeLoaderNull") is False, f"activeLoader is null: {s}"
assert s.get("sizingLoaderNull") is False, f"sizingLoader is null: {s}"
assert s.get("activeLoaderStatus") == 1, f"loader not Ready: {s}"
assert s.get("activeLoaderOpacity", 0) >= 0.99, f"loader opacity too low: {s}"
assert s.get("activeLoaderVisible") is True, f"loader not visible: {s}"
assert s.get("expandedBodyOpacity", 0) >= 0.99, f"expandedBody opacity too low: {s}"
assert s.get("expandedBodyVisible") is True, f"expandedBody not visible: {s}"
print("Cold-start Search state OK:", {k: s[k] for k in ("activeTab", "expandedBodyOpacity", "activeLoaderStatus", "activeLoaderVisible", "prewarmIdx")})
PY

if [ -r "$TOK_FILE" ]; then
    TOK="$(tr -d '\r\n' < "$TOK_FILE")"
    MON_JSON="$(curl -sf -H "X-Nova-Token: $TOK" "$BASE_URL/api/system/hypr/monitors")"
    SHOT_BODY="$(python3 - "$MON_JSON" <<'PY'
import json, sys
raw = json.loads(sys.argv[1])
mons = raw if isinstance(raw, list) else raw.get("monitors", [])
m = next((x for x in mons if x.get("focused")), mons[0] if mons else None)
assert m, f"no monitor found: {raw}"
w = int(m.get("width", 1920) / float(m.get("scale", 1.0) or 1.0))
rw = min(620, w)
rx = max(0, (w - rw) // 2) + int(m.get("x", 0))
ry = int(m.get("y", 0))
print(json.dumps({"target": "region", "x": rx, "y": ry, "width": rw, "height": 420, "copyToClipboard": False}))
PY
)"
    SHOT_RES="$(curl -sf -X POST -H "X-Nova-Token: $TOK" -H "Content-Type: application/json" -d "$SHOT_BODY" "$BASE_URL/api/capture/screenshot")"
    SHOT_PATH="$(python3 - "$SHOT_RES" <<'PY'
import json, struct, sys, zlib
res = json.loads(sys.argv[1])
assert res.get("ok") is True and res.get("path"), res
path = res["path"]
# Pure-stdlib PNG decode (handles 8-bit RGB/RGBA with filter types 0..4)
data = open(path, "rb").read()
assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
pos = 8
w = h = color_type = bit_depth = 0
idat = bytearray()
while pos < len(data):
    ln = struct.unpack(">I", data[pos:pos+4])[0]
    ctype = data[pos+4:pos+8]
    chunk = data[pos+8:pos+8+ln]
    pos += 12 + ln
    if ctype == b"IHDR":
        w, h, bit_depth, color_type = struct.unpack(">IIBB", chunk[:10])
    elif ctype == b"IDAT":
        idat.extend(chunk)
    elif ctype == b"IEND":
        break
assert bit_depth == 8 and color_type in (2, 6), f"unexpected png fmt {bit_depth}/{color_type}"
bpp = 3 if color_type == 2 else 4
raw = zlib.decompress(bytes(idat))
stride = w * bpp
rows = []
rp = 0
prev = bytearray(stride)
def paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    return a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
for _ in range(h):
    flt = raw[rp]; rp += 1
    row = bytearray(raw[rp:rp+stride]); rp += stride
    if flt == 1:
        for i in range(bpp, stride): row[i] = (row[i] + row[i - bpp]) & 0xff
    elif flt == 2:
        for i in range(stride): row[i] = (row[i] + prev[i]) & 0xff
    elif flt == 3:
        for i in range(stride):
            a = row[i - bpp] if i >= bpp else 0
            row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xff
    elif flt == 4:
        for i in range(stride):
            a = row[i - bpp] if i >= bpp else 0
            b = prev[i]
            c = prev[i - bpp] if i >= bpp else 0
            row[i] = (row[i] + paeth(a, b, c)) & 0xff
    rows.append(row)
    prev = row
# Sample the inner expanded Search content area (y: 44..380, x: 40..w-40)
bright = 0
total = 0
luma_sum = 0.0
for y in range(min(44, h - 1), min(380, h), 2):
    row = rows[y]
    for x in range(min(40, w - 1), max(41, w - 40), 2):
        idx = x * bpp
        luma = 0.2126 * row[idx] + 0.7152 * row[idx + 1] + 0.0722 * row[idx + 2]
        luma_sum += luma
        if luma > 48:
            bright += 1
        total += 1
mean_luma = luma_sum / max(1, total)
bright_ratio = bright / max(1, total)
assert bright > 50, f"Search notch screenshot appears blank/black! bright={bright}/{total} mean_luma={mean_luma:.1f}"
print(f"PIXEL CHECK OK: bright={bright}/{total} ({bright_ratio*100:.1f}%) mean_luma={mean_luma:.1f}", file=sys.stderr)
print(path)
PY
)"
    rm -f "$SHOT_PATH"
else
    echo "WARN: daemon token not found; skipping pixel capture check"
fi

echo "=== [E2E 3/6] 3x repeat Search open/close (incl. rapid 60ms reopen) ==="
for i in 1 2 3; do
    qs -c nova ipc call island close >/dev/null
    if [ "$i" -eq 2 ]; then
        sleep 0.06
    else
        sleep 0.22
    fi
    qs -c nova ipc call island open search >/dev/null
    sleep 0.30
    STATE_JSON="$(qs -c nova ipc call island debug_island_state)"
    python3 - "$i" "$STATE_JSON" <<'PY'
import json, sys
i, s = sys.argv[1], json.loads(sys.argv[2])
assert s.get("activeLoaderNull") is False, f"cycle {i}: activeLoader null {s}"
assert s.get("activeLoaderStatus") == 1, f"cycle {i}: status {s}"
assert s.get("activeLoaderVisible") is True, f"cycle {i}: not visible {s}"
assert s.get("expandedBodyOpacity", 0) >= 0.99, f"cycle {i}: opacity {s}"
print(f"Search reopen cycle {i} OK")
PY
done

echo "=== [E2E 4/6] Live 7-tab sweep ==="
for tab in search agents chat system apps focus clip; do
    qs -c nova ipc call island open "$tab" >/dev/null
    sleep 0.32
    STATE_JSON="$(qs -c nova ipc call island debug_island_state)"
    python3 - "$tab" "$STATE_JSON" <<'PY'
import json, sys
tab, s = sys.argv[1], json.loads(sys.argv[2])
assert s.get("activeTab") == tab, f"{tab}: activeTab mismatch {s}"
assert s.get("displayedTab") == tab, f"{tab}: displayedTab mismatch {s}"
assert s.get("activeLoaderNull") is False, f"{tab}: activeLoader null {s}"
assert s.get("activeLoaderStatus") == 1, f"{tab}: not Ready {s}"
assert s.get("activeLoaderVisible") is True, f"{tab}: not visible {s}"
assert s.get("expandedBodyOpacity", 0) >= 0.99, f"{tab}: opacity {s}"
print(f"Tab {tab} OK")
PY
    if [ "$tab" = "clip" ]; then
        CLIP_SNAP="$(qs -c nova ipc call island state clip)"
        python3 - "$CLIP_SNAP" "$STATE_JSON" <<'PY'
import json, math, sys
snap = json.loads(sys.argv[1])
st = json.loads(sys.argv[2])
n = int(snap.get("content", {}).get("count", 0))
cols = max(3, min(5, n))
rows = math.ceil(n / cols) if n > 0 else 0
grid_h = 72 if rows == 0 else min(374, rows * 132)
expected_h = 30 + 96 + grid_h
actual_h = int(st.get("expandedHeight", 0))
assert abs(actual_h - expected_h) <= 2, f"clip height mismatch: n={n} rows={rows} expected={expected_h} actual={actual_h}"
print(f"Clip content-hug OK: items={n} rows={rows} height={actual_h}px")
PY
    fi
done
qs -c nova ipc call island close >/dev/null
sleep 0.25

echo "=== [E2E 5/6] Wallpaper notch strip center-lock, overflow & no-import check ==="
qs -c nova ipc call island wallpaper open >/dev/null
sleep 0.32
W1="$(qs -c nova ipc call island debug_island_state)"
qs -c nova ipc call island wallpaper next >/dev/null
sleep 0.28
W2="$(qs -c nova ipc call island debug_island_state)"
qs -c nova ipc call island wallpaper prev >/dev/null
sleep 0.28
W3="$(qs -c nova ipc call island debug_island_state)"
qs -c nova ipc call island wallpaper close >/dev/null

python3 - "$W1" "$W2" "$W3" <<'PY'
import json, sys
s1, s2, s3 = (json.loads(a)["wallpaper"] for a in sys.argv[1:4])
for label, w in (("open", s1), ("next", s2), ("prev", s3)):
    assert w.get("pickerOpen") is True, f"{label}: picker not open {w}"
    assert w.get("hasImportCard") is False, f"{label}: import card must NOT be in notch {w}"
    assert w.get("cardOverflowPx") == 0, f"{label}: card overflow {w}"
    assert w.get("cardHeight") <= w.get("listHeight") - 8, f"{label}: insufficient headroom {w}"
    assert abs(w.get("selectedCenterErrorPx", 999)) <= 1.5, f"{label}: not centered {w}"
if s1["cardCount"] > 1:
    assert s2["selectedIndex"] != s1["selectedIndex"], f"next did not move selection: {s1} -> {s2}"
    assert s3["selectedIndex"] == s1["selectedIndex"], f"prev did not return to start: {s1} -> {s3}"
print("Wallpaper strip E2E OK:", {"cards": s1["cardCount"], "openIdx": s1["selectedIndex"], "nextIdx": s2["selectedIndex"], "prevIdx": s3["selectedIndex"], "errOpen": s1["selectedCenterErrorPx"], "errNext": s2["selectedCenterErrorPx"], "errPrev": s3["selectedCenterErrorPx"]})
PY

echo "=== [E2E 6/6] Lock service readiness & Quickshell runtime log error check ==="
LOCK_JSON="$(qs -c nova ipc call island debug_lock_state)"
SEARCH_SNAP="$(qs -c nova ipc call island state search)"
python3 - "$LOCK_JSON" "$SEARCH_SNAP" <<'PY'
import json, sys
lk = json.loads(sys.argv[1])
sr = json.loads(sys.argv[2])
assert lk.get("locked") is False, lk
assert lk.get("unlocking") is False, lk
assert lk.get("authenticating") is False, lk
assert len(str(lk.get("currentUser", ""))) > 0, lk
assert "password" not in json.dumps(lk).lower(), f"password field leaked in debug_lock_state: {lk}"
cmds = sr.get("content", {}).get("commands", [])
assert "Lock Screen" in cmds, f"Lock Screen missing from Search commands: {cmds}"
print("Lock service E2E OK:", lk)
PY
LOG_TEXT="$(qs log -c nova --tail 120 2>&1 || true)"
BAD="$(printf '%s\n' "$LOG_TEXT" | grep -E 'TypeError|ReferenceError|Expand reveal fallback|Tab failed to load|Binding loop' || true)"
if [ -n "$BAD" ]; then
    echo "FAIL: QML runtime errors found:"
    echo "$BAD"
    exit 1
fi
echo "QML runtime log clean: OK"
echo "=== ALL LIVE E2E CHECKS PASSED ==="
