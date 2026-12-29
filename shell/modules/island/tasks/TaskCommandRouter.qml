import QtQuick
import "../../../services"

// External IPC/voice monitor command queue dispatcher for AppsTab.
Item {
    id: router

    visible: false
    width: 0
    height: 0

    required property var tm
    required property var processModel
    property var processesView: null
    property var metricFocusLoader: null
    property var pendingPeakCmd: null

    function findRowInModel(pid, name) {
        const wantPid = (pid !== undefined && pid !== null && !isNaN(Number(pid))) ? Math.floor(Number(pid)) : 0;
        const wantName = String(name || "").trim().toLowerCase();
        let fallback = null;
        for (let i = 0; i < router.processModel.count; i++) {
            const row = router.processModel.get(i);
            if (!row || row.rowKind === "section") continue;
            if (wantPid > 0 && Number(row.pid || 0) === wantPid) return row;
            if (wantName.length > 0) {
                const t = String(row.title || "").toLowerCase();
                const c = String(row.comm || "").toLowerCase();
                const b = String(row.badge || "").toLowerCase();
                if (c === wantName || t === wantName) return row;
                if (!fallback && (t.indexOf(wantName) !== -1 || c.indexOf(wantName) !== -1 || b.indexOf(wantName) !== -1)) {
                    fallback = row;
                }
            }
        }
        return fallback;
    }

    function applyPendingPeakIfReady() {
        if (router.pendingPeakCmd && router.metricFocusLoader && router.metricFocusLoader.item && typeof router.metricFocusLoader.item.applyPeakCommand === "function") {
            const pending = router.pendingPeakCmd;
            router.pendingPeakCmd = null;
            Qt.callLater(() => {
                if (router.metricFocusLoader && router.metricFocusLoader.item && typeof router.metricFocusLoader.item.applyPeakCommand === "function") {
                    router.metricFocusLoader.item.applyPeakCommand(pending);
                }
            });
        }
    }

    function applyExternalMonitorCommand() {
        router.tm.focusedMetric = IslandState.monitorFocusMetric || "";
        const extFilter = String(IslandState.monitorFilterText || "");
        if (extFilter !== router.tm.filterText) {
            if (router.processesView && typeof router.processesView.setSearchText === "function") {
                router.processesView.setSearchText(extFilter);
            } else {
                router.tm.filterText = extFilter;
            }
        }
        router.drainExternalMonitorCommands();
    }

    function drainExternalMonitorCommands() {
        const q = IslandState.monitorCommandQueue;
        if (!Array.isArray(q) || q.length === 0) return;
        IslandState.monitorCommandQueue = [];
        for (let i = 0; i < q.length; i++) {
            const cmd = q[i];
            if (!cmd || typeof cmd !== "object") continue;
            const kind = String(cmd.kind || "");
            if (kind === "focus_peak") {
                const targetMetric = String(cmd.metric || router.tm.focusedMetric || "cpu");
                router.tm.focusedMetric = targetMetric;
                if (cmd.range) {
                    IslandState.monitorRange = String(cmd.range);
                }
                if (router.metricFocusLoader && router.metricFocusLoader.status === Loader.Ready && router.metricFocusLoader.item && typeof router.metricFocusLoader.item.applyPeakCommand === "function") {
                    router.pendingPeakCmd = null;
                    router.metricFocusLoader.item.applyPeakCommand(cmd);
                } else {
                    router.pendingPeakCmd = cmd;
                }
                continue;
            }
            if (kind === "list_processes") {
                router.tm.focusedMetric = "";
                if (cmd.sort && ["cpu", "ram", "disk", "net", "gpu", "name"].indexOf(String(cmd.sort)) !== -1) {
                    router.tm.sortBy = String(cmd.sort);
                    router.tm.sortAsc = (router.tm.sortBy === "name");
                }
                if (cmd.query !== undefined) {
                    const qText = String(cmd.query || "");
                    if (router.processesView && typeof router.processesView.setSearchText === "function") router.processesView.setSearchText(qText);
                    else router.tm.filterText = qText;
                }
                router.tm.syncUnifiedModel();
                continue;
            }
            if (kind === "expand_process") {
                router.tm.focusedMetric = "";
                router.tm.syncUnifiedModel();
                const row = router.findRowInModel(cmd.pid, cmd.name);
                const targetPid = Number((row && row.pid) || cmd.pid || 0);
                if (targetPid > 0) {
                    const k = String(targetPid);
                    const copy = Object.assign({}, router.tm.expandedAppPids);
                    copy[k] = (cmd.expanded === undefined || cmd.expanded === null) ? !copy[k] : Boolean(cmd.expanded);
                    router.tm.expandedAppPids = copy;
                    router.tm.syncUnifiedModel();
                    if (row && router.processesView && typeof router.processesView.scrollToRowKey === "function") {
                        router.processesView.scrollToRowKey(row.rowKey);
                    }
                }
                continue;
            }
            if (kind === "inspect_process") {
                router.tm.focusedMetric = "";
                if (cmd.clear === true) {
                    router.tm.clearSelection();
                    continue;
                }
                router.tm.syncUnifiedModel();
                const row = router.findRowInModel(cmd.pid, cmd.name);
                if (row) {
                    router.tm.selectedRowKey = ""; // force selection open even if already selected
                    router.tm.selectRow(
                        row.rowKey, row.rowKind, row.pid, row.title || row.comm,
                        row.badge, row.winAddr, row.isTray, row.state,
                        row.cpu, row.rssKb, row.diskBps, row.netBps,
                        row.netRxBps, row.netTxBps, row.gpu, row.vramKb
                    );
                    if (router.processesView && typeof router.processesView.scrollToRowKey === "function") {
                        router.processesView.scrollToRowKey(row.rowKey);
                    }
                }
                continue;
            }
            if (kind === "open_menu") {
                router.tm.focusedMetric = "";
                if (cmd.close === true) {
                    if (router.processesView && typeof router.processesView.closeContextMenu === "function") router.processesView.closeContextMenu();
                    continue;
                }
                router.tm.syncUnifiedModel();
                const row = router.findRowInModel(cmd.pid, cmd.name);
                if (row && router.processesView && typeof router.processesView.openContextMenuForRowKey === "function") {
                    router.processesView.openContextMenuForRowKey(row.rowKey);
                }
                continue;
            }
            if (kind === "process_action") {
                if (router.processesView && typeof router.processesView.closeContextMenu === "function") router.processesView.closeContextMenu();
                router.tm.syncUnifiedModel();
                const row = router.findRowInModel(cmd.pid, cmd.name);
                const targetPid = Number((row && row.pid) || cmd.pid || 0);
                const act = String(cmd.menuAction || "");
                if (act === "focus_window" && row) {
                    router.tm.focusSelectedWindow(row.rowKey);
                } else if (act === "suspend" && targetPid > 1) {
                    router.tm.toggleSuspendPid(targetPid, false);
                } else if (act === "resume" && targetPid > 1) {
                    router.tm.toggleSuspendPid(targetPid, true);
                } else if (act === "efficiency" && targetPid > 1) {
                    router.tm.setEfficiencyMode(targetPid);
                } else if (act === "priority" && targetPid > 1) {
                    router.tm.setProcessNice(targetPid, Number(cmd.nice || 0));
                } else if (act === "end_task" && targetPid > 1) {
                    router.tm.endTaskImmediate(targetPid, "TERM");
                } else if (act === "end_tree" && targetPid > 1) {
                    const pids = (row && router.tm.appTreePids[row.rowKey]) ? router.tm.appTreePids[row.rowKey] : [targetPid];
                    router.tm.endTreeImmediate(pids);
                }
            }
        }
    }
}
