pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import "../config"
import "../utils/MathEval.js" as MathEval
import "."

// Pure Search provider (Apps with cached index, @ Windows, = Safe Calculator, > Commands).
// Window/prompt operations are delegated to HyprlandService & PromptController.
Singleton {
    id: root

    // Compatibility forwards (phases 5+ will call PromptController/HyprlandService directly)
    readonly property bool hasUrgentPrompt: PromptController.hasUrgentPrompt
    readonly property bool urgentFocusActive: PromptController.urgentFocusActive

    function focusWindow(tl) { return HyprlandService.focusWindow(tl); }
    function focusQuestionCard() { return PromptController.focusQuestionCard(); }
    function yieldQuestionFocus() { return PromptController.yieldQuestionFocus(); }
    function approvalSourceLabel(req) { return PromptController.approvalSourceLabel(req); }
    function goToApprovalSource(req) { return PromptController.goToApprovalSource(req); }
    function goToQuestionSource(req) { return PromptController.goToQuestionSource(req); }
    function approveRequest(req) { return PromptController.approveRequest(req); }
    function denyRequest(req) { return PromptController.denyRequest(req); }
    function submitQuestionAnswers(req, answers) { return PromptController.submitQuestionAnswers(req, answers); }
    function skipQuestion(req) { return PromptController.skipQuestion(req); }
    function handlePromptAction(action) { return PromptController.handlePromptAction(action); }

    readonly property var commands: [
        {
            title: "NOVA Settings",
            subtitle: "Open standalone Settings (API pool, Voice, System, Agents)",
            glyph: "󰒓",
            badge: "SET",
            cmd: "settings:api"
        },
        {
            title: "API Keys & Gemini Failover",
            subtitle: "Manage multi-key Gemini pool & providers",
            glyph: "󰌆",
            badge: "SET",
            cmd: "settings:api"
        },
        {
            title: "Voice & Wake Word Settings",
            subtitle: "Tune barge-in threshold, wake word & Computer Use",
            glyph: "󰍬",
            badge: "SET",
            cmd: "settings:voice"
        },
        {
            title: "Lock Screen",
            subtitle: "Lock session natively with NOVA",
            glyph: "󰌾",
            badge: "CMD",
            cmd: "lock:screen"
        },
        {
            title: "Workspace Overview",
            subtitle: "Visual workspaces & live window previews",
            glyph: "󱂬",
            badge: "CMD",
            cmd: "overview:open"
        },
        {
            title: "Wallpaper & Palette",
            subtitle: "Pick wallpaper & switch Catppuccin / Auto accent",
            glyph: "󰸉",
            badge: "CMD",
            cmd: "wallpaper:picker"
        },
        {
            title: "Screenshot Area",
            subtitle: "Pick region, window, or screen inside NOVA notch",
            glyph: "󰹑",
            badge: "CMD",
            cmd: "capture:region"
        },
        {
            title: "Screenshot Full",
            subtitle: "Capture full screen & copy to clipboard",
            glyph: Icons.display,
            badge: "CMD",
            cmd: "capture:screen"
        },
        {
            title: "Screen Record",
            subtitle: "Record region or screen from NOVA notch",
            glyph: "󰕧",
            badge: "CMD",
            cmd: "capture:record"
        },
        {
            title: "Audio Mixer",
            subtitle: "Open PulseAudio / PipeWire volume control",
            glyph: Icons.volumeHigh,
            badge: "APP",
            cmd: ["pavucontrol"]
        },
        {
            title: "Network Settings",
            subtitle: "Open Wi-Fi & connection editor",
            glyph: "󰖩",
            badge: "APP",
            cmd: ["nm-connection-editor"]
        },
        {
            title: "Displays",
            subtitle: "Configure monitors & projector layout",
            glyph: "󰍺",
            badge: "APP",
            cmd: ["nwg-displays"]
        },
        {
            title: "Toggle Power Saver",
            subtitle: "Switch Balanced (120Hz) / Uni Saver (48Hz + 30%)",
            glyph: Icons.leaf,
            badge: "SYS",
            cmd: "powersaver"
        },
        {
            title: "Reload Hyprland",
            subtitle: "Reload compositor configuration",
            glyph: "󰑓",
            badge: "SYS",
            cmd: "hypr:reload"
        },
        {
            title: "Suspend",
            subtitle: "Put laptop to sleep",
            glyph: "󰤄",
            badge: "PWR",
            cmd: ["systemctl", "suspend"]
        },
        {
            title: "Reboot",
            subtitle: "Restart system",
            glyph: "󰜉",
            badge: "PWR",
            cmd: ["systemctl", "reboot"]
        },
        {
            title: "Shutdown",
            subtitle: "Power off system",
            glyph: Icons.power,
            badge: "PWR",
            cmd: ["systemctl", "poweroff"]
        }
    ]

    // Pre-normalized app metadata cache (avoids joining/lowercasing on every keystroke)
    readonly property var _appIndex: {
        const list = DesktopEntries.applications.values;
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const entry = list[i];
            if (!entry || entry.noDisplay || !entry.name) continue;
            const meta = [
                entry.genericName || "",
                entry.id || "",
                entry.comment || "",
                entry.keywords ? entry.keywords.join(" ") : ""
            ].join(" ").toLowerCase();
            out.push({
                entry: entry,
                title: entry.name,
                subtitle: entry.genericName || entry.comment || "",
                icon: entry.icon || "",
                badge: entry.runInTerminal ? "TTY" : "",
                meta: meta
            });
        }
        return out;
    }

    function fuzzyMatchScore(text, needle) {
        if (!text) return 0;
        const t = text.toLowerCase();
        if (t === needle) return 1000;
        if (t.startsWith(needle)) return 800;
        if (t.indexOf(" " + needle) !== -1 || t.indexOf("-" + needle) !== -1 || t.indexOf("_" + needle) !== -1) return 650;
        if (t.indexOf(needle) !== -1) return 500;
        let ti = 0;
        let ni = 0;
        while (ti < t.length && ni < needle.length) {
            if (t.charCodeAt(ti) === needle.charCodeAt(ni)) ni++;
            ti++;
        }
        return ni === needle.length ? 150 : 0;
    }

    function evalCalc(expr) {
        const cleaned = expr.trim();
        if (!cleaned) {
            return [{
                kind: "calc",
                title: "Calculator",
                subtitle: "Type an expression, e.g. = 2880 / 2  or  = sqrt(144) * 3",
                icon: "",
                glyph: Icons.calc,
                badge: "CALC",
                payload: ""
            }];
        }
        const res = MathEval.evaluate(cleaned);
        if (typeof res === "number" && isFinite(res)) {
            const formatted = Number.isInteger(res)
                ? String(res)
                : parseFloat(res.toFixed(8)).toString();
            return [{
                kind: "calc",
                title: "= " + formatted,
                subtitle: "Press Enter to copy result to clipboard",
                icon: "",
                glyph: Icons.calc,
                badge: "COPY",
                payload: formatted
            }];
        }
        return [{
            kind: "calc",
            title: "= ...",
            subtitle: "Keep typing a valid math expression",
            icon: "",
            glyph: Icons.calc,
            badge: "CALC",
            payload: ""
        }];
    }

    function queryWindows(rawSub) {
        const q = rawSub.trim().toLowerCase();
        const list = Hyprland.toplevels.values;
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const tl = list[i];
            if (!tl || !tl.title) continue;
            const cls = String((tl.lastIpcObject || {}).class || "");
            const wsId = tl.workspace ? tl.workspace.id : 0;
            const hay = (tl.title + " " + cls + " ws" + wsId).toLowerCase();
            if (q && hay.indexOf(q) === -1 && fuzzyMatchScore(tl.title, q) === 0) continue;
            const entry = cls ? DesktopEntries.heuristicLookup(cls) : null;
            out.push({
                kind: "window",
                title: tl.title,
                subtitle: cls || "Open window",
                icon: entry && entry.icon ? entry.icon : cls,
                glyph: Icons.window,
                badge: wsId > 0 ? "WS " + wsId : "",
                score: q ? (fuzzyMatchScore(tl.title, q) + fuzzyMatchScore(cls, q)) : (tl.activated ? 2000 : 100),
                payload: tl
            });
        }
        out.sort((a, b) => b.score - a.score);
        return out.slice(0, 30);
    }

    function queryCommands(rawSub) {
        const q = rawSub.trim().toLowerCase();
        const out = [];
        for (let i = 0; i < commands.length; i++) {
            const c = commands[i];
            const score = q ? Math.max(fuzzyMatchScore(c.title, q), c.subtitle.toLowerCase().indexOf(q) !== -1 ? 300 : 0) : (1000 - i);
            if (q && score === 0) continue;
            out.push({
                kind: "cmd",
                title: c.title,
                subtitle: c.subtitle,
                icon: "",
                glyph: c.glyph,
                badge: c.badge,
                score: score,
                payload: c.cmd
            });
        }
        out.sort((a, b) => b.score - a.score);
        return out.slice(0, 30);
    }

    function queryApps(rawQuery) {
        const q = rawQuery.trim().toLowerCase();
        const idx = root._appIndex;
        const out = [];
        for (let i = 0; i < idx.length; i++) {
            const item = idx[i];
            let score = 1;
            if (q) {
                score = fuzzyMatchScore(item.title, q);
                if (score < 300 && item.meta.indexOf(q) !== -1) score = 300;
                if (score === 0) continue;
            }
            out.push({
                kind: "app",
                title: item.title,
                subtitle: item.subtitle,
                icon: item.icon,
                glyph: Icons.apps,
                badge: item.badge,
                score: score,
                payload: item.entry
            });
        }
        if (!q) {
            out.sort((a, b) => a.title.localeCompare(b.title));
        } else {
            out.sort((a, b) => b.score - a.score || a.title.localeCompare(b.title));
        }
        return out.slice(0, 30);
    }

    function queryResults(rawQuery) {
        const trimmed = (rawQuery || "").trim();
        if (trimmed.startsWith("=")) return evalCalc(trimmed.slice(1));
        if (trimmed.startsWith("@")) return queryWindows(trimmed.slice(1));
        if (trimmed.startsWith(">")) return queryCommands(trimmed.slice(1));
        return queryApps(rawQuery || "");
    }

    function executeItem(item) {
        if (!item) return;
        if (item.kind === "app") {
            const entry = item.payload;
            if (entry.runInTerminal && entry.command && entry.command.length > 0) {
                const args = [];
                for (let i = 0; i < entry.command.length; i++) {
                    const tok = String(entry.command[i] || "").replace(/%%|(%[fFuUdDnNickvm])/g, (m, code) => code ? "" : "%");
                    if (tok.length > 0) args.push(tok);
                }
                if (args.length > 0) {
                    const launch = [Config.terminalBin];
                    if (entry.workingDirectory && String(entry.workingDirectory).length > 0) {
                        launch.push("--directory", String(entry.workingDirectory));
                    }
                    launch.push("-e");
                    Quickshell.execDetached(launch.concat(args));
                }
            } else {
                entry.execute();
            }
        } else if (item.kind === "window") {
            HyprlandService.focusWindow(item.payload);
        } else if (item.kind === "calc") {
            if (item.payload) ClipboardService.copyText(String(item.payload));
        } else if (item.kind === "cmd") {
            if (item.payload === "powersaver") PowerDisplayService.togglePowerSaver();
            else if (item.payload === "hypr:reload") DaemonClient.apiRequest("POST", "/api/system/hypr/dispatch", { mode: "reload" }, null, null);
            else if (item.payload === "overview:open") IslandState.openOverview();
            else if (item.payload === "wallpaper:picker") WallpaperService.openPicker();
            else if (item.payload === "lock:screen") LockService.lock();
            else if (typeof item.payload === "string" && item.payload.indexOf("capture:") === 0) {
                const sub = item.payload.slice(8);
                if (sub === "record") CaptureService.openPicker("record", "region");
                else CaptureService.openPicker("screenshot", sub || "region");
            }
            else if (typeof item.payload === "string" && item.payload.indexOf("settings:") === 0) {
                IslandState.openSettings(item.payload.slice(9));
            } else Quickshell.execDetached(item.payload);
        }
    }
}
