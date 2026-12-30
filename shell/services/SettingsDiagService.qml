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

    property var diag: ({})
    property bool diagLoading: false
    property string _diagBuf: ""

    readonly property string hyprLuaPath: Config.configDir + "/hypr/hyprland.lua"
    readonly property string hyprConfPath: Config.configDir + "/hypr/hyprland.conf"
    readonly property string hyprConfigPath: PowerDisplayService.hyprConfigMode === "lua" ? hyprLuaPath : hyprConfPath

    // ---- Shortcuts parser & mutator (native Rust via nova-daemon) ----
    function refreshShortcuts() {
        if (!DaemonClient.tokenReady) return;
        root.shortcutsLoading = true;
        DaemonClient.apiRequest("GET", "/api/system/shortcuts", null, res => {
            root.shortcutsLoading = false;
            if (res && res.ok && Array.isArray(res.items)) {
                root.shortcuts = res.items;
            }
        }, _err => {
            root.shortcutsLoading = false;
        });
    }

    function rebindShortcut(lineNo, oldRawKey, combo) {
        if (!DaemonClient.tokenReady) return;
        root.shortcutSaving = true;
        DaemonClient.apiRequest("POST", "/api/system/shortcuts/rebind", {
            lineNo: Math.floor(Number(lineNo || 0)),
            oldRawKey: String(oldRawKey || ""),
            combo: String(combo || "")
        }, res => {
            root.shortcutSaving = false;
            root.actionToast(true, (res && res.message) ? String(res.message) : "Shortcut updated & reloaded");
            root.refreshShortcuts();
        }, err => {
            root.shortcutSaving = false;
            root.actionToast(false, String(err || "Failed updating shortcut"));
        });
    }

    function addShortcut(label, combo, command) {
        if (!DaemonClient.tokenReady) return;
        root.shortcutSaving = true;
        DaemonClient.apiRequest("POST", "/api/system/shortcuts/add", {
            label: String(label || ""),
            combo: String(combo || ""),
            command: String(command || "")
        }, res => {
            root.shortcutSaving = false;
            root.actionToast(true, (res && res.message) ? String(res.message) : "Shortcut added & reloaded");
            root.refreshShortcuts();
        }, err => {
            root.shortcutSaving = false;
            root.actionToast(false, String(err || "Failed adding shortcut"));
        });
    }

    function deleteShortcut(lineNo, oldRawKey) {
        if (!DaemonClient.tokenReady) return;
        root.shortcutSaving = true;
        DaemonClient.apiRequest("POST", "/api/system/shortcuts/delete", {
            lineNo: Math.floor(Number(lineNo || 0)),
            oldRawKey: String(oldRawKey || "")
        }, res => {
            root.shortcutSaving = false;
            root.actionToast(true, (res && res.message) ? String(res.message) : "Shortcut deleted & reloaded");
            root.refreshShortcuts();
        }, err => {
            root.shortcutSaving = false;
            root.actionToast(false, String(err || "Failed deleting shortcut"));
        });
    }

    // ---- Clipboard Copy helper ----
    function copyText(val) {
        const s = String(val || "");
        if (!s) return;
        ClipboardService.copyText(s);
        root.actionToast(true, "Copied to clipboard");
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
                    if (parsed && typeof parsed === "object") {
                        root.diag = parsed;
                        root._mergeNativeDiagnostics();
                    }
                } catch (e) {}
            }
            root._diagBuf = "";
        }
    }

    function _mergeNativeDiagnostics() {
        if (!DaemonClient.tokenReady) return;
        DaemonClient.apiRequest("GET", "/api/chat/wakeword", null, res => {
            if (!res) return;
            const next = Object.assign({}, root.diag || ({}));
            next.wakeword = {
                active: !!res.active,
                ready: !!res.ready,
                model: String(res.model || ""),
                verifier: !!res.verifier,
                inProcess: true
            };
            root.diag = next;
        }, null);
        DaemonClient.apiRequest("GET", "/api/system/audio/devices", null, res => {
            if (!res) return;
            const next = Object.assign({}, root.diag || ({}));
            const prevPw = next.pipewire || ({});
            const nSinks = Array.isArray(res.sinks) ? res.sinks.length : 0;
            const nSources = Array.isArray(res.sources) ? res.sources.length : 0;
            next.pipewire = Object.assign({}, prevPw, {
                server: "Native libpipewire",
                spec: nSinks + " out · " + nSources + " in"
            });
            root.diag = next;
        }, null);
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
            + "# wakeword (hydrated natively from nova-daemon /api/chat/wakeword)\n"
            + "ww = {'active': False, 'ready': False, 'model': '', 'verifier': False, 'inProcess': True}\n"
            + "# pipewire quantum/xruns via pw-top (graph details hydrated from nova-daemon)\n"
            + "pw_out = run(['pw-top', '-b', '-n', '2'], timeout=2.0)\n"
            + "xruns = 0\n"
            + "quantum = ''\n"
            + "for ln in pw_out.splitlines():\n"
            + "    toks = ln.split()\n"
            + "    if len(toks) >= 9 and toks[0] in ('R', 'S', 'I', 'C') and toks[1].isdigit():\n"
            + "        if not quantum and toks[2].isdigit() and toks[2] != '0': quantum = toks[2]\n"
            + "        if toks[8].isdigit(): xruns = max(xruns, int(toks[8]))\n"
            + "pipewire = {'server': 'Native libpipewire', 'spec': '', 'quantum': quantum, 'xruns': xruns}\n"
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
