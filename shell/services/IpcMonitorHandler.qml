import QtQuick
import Quickshell
import Quickshell.Hyprland
import "../modules/island/tasks/MonitorHistory.js" as MonHist
import "."

// Monitor & process domain IPC action dispatcher for IslandIpc.
QtObject {
    id: root

    property var snapshots: null

    function _isProtectedProc(name) {
        const n = String(name || "").trim().toLowerCase();
        const blocked = [
            "systemd", "hyprland", "qs", "quickshell", "nova-daemon",
            "dbus-broker", "dbus-broker-lau", "pipewire", "wireplumber",
            "xwayland", "login", "sddm", "agetty", "kwin", "init"
        ];
        return blocked.indexOf(n) !== -1;
    }

    function _resolveProcessTarget(args) {
        const plist = TaskMonitor.processes || [];
        const hasPid = args.pid !== undefined && args.pid !== null && !isNaN(Number(args.pid));
        const wantPid = hasPid ? Math.floor(Number(args.pid)) : 0;
        const nameQ = String(args.name || "").trim().toLowerCase();
        if (wantPid <= 0 && !nameQ) return { error: "Provide pid or process name." };

        let target = null;
        if (wantPid > 0) {
            for (let i = 0; i < plist.length; i++) {
                if (plist[i] && Number(plist[i].pid) === wantPid) { target = plist[i]; break; }
            }
            if (!target) target = { pid: wantPid, comm: "", rssKb: 0, cpu: 0, gpu: 0, state: "S", ppid: 0 };
        } else {
            const exact = [];
            const partial = [];
            for (let i = 0; i < plist.length; i++) {
                const p = plist[i];
                if (!p) continue;
                const c = String(p.comm || "").toLowerCase();
                if (c === nameQ) exact.push(p);
                else if (c.indexOf(nameQ) !== -1) partial.push(p);
            }
            const pool = exact.length > 0 ? exact : partial;
            if (pool.length === 0) return { error: "No running process matching '" + args.name + "'." };
            pool.sort((a, b) => Number(b.rssKb || 0) - Number(a.rssKb || 0));
            target = pool[0];
        }

        const tPid = Number(target.pid || 0);
        const children = [];
        for (let i = 0; i < plist.length && children.length < 15; i++) {
            const p = plist[i];
            if (p && Number(p.ppid || 0) === tPid && Number(p.pid || 0) !== tPid) {
                children.push({
                    pid: Number(p.pid || 0),
                    name: String(p.comm || ""),
                    cpuPct: Number(p.cpu || 0),
                    ramMb: Math.round(Number(p.rssKb || 0) / 1024),
                    gpuPct: Number(p.gpu || 0),
                    state: String(p.state || "S")
                });
            }
        }
        let hasWindow = false;
        const wins = Hyprland.toplevels ? Hyprland.toplevels.values : [];
        for (let i = 0; i < wins.length; i++) {
            const ipc = (wins[i] && wins[i].lastIpcObject) ? wins[i].lastIpcObject : null;
            if (ipc && Number(ipc.pid || 0) === tPid) { hasWindow = true; break; }
        }
        const avail = [];
        if (hasWindow) avail.push("focus_window");
        if (tPid > 0) {
            avail.push(String(target.state || "") === "T" ? "resume" : "suspend");
            avail.push("efficiency", "priority");
        }
        if (tPid > 1 && !root._isProtectedProc(target.comm)) {
            avail.push("end_task", "end_tree");
        }
        return { target: target, children: children, hasWindow: hasWindow, availableActions: avail };
    }

    function dispatchMonitor(action, args) {
        if (action === "focus_peak") {
            const rawMetric = String(args.metric || "").trim().toLowerCase();
            let m = rawMetric || String(IslandState.monitorFocusMetric || "cpu");
            if (m === "overview" || !m) m = "cpu";
            if (["cpu", "memory", "disk", "network", "gpu"].indexOf(m) === -1) {
                return root.snapshots.err("Invalid metric. Use: cpu, memory, disk, network, gpu.");
            }
            const r = String(args.range || "").trim().toLowerCase();
            const validRange = (["3m", "15m", "1h", "24h"].indexOf(r) !== -1) ? r : "";
            const peakIndex = Math.max(1, Math.min(3, Math.floor(Number(args.peak_index || 1))));
            const step = String(args.step || "").trim().toLowerCase();

            const meta = TaskMonitor.historyMeta || [];
            const rawSpikes = MonHist.topSpikesForMetric(meta, m, 3) || [];
            const spikesOut = [];
            for (let i = 0; i < rawSpikes.length; i++) {
                const sp = rawSpikes[i];
                const snap = MonHist.findSnapshotForIndex(meta, sp.index);
                const topArr = (snap && snap.snapEntry && snap.snapEntry.top && Array.isArray(snap.snapEntry.top[m]))
                    ? snap.snapEntry.top[m].slice(0, 3)
                    : [];
                spikesOut.push({
                    rank: i + 1,
                    timeLabel: String(sp.timeLabel || ""),
                    value: Number(sp.value || 0),
                    topConsumers: topArr
                });
            }

            IslandState.monitorFocusMetric = m;
            if (validRange) IslandState.monitorRange = validRange;
            IslandState.enqueueMonitorCommand({
                kind: "focus_peak",
                metric: m,
                range: validRange,
                peakIndex: peakIndex,
                step: step
            });
            IslandState.openMode("apps");
            const selected = (spikesOut.length >= peakIndex) ? spikesOut[peakIndex - 1] : null;
            return root.snapshots.ok(
                "monitor",
                action,
                step === "clear"
                    ? ("Cleared " + m + " peak pin")
                    : (selected ? ("Pinned " + m + " peak #" + peakIndex + " (" + selected.value + " at " + selected.timeLabel + ")") : ("Focused " + m + " peak view")),
                { metric: m, range: IslandState.monitorRange, step: step, peakIndex: peakIndex, selectedSpike: selected, spikes: spikesOut }
            );
        }
        if (action === "list_processes") {
            const sortKey = String(args.sort || "cpu").trim().toLowerCase();
            const q = String(args.query || "").trim().toLowerCase();
            const limit = Math.max(1, Math.min(25, Math.floor(Number(args.limit || 12))));
            const plist = TaskMonitor.processes || [];
            const childCountByPid = ({});
            for (let i = 0; i < plist.length; i++) {
                const pp = Number((plist[i] && plist[i].ppid) || 0);
                if (pp > 0) childCountByPid[pp] = (childCountByPid[pp] || 0) + 1;
            }
            const winPids = ({});
            const wins = Hyprland.toplevels ? Hyprland.toplevels.values : [];
            for (let i = 0; i < wins.length; i++) {
                const ipc = (wins[i] && wins[i].lastIpcObject) ? wins[i].lastIpcObject : null;
                if (ipc && Number(ipc.pid || 0) > 0) winPids[Number(ipc.pid)] = true;
            }
            const filtered = [];
            for (let i = 0; i < plist.length; i++) {
                const p = plist[i];
                if (!p) continue;
                const nm = String(p.comm || "");
                if (q && nm.toLowerCase().indexOf(q) === -1 && String(p.pid || "").indexOf(q) === -1) continue;
                filtered.push(p);
            }
            filtered.sort((a, b) => {
                if (sortKey === "ram") return Number(b.rssKb || 0) - Number(a.rssKb || 0);
                if (sortKey === "disk") return (Number(b.diskReadBps || 0) + Number(b.diskWriteBps || 0)) - (Number(a.diskReadBps || 0) + Number(a.diskWriteBps || 0));
                if (sortKey === "net") return (Number(b.netRxBps || 0) + Number(b.netTxBps || 0)) - (Number(a.netRxBps || 0) + Number(a.netTxBps || 0));
                if (sortKey === "gpu") return Number(b.gpu || 0) - Number(a.gpu || 0);
                if (sortKey === "name") return String(a.comm || "").localeCompare(String(b.comm || ""));
                return Number(b.cpu || 0) - Number(a.cpu || 0);
            });
            const out = filtered.slice(0, limit).map(p => ({
                pid: Number(p.pid || 0),
                name: String(p.comm || ""),
                isApp: !!winPids[Number(p.pid || 0)],
                hasWindow: !!winPids[Number(p.pid || 0)],
                childCount: Number(childCountByPid[Number(p.pid || 0)] || 0),
                cpuPct: Number(p.cpu || 0),
                ramMb: Math.round(Number(p.rssKb || 0) / 1024),
                gpuPct: Number(p.gpu || 0),
                state: String(p.state || "S")
            }));
            IslandState.monitorFocusMetric = "";
            if (args.query !== undefined) IslandState.monitorFilterText = String(args.query || "").trim();
            IslandState.enqueueMonitorCommand({ kind: "list_processes", sort: sortKey, query: args.query });
            IslandState.openMode("apps");
            return root.snapshots.ok("monitor", action, out.length + " process(es) sorted by " + sortKey, { sort: sortKey, processes: out });
        }
        if (action === "expand_process") {
            const res = root._resolveProcessTarget(args);
            if (res.error) return root.snapshots.err(res.error);
            const t = res.target;
            const expanded = (args.expanded === undefined || args.expanded === null) ? null : !!args.expanded;
            IslandState.monitorFocusMetric = "";
            IslandState.enqueueMonitorCommand({ kind: "expand_process", pid: Number(t.pid || 0), name: String(t.comm || ""), expanded: expanded });
            IslandState.openMode("apps");
            return root.snapshots.ok(
                "monitor",
                action,
                "Toggled expand for " + (t.comm || ("PID " + t.pid)) + " (" + res.children.length + " child proc(s))",
                { pid: Number(t.pid || 0), name: String(t.comm || ""), childCount: res.children.length, children: res.children }
            );
        }
        if (action === "inspect_process") {
            if (args.clear === true) {
                IslandState.enqueueMonitorCommand({ kind: "inspect_process", clear: true });
                return root.snapshots.ok("monitor", action, "Cleared process inspector", { cleared: true });
            }
            const res = root._resolveProcessTarget(args);
            if (res.error) return root.snapshots.err(res.error);
            const t = res.target;
            if (Number(t.pid || 0) > 0 && typeof TaskMonitor.inspectPid === "function") {
                TaskMonitor.inspectPid(Number(t.pid));
            }
            IslandState.monitorFocusMetric = "";
            IslandState.enqueueMonitorCommand({ kind: "inspect_process", pid: Number(t.pid || 0), name: String(t.comm || "") });
            IslandState.openMode("apps");
            return root.snapshots.ok(
                "monitor",
                action,
                "Inspecting " + (t.comm || ("PID " + t.pid)),
                {
                    pid: Number(t.pid || 0),
                    name: String(t.comm || ""),
                    cpuPct: Number(t.cpu || 0),
                    ramMb: Math.round(Number(t.rssKb || 0) / 1024),
                    gpuPct: Number(t.gpu || 0),
                    state: String(t.state || "S"),
                    hasWindow: res.hasWindow,
                    childCount: res.children.length,
                    availableActions: res.availableActions
                }
            );
        }
        if (action === "open_menu") {
            if (args.close === true) {
                IslandState.enqueueMonitorCommand({ kind: "open_menu", close: true });
                return root.snapshots.ok("monitor", action, "Closed process menu", { closed: true });
            }
            const res = root._resolveProcessTarget(args);
            if (res.error) return root.snapshots.err(res.error);
            const t = res.target;
            IslandState.monitorFocusMetric = "";
            IslandState.enqueueMonitorCommand({ kind: "open_menu", pid: Number(t.pid || 0), name: String(t.comm || "") });
            IslandState.openMode("apps");
            return root.snapshots.ok(
                "monitor",
                action,
                "Opened menu for " + (t.comm || ("PID " + t.pid)),
                { pid: Number(t.pid || 0), name: String(t.comm || ""), hasWindow: res.hasWindow, state: String(t.state || "S"), availableActions: res.availableActions }
            );
        }
        if (action === "process_action") {
            const act = String(args.menu_action || "").trim().toLowerCase();
            if (["focus_window", "suspend", "resume", "efficiency", "priority", "end_task", "end_tree"].indexOf(act) === -1) {
                return root.snapshots.err("Invalid menu_action. Use: focus_window, suspend, resume, efficiency, priority, end_task, end_tree.");
            }
            if ((act === "end_task" || act === "end_tree") && args.confirm !== true) {
                return root.snapshots.err("Pass confirm=true after asking the user before ending a process or tree.", { requiresConfirmation: true });
            }
            const res = root._resolveProcessTarget(args);
            if (res.error) return root.snapshots.err(res.error);
            const t = res.target;
            const pid = Number(t.pid || 0);
            if ((act === "suspend" || act === "end_task" || act === "end_tree") && (pid <= 1 || root._isProtectedProc(t.comm))) {
                return root.snapshots.err("Protected system process '" + (t.comm || pid) + "' cannot be modified.");
            }
            const niceVal = Math.max(-10, Math.min(19, Math.floor(Number(args.nice || 0))));
            IslandState.enqueueMonitorCommand({
                kind: "process_action",
                pid: pid,
                name: String(t.comm || ""),
                menuAction: act,
                nice: niceVal
            });
            IslandState.openMode("apps");
            return root.snapshots.ok(
                "monitor",
                action,
                "Triggered " + act + " on " + (t.comm || ("PID " + pid)),
                { pid: pid, name: String(t.comm || ""), menuAction: act, nice: niceVal }
            );
        }
        if (action === "summary") {
            const plist = TaskMonitor.processes || [];
            const topCpu = plist.slice().sort((a, b) => Number(b.cpu || 0) - Number(a.cpu || 0)).slice(0, 5).map(p => ({
                pid: p.pid, name: String(p.comm || ""), cpuPct: Number(p.cpu || 0), ramMb: Math.round(Number(p.rssKb || 0) / 1024), gpuPct: Number(p.gpu || 0)
            }));
            const topRam = plist.slice().sort((a, b) => Number(b.rssKb || 0) - Number(a.rssKb || 0)).slice(0, 5).map(p => ({
                pid: p.pid, name: String(p.comm || ""), ramMb: Math.round(Number(p.rssKb || 0) / 1024), cpuPct: Number(p.cpu || 0)
            }));
            return root.snapshots.ok("monitor", action, "CPU " + Math.round(TaskMonitor.cpuPct) + "% · RAM " + Math.round(TaskMonitor.ramPct) + "% · GPU " + Math.round(TaskMonitor.gpuPct) + "%", {
                cpuPct: Math.round(Number(TaskMonitor.cpuPct || 0) * 10) / 10,
                ramPct: Math.round(Number(TaskMonitor.ramPct || 0) * 10) / 10,
                ramUsedGb: Math.round(Number(TaskMonitor.ramUsedGb || 0) * 100) / 100,
                ramTotalGb: Math.round(Number(TaskMonitor.ramTotalGb || 0) * 100) / 100,
                gpuPct: Math.round(Number(TaskMonitor.gpuPct || 0) * 10) / 10,
                tempC: TaskMonitor.tempC,
                batWatts: Math.round(Number(TaskMonitor.batWatts || 0) * 10) / 10,
                procsTotal: TaskMonitor.procsTotal,
                paused: !!TaskMonitor.paused,
                anomalies: TaskMonitor.procAnomalies || ({}),
                nvmeSmart: TaskMonitor.nvmeSmart || ({}),
                topCpu: topCpu,
                topRam: topRam
            });
        }
        if (action === "unfocus") {
            IslandState.monitorFocusMetric = "";
            IslandState.enqueueMonitorCommand({ kind: "focus_peak", step: "clear" });
            IslandState.monitorCommandSerial += 1;
            IslandState.openMode("apps");
            return root.snapshots.ok("monitor", action, "Monitor view: overview", { metric: "", range: IslandState.monitorRange });
        }
        if (action === "focus_metric") {
            const m = String(args.metric || "").trim().toLowerCase();
            if (["cpu", "memory", "disk", "network", "gpu", "overview", "none", "all", ""].indexOf(m) === -1) {
                return root.snapshots.err("Invalid metric. Use: cpu, memory, disk, network, gpu, overview.");
            }
            const clearFocus = (m === "" || m === "overview" || m === "none" || m === "all");
            IslandState.monitorFocusMetric = clearFocus ? "" : m;
            if (clearFocus) {
                IslandState.enqueueMonitorCommand({ kind: "focus_peak", step: "clear" });
            }
            const r = String(args.range || "").trim().toLowerCase();
            if (["3m", "15m", "1h", "24h"].indexOf(r) !== -1) IslandState.monitorRange = r;
            IslandState.monitorCommandSerial += 1;
            IslandState.openMode("apps");
            return root.snapshots.ok("monitor", action, "Monitor view: " + (clearFocus ? "overview" : m), { metric: IslandState.monitorFocusMetric, range: IslandState.monitorRange });
        }
        if (action === "set_range") {
            const r = String(args.range || "").trim().toLowerCase();
            if (["3m", "15m", "1h", "24h"].indexOf(r) === -1) {
                return root.snapshots.err("Invalid range. Use: 3m, 15m, 1h, 24h.");
            }
            IslandState.monitorRange = r;
            IslandState.monitorCommandSerial += 1;
            return root.snapshots.ok("monitor", action, "Monitor range: " + r, { range: r });
        }
        if (action === "filter") {
            const q = String(args.query || "").trim();
            IslandState.monitorFocusMetric = "";
            IslandState.monitorFilterText = q;
            IslandState.monitorCommandSerial += 1;
            IslandState.openMode("apps");
            return root.snapshots.ok("monitor", action, q ? ("Filtered Monitor: " + q) : "Cleared Monitor filter", { query: q });
        }
        if (action === "pause") {
            TaskMonitor.paused = true;
            return root.snapshots.ok("monitor", action, "Monitor paused", { paused: true });
        }
        if (action === "resume") {
            TaskMonitor.paused = false;
            TaskMonitor.requestFullSample(true);
            return root.snapshots.ok("monitor", action, "Monitor resumed", { paused: false });
        }
        if (action === "nvme_smart") {
            TaskMonitor.fetchNvmeSmart(true);
            return root.snapshots.ok("monitor", action, "NVMe SMART refreshed", { nvmeSmart: TaskMonitor.nvmeSmart || ({}) });
        }
        if (action === "signal_process") {
            const sigName = String(args.signal || "term").trim().toLowerCase();
            let sigFlag = "-TERM";
            if (sigName === "stop" || sigName === "suspend") sigFlag = "-STOP";
            else if (sigName === "cont" || sigName === "resume") sigFlag = "-CONT";
            else if (sigName === "kill") sigFlag = "-KILL";
            else if (sigName !== "term") return root.snapshots.err("Invalid signal. Use: term, kill, stop, cont.");
            if ((sigName === "term" || sigName === "kill") && args.confirm !== true) {
                return root.snapshots.err("Pass confirm=true after asking the user before terminating a process.", { requiresConfirmation: true });
            }

            const plist = TaskMonitor.processes || [];
            let target = null;
            if (args.pid !== undefined && args.pid !== null && !isNaN(Number(args.pid))) {
                const wantPid = Math.floor(Number(args.pid));
                if (wantPid <= 1) return root.snapshots.err("Refusing to signal PID <= 1.");
                for (let i = 0; i < plist.length; i++) {
                    if (plist[i] && Number(plist[i].pid) === wantPid) { target = plist[i]; break; }
                }
                if (!target) target = { pid: wantPid, comm: "" };
            } else {
                const nameQ = String(args.name || "").trim().toLowerCase();
                if (!nameQ) return root.snapshots.err("Provide pid or process name.");
                const matches = [];
                for (let i = 0; i < plist.length; i++) {
                    const p = plist[i];
                    if (p && String(p.comm || "").toLowerCase() === nameQ) matches.push(p);
                }
                if (matches.length === 0) return root.snapshots.err("No running process named '" + args.name + "'.");
                if (matches.length > 1) return root.snapshots.err("Multiple PIDs named '" + args.name + "'. Pass a specific pid.");
                target = matches[0];
            }
            if (root._isProtectedProc(target.comm)) {
                return root.snapshots.err("Protected system process '" + target.comm + "' cannot be signaled.");
            }
            Quickshell.execDetached(["kill", sigFlag, String(target.pid)]);
            return root.snapshots.ok("monitor", action, "Sent " + sigFlag + " to PID " + target.pid + (target.comm ? (" (" + target.comm + ")") : ""), { pid: target.pid, comm: target.comm, signal: sigFlag });
        }
        return root.snapshots.err("Unknown monitor action '" + action + "'.");
    }
}
