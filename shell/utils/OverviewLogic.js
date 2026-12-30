.pragma library

// Pure JS layout, filtering, keyboard navigation, and drag-hit logic for
// NOVA's Visual Workspace Overview (shared by QML and dual Qt6/Node test runners).

function _normAddr(raw) {
    const s = String(raw === undefined || raw === null ? "" : raw).trim();
    if (!s) return "";
    const withPrefix = s.indexOf("0x") === 0 ? s : ("0x" + s);
    return /^0x[0-9a-fA-F]+$/.test(withPrefix) ? withPrefix : "";
}

function _toWsArray(workspaces) {
    if (!workspaces) return [];
    if (Array.isArray(workspaces)) return workspaces;
    if (typeof workspaces.length === "number") {
        const out = [];
        for (let i = 0; i < workspaces.length; i++) out.push(workspaces[i]);
        return out;
    }
    return [];
}

function _normWindow(tl) {
    if (!tl) return null;
    const ipc = tl.lastIpcObject || {};
    if (ipc.mapped === false) return null;
    const wsId = (tl.workspace && Number(tl.workspace.id) > 0)
        ? Number(tl.workspace.id)
        : ((ipc.workspace && Number(ipc.workspace.id) > 0) ? Number(ipc.workspace.id) : 0);
    if (!(wsId > 0)) return null;
    const addr = _normAddr(ipc.address || tl.address || "");
    const title = String(tl.title || ipc.title || "").trim();
    const appClass = String(ipc.class || ipc.initialClass || tl.appClass || tl.className || "").trim();
    const atRaw = ipc.at || tl.at || null;
    const sizeRaw = ipc.size || tl.size || null;
    const at = (atRaw && atRaw.length >= 2) ? [Number(atRaw[0]) || 0, Number(atRaw[1]) || 0] : [0, 0];
    const size = (sizeRaw && sizeRaw.length >= 2) ? [Number(sizeRaw[0]) || 0, Number(sizeRaw[1]) || 0] : [0, 0];
    return {
        address: addr,
        title: title || appClass || "Window",
        appClass: appClass,
        workspaceId: wsId,
        at: at,
        size: size,
        floating: !!(ipc.floating || tl.floating),
        fullscreen: Number(ipc.fullscreen || tl.fullscreen || 0),
        focusHistoryID: (ipc.focusHistoryID !== undefined && ipc.focusHistoryID !== null)
            ? Number(ipc.focusHistoryID)
            : 999,
        activated: !!tl.activated,
        urgent: !!tl.urgent,
        waylandHandle: tl.wayland || tl.waylandHandle || null
    };
}

function buildWorkspaces(workspaces, toplevels, activeWsId, persistentCount, filterText) {
    const q = String(filterText || "").trim().toLowerCase();
    const filtering = q.length > 0;
    const activeId = Math.floor(Number(activeWsId || 0));
    const minPersistent = Math.max(1, Math.floor(Number(persistentCount || 5)));

    const wsMap = {};
    const ensureWs = function (id) {
        const n = Math.floor(Number(id || 0));
        if (!(n > 0)) return null;
        if (!wsMap[n]) {
            wsMap[n] = {
                id: n,
                name: String(n),
                isActive: n === activeId,
                windows: []
            };
        }
        return wsMap[n];
    };

    const existingIds = {};
    if (!filtering) {
        for (let i = 1; i <= minPersistent; i++) {
            ensureWs(i);
        }
    }
    if (activeId > 0) {
        existingIds[activeId] = true;
        if (!filtering) ensureWs(activeId);
    }

    const wsArr = _toWsArray(workspaces);
    for (let i = 0; i < wsArr.length; i++) {
        const w = wsArr[i];
        if (!w) continue;
        const id = Math.floor(Number(w.id || 0));
        if (!(id > 0)) continue;
        existingIds[id] = true;
        const entry = ensureWs(id);
        if (entry && w.name) entry.name = String(w.name);
    }

    const tlArr = _toWsArray(toplevels);
    let totalWindows = 0;
    for (let i = 0; i < tlArr.length; i++) {
        const nw = _normWindow(tlArr[i]);
        if (!nw) continue;
        existingIds[nw.workspaceId] = true;
        if (filtering) {
            const hay = (nw.title + " " + nw.appClass).toLowerCase();
            if (hay.indexOf(q) === -1) continue;
        }
        const entry = ensureWs(nw.workspaceId);
        if (entry) {
            entry.windows.push(nw);
            totalWindows += 1;
        }
    }

    const keys = Object.keys(wsMap).map(function (k) { return Number(k); });
    keys.sort(function (a, b) { return a - b; });

    const result = [];
    for (let i = 0; i < keys.length; i++) {
        const ws = wsMap[keys[i]];
        if (filtering && ws.windows.length === 0) continue;
        ws.windows.sort(function (a, b) {
            if (a.floating !== b.floating) return a.floating ? 1 : -1;
            if (a.focusHistoryID !== b.focusHistoryID) return a.focusHistoryID - b.focusHistoryID;
            return a.title.localeCompare(b.title);
        });
        result.push(ws);
    }

    let nextEmptyWsId = 1;
    while (existingIds[nextEmptyWsId] || wsMap[nextEmptyWsId]) {
        nextEmptyWsId += 1;
    }

    return {
        workspaces: result,
        totalWindows: totalWindows,
        nextEmptyWsId: nextEmptyWsId
    };
}

