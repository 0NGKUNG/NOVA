pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "../config"

// Diagnostics, Hyprland keybind parser, clipboard copy, and safe service controls for NOVA Settings.
Singleton {
    id: root

    signal actionToast(bool ok, string message)

    property var shortcuts: []
    property bool shortcutsLoading: false
    property bool shortcutSaving: false
    property string _shortcutsBuf: ""
    property string _bindMutateBuf: ""

    property var diag: ({})
    property bool diagLoading: false
    property string _diagBuf: ""

    readonly property string hyprLuaPath: Config.configDir + "/hypr/hyprland.lua"
    readonly property string hyprConfPath: Config.configDir + "/hypr/hyprland.conf"
    readonly property string hyprConfigPath: PowerDisplayService.hyprConfigMode === "lua" ? hyprLuaPath : hyprConfPath
    readonly property string bindsScriptPath: Config.scriptPath("nova-hypr-binds.py")

    // ---- Shortcuts parser (reads active binds from hyprland.lua or hyprland.conf) ----
    Process {
        id: shortcutsProc
        running: false
        stdout: SplitParser {
            splitMarker: ""
            onRead: data => {
                root._shortcutsBuf += String(data || "");
            }
        }
        onExited: code => {
            root.shortcutsLoading = false;
            if (code === 0) {
                try {
                    const parsed = JSON.parse(root._shortcutsBuf || "[]");
                    if (Array.isArray(parsed)) root.shortcuts = parsed;
                } catch (e) {}
            }
            root._shortcutsBuf = "";
        }
    }

    function refreshShortcuts() {
        if (shortcutsProc.running) return;
        root.shortcutsLoading = true;
        root._shortcutsBuf = "";
        shortcutsProc.command = ["python3", root.bindsScriptPath, "list", root.hyprConfigPath];
        shortcutsProc.running = true;
    }

    // ---- Shortcuts mutator (rebind / add / delete via nova-hypr-binds.py) ----
    Process {
        id: bindMutateProc
        running: false
        stdout: SplitParser {
            splitMarker: ""
            onRead: data => {
                root._bindMutateBuf += String(data || "");
            }
        }
        onExited: code => {
            root.shortcutSaving = false;
            let ok = code === 0;
            let msg = ok ? "Shortcut updated & reloaded" : "Failed updating shortcut";
            try {
                const parsed = JSON.parse(root._bindMutateBuf || "{}");
                if (typeof parsed.ok === "boolean") ok = parsed.ok;
                if (parsed.message) msg = String(parsed.message);
                else if (parsed.error) msg = String(parsed.error);
            } catch (e) {}
            root._bindMutateBuf = "";
            root.actionToast(ok, msg);
            if (ok) root.refreshShortcuts();
        }
    }

    function rebindShortcut(lineNo, oldRawKey, combo) {
        if (bindMutateProc.running) return;
        root.shortcutSaving = true;
        root._bindMutateBuf = "";
        bindMutateProc.command = [
            "python3", root.bindsScriptPath, "rebind", root.hyprConfigPath,
            "--line", String(lineNo),
            "--old-raw-key", String(oldRawKey || ""),
            "--combo", String(combo || "")
        ];
        bindMutateProc.running = true;
    }

    function addShortcut(label, combo, command) {
        if (bindMutateProc.running) return;
        root.shortcutSaving = true;
        root._bindMutateBuf = "";
        bindMutateProc.command = [
            "python3", root.bindsScriptPath, "add", root.hyprConfigPath,
            "--label", String(label || ""),
            "--combo", String(combo || ""),
            "--cmd", String(command || "")
        ];
        bindMutateProc.running = true;
    }

    function deleteShortcut(lineNo, oldRawKey) {
        if (bindMutateProc.running) return;
        root.shortcutSaving = true;
        root._bindMutateBuf = "";
        bindMutateProc.command = [
            "python3", root.bindsScriptPath, "delete", root.hyprConfigPath,
            "--line", String(lineNo),
            "--old-raw-key", String(oldRawKey || "")
        ];
        bindMutateProc.running = true;
    }

    // ---- Clipboard Copy helper ----
    Process {
        id: copyProc
        running: false
        onExited: code => {
            root.actionToast(code === 0, code === 0 ? "Copied to clipboard" : "Copy failed");
        }
    }

    function copyText(val) {
        if (copyProc.running) return;
        const s = String(val || "");
        if (!s) return;
        copyProc.environment = ({ "NOVA_COPY_TEXT": s });
        copyProc.command = [
            "python3", "-c",
            "import os, subprocess; subprocess.run(['wl-copy'], input=os.environ.get('NOVA_COPY_TEXT','').encode('utf-8'), check=True)"
        ];
        copyProc.running = true;
    }

    // ---- Diagnostics Collector ----
    Process {
        id: diagProc
        running: false
        stdout: SplitParser {
            splitMarker: ""
            onRead: data => {
                root._diagBuf += String(data || "");
            }
        }
        onExited: code => {
            root.diagLoading = false;
            if (code === 0) {
                try {
                    const parsed = JSON.parse(root._diagBuf || "{}");
                    if (parsed && typeof parsed === "object") root.diag = parsed;
                } catch (e) {}
            }
            root._diagBuf = "";
        }
    }

    function refreshDiagnostics() {
        if (diagProc.running) return;
        root.diagLoading = true;
        root._diagBuf = "";
        diagProc.command = [
            "python3", "-c",
            "import json, os, pathlib, re, subprocess\n"
            + "def run(cmd, timeout=2.0):\n"
            + "    try:\n"
            + "        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)\n"
            + "        return r.stdout or ''\n"
            + "    except Exception:\n"
            + "        return ''\n"
            + "def rss_mb(pid):\n"
            + "    try:\n"
            + "        txt = pathlib.Path(f'/proc/{int(pid)}/status').read_text()\n"
            + "        m = re.search(r'^VmRSS:\\s+(\\d+)\\s+kB', txt, re.M)\n"
            + "        return round(int(m.group(1)) / 1024.0, 1) if m else 0\n"
            + "    except Exception:\n"
            + "        return 0\n"
            + "def first_pid(pattern):\n"
            + "    out = run(['pgrep', '-f', pattern]).strip().splitlines()\n"
            + "    for ln in out:\n"
            + "        if ln.strip().isdigit(): return int(ln.strip())\n"
            + "    return 0\n"
            + "# nova-daemon\n"
            + "sc = dict(ln.split('=', 1) for ln in run(['systemctl', '--user', 'show', 'nova-daemon.service', '-p', 'ActiveState,MainPID,ActiveEnterTimestamp']).splitlines() if '=' in ln)\n"
            + "dpid = int(sc.get('MainPID', '0') or 0)\n"
            + "daemon = {'active': sc.get('ActiveState') == 'active', 'pid': dpid, 'rssMb': rss_mb(dpid) if dpid else 0, 'since': sc.get('ActiveEnterTimestamp', '').strip()}\n"
            + "# quickshell\n"
            + "qpid = first_pid('qs -c nova')\n"
            + "qs = {'active': qpid > 0, 'pid': qpid, 'rssMb': rss_mb(qpid) if qpid else 0}\n"
            + "# wakeword\n"
            + "wpid = first_pid('nova-wakeword.py')\n"
            + "ww = {'active': wpid > 0, 'pid': wpid, 'rssMb': rss_mb(wpid) if wpid else 0}\n"
            + "# pipewire\n"
            + "pinfo = run(['pactl', 'info'])\n"
            + "m_srv = re.search(r'^Server Name:\\s*(.+)$', pinfo, re.M)\n"
            + "m_spec = re.search(r'^Default Sample Specification:\\s*(.+)$', pinfo, re.M)\n"
            + "pw_out = run(['pw-top', '-b', '-n', '2'], timeout=2.0)\n"
            + "xruns = 0\n"
            + "quantum = ''\n"
            + "for ln in pw_out.splitlines():\n"
            + "    toks = ln.split()\n"
            + "    if len(toks) >= 9 and toks[0] in ('R', 'S', 'I', 'C') and toks[1].isdigit():\n"
            + "        if not quantum and toks[2].isdigit() and toks[2] != '0': quantum = toks[2]\n"
            + "        if toks[8].isdigit(): xruns = max(xruns, int(toks[8]))\n"
            + "pipewire = {'server': m_srv.group(1).strip() if m_srv else 'PipeWire', 'spec': m_spec.group(1).strip() if m_spec else '', 'quantum': quantum, 'xruns': xruns}\n"
            + "dlogs = [l for l in run(['journalctl', '--user', '-u', 'nova-daemon.service', '-n', '30', '--no-pager', '-o', 'short-iso']).splitlines() if l.strip()]\n"
            + "qlogs = [l for l in run(['qs', '-c', 'nova', 'log']).splitlines() if l.strip()][-30:]\n"
            + "print(json.dumps({'daemon': daemon, 'quickshell': qs, 'wakeword': ww, 'pipewire': pipewire, 'daemonLogs': dlogs, 'qsLogs': qlogs}))\n"
        ];
        diagProc.running = true;
    }

    // ---- Service actions & report export ----
    Timer {
        id: postRestartTimer
        interval: 900
        repeat: false
        onTriggered: root.refreshDiagnostics()
    }

    Process {
        id: restartDaemonProc
        command: ["systemctl", "--user", "restart", "nova-daemon.service"]
        running: false
        onExited: code => {
            root.actionToast(code === 0, code === 0 ? "Restarted nova-daemon" : "Failed restarting nova-daemon");
            postRestartTimer.restart();
        }
    }

    function restartDaemon() {
        if (!restartDaemonProc.running) restartDaemonProc.running = true;
    }

    function restartQuickshell() {
        root.actionToast(true, "Restarting Quickshell…");
        Quickshell.execDetached(["sh", "-c", "sleep 0.25; qs -c nova kill >/dev/null 2>&1; sleep 0.4; qs -c nova -n -d"]);
    }

    Process {
        id: exportProc
        running: false
        property string savedPath: ""
        stdout: SplitParser {
            onRead: data => {
                const s = String(data || "").trim();
                if (s) exportProc.savedPath = s;
            }
        }
        onExited: code => {
            if (code === 0 && exportProc.savedPath) {
                root.actionToast(true, "Exported " + exportProc.savedPath.replace(Config.homeDir, "~"));
            } else {
                root.actionToast(false, "Export failed");
            }
            exportProc.savedPath = "";
        }
    }

    function exportReport() {
        if (exportProc.running) return;
        exportProc.savedPath = "";
        exportProc.environment = ({
            "NOVA_HOME": Config.homeDir,
            "NOVA_REPORT_JSON": JSON.stringify(root.diag || ({}))
        });
        exportProc.command = [
            "python3", "-c",
            "import datetime, json, os, pathlib\n"
            + "d = json.loads(os.environ.get('NOVA_REPORT_JSON', '{}'))\n"
            + "ts = datetime.datetime.now().strftime('%Y%m%d-%H%M%S')\n"
            + "out = pathlib.Path(os.environ['NOVA_HOME']) / f'nova-diagnostics-{ts}.txt'\n"
            + "lines = ['NOVA Diagnostics Report', f'Generated: {ts}', '']\n"
            + "for k in ('daemon', 'quickshell', 'wakeword', 'pipewire'):\n"
            + "    lines.append(f'[{k}] {json.dumps(d.get(k, {}))}')\n"
            + "lines += ['', '--- nova-daemon logs ---'] + list(d.get('daemonLogs', []))\n"
            + "lines += ['', '--- quickshell logs ---'] + list(d.get('qsLogs', []))\n"
            + "out.write_text('\\n'.join(lines) + '\\n', encoding='utf-8')\n"
            + "print(str(out))\n"
        ];
        exportProc.running = true;
    }
}
