import QtQuick
import Quickshell

// Process control actions (suspend, kill, tree-kill, nice, efficiency mode) for AppsTab.
Item {
    id: actions

    visible: false
    width: 0
    height: 0

    property string confirmKillKey: ""

    signal refreshRequested()

    Timer {
        id: confirmResetTimer
        interval: 3500
        onTriggered: actions.confirmKillKey = ""
    }

    Timer {
        id: postActionRefresh
        interval: 450
        onTriggered: actions.refreshRequested()
    }

    function clearConfirm() {
        actions.confirmKillKey = "";
    }

    function toggleSuspendPid(pid, isCurrentlyStopped) {
        const p = parseInt(pid, 10);
        if (isNaN(p) || p <= 1) return;
        Quickshell.execDetached(["kill", isCurrentlyStopped ? "-CONT" : "-STOP", String(p)]);
        postActionRefresh.restart();
    }

    function requestKill(key, pid, sig) {
        const p = parseInt(pid, 10);
        if (isNaN(p) || p <= 1) return;
        if (actions.confirmKillKey !== key) {
            actions.confirmKillKey = key;
            confirmResetTimer.restart();
            return;
        }
        actions.confirmKillKey = "";
        Quickshell.execDetached(["kill", sig === "KILL" ? "-KILL" : "-TERM", String(p)]);
        postActionRefresh.restart();
    }

    function requestKillTree(key, pids) {
        if (!Array.isArray(pids) || pids.length === 0) return;
        if (actions.confirmKillKey !== key) {
            actions.confirmKillKey = key;
            confirmResetTimer.restart();
            return;
        }
        actions.confirmKillKey = "";
        const args = ["kill", "-KILL"];
        for (let i = 0; i < pids.length; i++) {
            const p = parseInt(pids[i], 10);
            if (!isNaN(p) && p > 1) args.push(String(p));
        }
        if (args.length > 2) Quickshell.execDetached(args);
        postActionRefresh.restart();
    }

    function endTaskImmediate(pid, sig) {
        const p = parseInt(pid, 10);
        if (isNaN(p) || p <= 1) return;
        Quickshell.execDetached(["kill", sig === "KILL" ? "-KILL" : "-TERM", String(p)]);
        postActionRefresh.restart();
    }

    function endTreeImmediate(pids) {
        if (!Array.isArray(pids) || pids.length === 0) return;
        const args = ["kill", "-KILL"];
        for (let i = 0; i < pids.length; i++) {
            const p = parseInt(pids[i], 10);
            if (!isNaN(p) && p > 1) args.push(String(p));
        }
        if (args.length > 2) Quickshell.execDetached(args);
        postActionRefresh.restart();
    }

    function setProcessNice(pid, niceVal) {
        const p = parseInt(pid, 10);
        const n = parseInt(niceVal, 10);
        if (isNaN(p) || p <= 1 || isNaN(n)) return;
        Quickshell.execDetached(["renice", "-n", String(n), "-p", String(p)]);
        postActionRefresh.restart();
    }

    function setEfficiencyMode(pid) {
        const p = parseInt(pid, 10);
        if (isNaN(p) || p <= 1) return;
        Quickshell.execDetached(["renice", "-n", "19", "-p", String(p)]);
        Quickshell.execDetached(["ionice", "-c", "3", "-p", String(p)]);
        postActionRefresh.restart();
    }
}