function computeMiniLayout(windows, monX, monY, monW, monH, boxW, boxH, gap) {
    const list = _toWsArray(windows);
    const n = list.length;
    if (n === 0) return [];

    const mx = Number(monX || 0);
    const my = Number(monY || 0);
    const mw = Math.max(1, Number(monW || 1920));
    const mh = Math.max(1, Number(monH || 1080));
    const bw = Math.max(1, Number(boxW || 320));
    const bh = Math.max(1, Number(boxH || 180));
    const g = Math.max(0, Number(gap === undefined || gap === null ? 4 : gap));
    const halfGap = g * 0.5;
    const minW = Math.min(28, bw);
    const minH = Math.min(20, bh);

    let allValidGeom = true;
    for (let i = 0; i < n; i++) {
        const sz = list[i] && list[i].size;
        if (!sz || !(Number(sz[0]) > 0 && Number(sz[1]) > 0)) {
            allValidGeom = false;
            break;
        }
    }

    const out = [];
    if (!allValidGeom) {
        const cols = Math.ceil(Math.sqrt(n));
        const rows = Math.ceil(n / cols);
        const cellW = (bw - g * (cols - 1)) / cols;
        const cellH = (bh - g * (rows - 1)) / rows;
        for (let i = 0; i < n; i++) {
            const c = i % cols;
            const r = Math.floor(i / cols);
            const win = list[i];
            out.push({
                win: win,
                x: Math.round(c * (cellW + g)),
                y: Math.round(r * (cellH + g)),
                w: Math.max(minW, Math.round(cellW)),
                h: Math.max(minH, Math.round(cellH)),
                zOrder: win.floating ? (20 + i) : i
            });
        }
        return out;
    }

    const sx = bw / mw;
    const sy = bh / mh;
    for (let i = 0; i < n; i++) {
        const win = list[i];
        const ax = Number(win.at[0] || 0) - mx;
        const ay = Number(win.at[1] || 0) - my;
        const ww = Number(win.size[0] || 0);
        const wh = Number(win.size[1] || 0);

        let rx = ax * sx + halfGap;
        let ry = ay * sy + halfGap;
        let rw = Math.max(minW, ww * sx - g);
        let rh = Math.max(minH, wh * sy - g);

        if (rx < 0) { rw += rx; rx = 0; }
        if (ry < 0) { rh += ry; ry = 0; }
        rw = Math.max(minW, Math.min(bw, rw));
        rh = Math.max(minH, Math.min(bh, rh));
        if (rx + rw > bw) rx = Math.max(0, bw - rw);
        if (ry + rh > bh) ry = Math.max(0, bh - rh);

        out.push({
            win: win,
            x: Math.round(rx),
            y: Math.round(ry),
            w: Math.round(rw),
            h: Math.round(rh),
            zOrder: win.floating ? (20 + i) : i
        });
    }
    return out;
}

function stepSelection(wsList, curWsIdx, curWinIdx, dx, dy) {
    const list = _toWsArray(wsList);
    const len = list.length;
    if (len === 0) return { wsIdx: -1, winIdx: -1 };

    let wi = Math.floor(Number(curWsIdx || 0));
    if (wi < 0 || wi >= len) wi = 0;
    let ti = Math.floor(Number(curWinIdx === undefined || curWinIdx === null ? -1 : curWinIdx));

    const stepX = Math.floor(Number(dx || 0));
    const stepY = Math.floor(Number(dy || 0));

    if (stepX !== 0) {
        wi = ((wi + stepX) % len + len) % len;
        const wins = (list[wi] && list[wi].windows) ? list[wi].windows : [];
        ti = wins.length > 0 ? 0 : -1;
        return { wsIdx: wi, winIdx: ti };
    }

    if (stepY !== 0) {
        const wins = (list[wi] && list[wi].windows) ? list[wi].windows : [];
        if (wins.length === 0) return { wsIdx: wi, winIdx: -1 };
        const base = ti < 0 ? 0 : ti;
        ti = ((base + stepY) % wins.length + wins.length) % wins.length;
        return { wsIdx: wi, winIdx: ti };
    }

    const curWins = (list[wi] && list[wi].windows) ? list[wi].windows : [];
    if (curWins.length === 0) ti = -1;
    else if (ti < 0 || ti >= curWins.length) ti = 0;
    return { wsIdx: wi, winIdx: ti };
}

function logicalMonitorSize(rawW, rawH, scale, transform) {
    const s = Number(scale);
    const effScale = (!isNaN(s) && s > 0) ? s : 1.0;
    const w = Math.max(1, Math.round(Math.max(1, Number(rawW || 1920)) / effScale));
    const h = Math.max(1, Math.round(Math.max(1, Number(rawH || 1080)) / effScale));
    const rot = Math.floor(Number(transform || 0)) % 2 !== 0;
    return rot ? { w: h, h: w } : { w: w, h: h };
}

