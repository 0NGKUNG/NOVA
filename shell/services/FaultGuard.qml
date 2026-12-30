pragma Singleton

import QtQuick
import Quickshell

// Structured error logger & per-module fault isolation registry.
// Persists JSONL fault records to ~/.local/share/nova/logs/errors.jsonl without
// blocking the UI thread or leaking shell/JSON escaping issues.
Singleton {
    id: root

    property var moduleHealth: ({})
    property var recentFaults: []
    property int faultCount: 0
    property string lastError: ""

    readonly property int maxRecentFaults: 30

    function logPath() {
        const xdg = String(Quickshell.env("XDG_DATA_HOME") || "").trim();
        const home = String(Quickshell.env("HOME") || "").trim();
        const base = xdg.length > 0 ? xdg : (home + "/.local/share");
        return base + "/nova/logs/errors.jsonl";
    }

    function reportFault(component, reason, actionTaken) {
        const comp = String(component || "unknown").trim() || "unknown";
        const msg = String(reason || "unspecified fault").trim() || "unspecified fault";
        const act = String(actionTaken || "isolated").trim() || "isolated";
        const ts = new Date().toISOString();

        const nextHealth = Object.assign({}, root.moduleHealth);
        nextHealth[comp] = {
            status: "faulted",
            reason: msg,
            actionTaken: act,
            ts: ts
        };
        root.moduleHealth = nextHealth;
        root.faultCount += 1;
        root.lastError = comp + ": " + msg;

        const nextRecent = root.recentFaults.slice();
        nextRecent.push({
            ts: ts,
            component: comp,
            severity: "error",
            reason: msg,
            actionTaken: act
        });
        while (nextRecent.length > root.maxRecentFaults) {
            nextRecent.shift();
        }
        root.recentFaults = nextRecent;

        console.warn("[NOVA-FAULT] component=" + comp + " reason=" + msg + " action=" + act);

        const targetPath = root.logPath();
        const py =
            "import json, os, sys\n" +
            "p, ts, comp, msg, act = sys.argv[1:6]\n" +
            "try:\n" +
            "    os.makedirs(os.path.dirname(p), exist_ok=True)\n" +
            "    rec = {'ts': ts, 'component': comp, 'severity': 'error', 'reason': msg, 'actionTaken': act}\n" +
            "    with open(p, 'a', encoding='utf-8') as f:\n" +
            "        f.write(json.dumps(rec, ensure_ascii=False) + '\\n')\n" +
            "except Exception:\n" +
            "    pass\n";
        try {
            Quickshell.execDetached(["python3", "-c", py, targetPath, ts, comp, msg, act]);
        } catch (_e) {
            // Logging failure must never crash the shell
        }
    }

    function markHealthy(component) {
        const comp = String(component || "unknown").trim() || "unknown";
        const cur = root.moduleHealth[comp];
        if (cur && cur.status === "healthy") return;
        const nextHealth = Object.assign({}, root.moduleHealth);
        nextHealth[comp] = {
            status: "healthy",
            ts: new Date().toISOString()
        };
        root.moduleHealth = nextHealth;
    }

    function clearSelftestFaults() {
        const key = "selftest:probe";
        const nextHealth = Object.assign({}, root.moduleHealth);
        if (Object.prototype.hasOwnProperty.call(nextHealth, key)) {
            delete nextHealth[key];
            root.moduleHealth = nextHealth;
        }
        const remaining = [];
        let removed = 0;
        for (let i = 0; i < root.recentFaults.length; i++) {
            const rec = root.recentFaults[i];
            if (rec && rec.component === key) {
                removed += 1;
            } else {
                remaining.push(rec);
            }
        }
        root.recentFaults = remaining;
        root.faultCount = Math.max(0, root.faultCount - removed);
        if (remaining.length > 0) {
            const last = remaining[remaining.length - 1];
            root.lastError = String(last.component || "unknown") + ": " + String(last.reason || "");
        } else {
            root.lastError = "";
        }
    }

    function debugHealth() {
        return {
            healthy: root.faultCount === 0,
            faultCount: Number(root.faultCount || 0),
            lastError: root.lastError,
            modules: root.moduleHealth,
            recentFaults: root.recentFaults
        };
    }
}