function hitWorkspaceCard(dropX, dropY, rects) {
    const arr = _toWsArray(rects);
    const px = Number(dropX);
    const py = Number(dropY);
    if (isNaN(px) || isNaN(py)) return null;
    for (let i = 0; i < arr.length; i++) {
        const r = arr[i];
        if (!r) continue;
        if (px >= r.x && px <= r.x + r.w && py >= r.y && py <= r.y + r.h) {
            return { wsId: Number(r.wsId), isNew: !!r.isNew };
        }
    }
    return null;
}

function buildFixedWorkspaces(workspaces, toplevels, activeWsId, slotCount, filterText) {
    const count = Math.max(1, Math.floor(Number(slotCount || 10)));
    const q = String(filterText || "").trim().toLowerCase();
    const filtering = q.length > 0;
    const activeId = Math.floor(Number(activeWsId || 0));

    const wsMap = {};
    const slots = [];
    for (let id = 1; id <= count; id++) {
        const entry = {
            id: id,
            displayKey: id === 10 ? "0" : String(id),
            name: String(id),
            isActive: id === activeId,
            windows: [],
            matchedCount: 0,
            hasMatch: !filtering
        };
        wsMap[id] = entry;
        slots.push(entry);
    }

    const wsArr = _toWsArray(workspaces);
    for (let i = 0; i < wsArr.length; i++) {
        const w = wsArr[i];
        if (!w) continue;
        const id = Math.floor(Number(w.id || 0));
        if (wsMap[id] && w.name) wsMap[id].name = String(w.name);
    }

    const tlArr = _toWsArray(toplevels);
    let totalWindows = 0;
    let activeCount = 0;
    for (let i = 0; i < tlArr.length; i++) {
        const nw = _normWindow(tlArr[i]);
        if (!nw) continue;
        const entry = wsMap[nw.workspaceId];
        if (!entry) continue;
        const hay = (nw.title + " " + nw.appClass).toLowerCase();
        nw.matchesFilter = !filtering || hay.indexOf(q) !== -1;
        entry.windows.push(nw);
        totalWindows += 1;
        if (nw.matchesFilter) entry.matchedCount += 1;
    }

    for (let i = 0; i < slots.length; i++) {
        const ws = slots[i];
        ws.hasMatch = !filtering || ws.matchedCount > 0;
        if (ws.windows.length > 0) activeCount += 1;
        ws.windows.sort(function (a, b) {
            if (a.floating !== b.floating) return a.floating ? 1 : -1;
            if (a.focusHistoryID !== b.focusHistoryID) return a.focusHistoryID - b.focusHistoryID;
            return a.title.localeCompare(b.title);
        });
    }

    return {
        workspaces: slots,
        totalWindows: totalWindows,
        activeCount: activeCount,
        filtering: filtering
    };
}

function stepGridSelection(wsCount, curIdx, cols, dx, dy) {
    const n = Math.floor(Number(wsCount || 0));
    if (n <= 0) return -1;
    const c = Math.max(1, Math.floor(Number(cols || 5)));
    let idx = Math.floor(Number(curIdx === undefined || curIdx === null ? 0 : curIdx));
    if (idx < 0 || idx >= n) idx = 0;
    const stepX = Math.floor(Number(dx || 0));
    const stepY = Math.floor(Number(dy || 0));

    if (stepX !== 0) {
        return ((idx + stepX) % n + n) % n;
    }
    if (stepY !== 0) {
        const target = idx + stepY * c;
        if (target >= 0 && target < n) return target;
        const rows = Math.ceil(n / c);
        const col = idx % c;
        let row = Math.floor(idx / c);
        row = ((row + stepY) % rows + rows) % rows;
        const wrapped = row * c + col;
        return wrapped < n ? wrapped : (n - 1);
    }
    return idx;
}

function modelSignature(model) {
    if (!model || !Array.isArray(model.workspaces)) return "";
    const parts = [];
    for (let i = 0; i < model.workspaces.length; i++) {
        const ws = model.workspaces[i];
        if (!ws) continue;
        const wins = Array.isArray(ws.windows) ? ws.windows : [];
        if (wins.length === 0) continue;
        const wparts = [];
        for (let j = 0; j < wins.length; j++) {
            const w = wins[j];
            if (!w) continue;
            const at = Array.isArray(w.at) ? w.at : [0, 0];
            const sz = Array.isArray(w.size) ? w.size : [0, 0];
            wparts.push(
                String(w.address || "") + ":" +
                Math.round(Number(at[0] || 0)) + "," +
                Math.round(Number(at[1] || 0)) + ":" +
                Math.round(Number(sz[0] || 0)) + "x" +
                Math.round(Number(sz[1] || 0)) + ":" +
                (w.floating ? "1" : "0")
            );
        }
        parts.push(String(ws.id) + "[" + wparts.join(";") + "]");
    }
    return parts.join("|");
}
