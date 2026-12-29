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
    property string _shortcutsBuf: ""

    property var diag: ({})
    property bool diagLoading: false
    property string _diagBuf: ""

    readonly property string hyprLuaPath: Config.configDir + "/hypr/hyprland.lua"

    // ---- Shortcuts parser (reads active hl.bind entries from hyprland.lua) ----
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
        shortcutsProc.environment = ({ "NOVA_HYPR_LUA": root.hyprLuaPath });
        shortcutsProc.command = [
            "python3", "-c",
            "import json, os, pathlib, re\n"
            + "p = pathlib.Path(os.environ['NOVA_HYPR_LUA'])\n"
            + "items = []\n"
            + "if p.is_file():\n"
            + "    txt = p.read_text(encoding='utf-8', errors='replace')\n"
            + "    m_mod = re.search(r'local\\s+mainMod\\s*=\\s*\"([^\"]+)\"', txt)\n"
            + "    main_mod = m_mod.group(1) if m_mod else 'SUPER'\n"
            + "    m_term = re.search(r'local\\s+terminal\\s*=\\s*\"([^\"]+)\"', txt)\n"
            + "    term = m_term.group(1) if m_term else 'terminal'\n"
            + "    m_fm = re.search(r'local\\s+fileManager\\s*=\\s*\"([^\"]+)\"', txt)\n"
            + "    fm = m_fm.group(1) if m_fm else 'file manager'\n"
            + "    def friendly(expr, key_label):\n"
            + "        low = expr.lower()\n"
            + "        if 'island toggle agents' in low: return ('NOVA', 'Toggle Agents Tab', 'Open or close Agents cockpit')\n"
            + "        if 'island toggle chat' in low: return ('NOVA', 'Toggle Chat Tab', 'Open or close Quick Chat')\n"
            + "        if 'island toggle clip' in low: return ('NOVA', 'Toggle Clipboard', 'Open clipboard history')\n"
            + "        if 'island toggle search' in low: return ('NOVA', 'Toggle Search / Launcher', 'Search apps, files & settings')\n"
            + "        if 'island toggle windows' in low: return ('NOVA', 'Window Switcher', 'Switch open windows')\n"
            + "        if 'island toggle focus' in low: return ('NOVA', 'Toggle Focus Tab', 'Timer and tasks')\n"
            + "        if 'island toggle notifs' in low: return ('NOVA', 'Toggle Notifications', 'Open notification inbox')\n"
            + "        if 'island toggle system' in low: return ('NOVA', 'Toggle System Panel', 'Quick controls & calendar')\n"
            + "        if 'island toggle power' in low: return ('NOVA', 'Toggle Power Menu', 'Lock, sleep, reboot or shutdown')\n"
            + "        if 'island close' in low: return ('NOVA', 'Close NOVA Notch', 'Dismiss open island panel')\n"
            + "        if 'nova-voice live' in low: return ('NOVA', 'Live Voice Toggle', 'Start or stop Live Voice')\n"
            + "        if 'prompt accept' in low: return ('NOVA', 'Accept Pending Prompt', 'Approve urgent card action')\n"
            + "        if 'prompt reject' in low: return ('NOVA', 'Reject Pending Prompt', 'Deny urgent card action')\n"
            + "        if 'prompt source' in low: return ('NOVA', 'Inspect Prompt Source', 'Jump to requesting agent')\n"
            + "        if 'window.close' in low: return ('Windows', 'Close Active Window', 'Close focused window')\n"
            + "        if 'window.float' in low: return ('Windows', 'Toggle Floating', 'Switch tiled / floating')\n"
            + "        if 'window.pseudo' in low: return ('Windows', 'Toggle Pseudo Tile', 'Keep window size in dwindle')\n"
            + "        if 'togglesplit' in low: return ('Windows', 'Toggle Split Direction', 'Horizontal / vertical split')\n"
            + "        if 'focus({ direction' in low:\n"
            + "            d = re.search(r'direction\\s*=\\s*\"([^\"]+)\"', expr)\n"
            + "            return ('Windows', 'Focus ' + (d.group(1).title() if d else 'Window'), 'Move keyboard focus')\n"
            + "        if 'window.swap' in low:\n"
            + "            d = re.search(r'direction\\s*=\\s*\"([^\"]+)\"', expr)\n"
            + "            return ('Windows', 'Swap ' + (d.group(1).title() if d else 'Window'), 'Swap window position')\n"
            + "        if 'mouse:272' in key_label: return ('Windows', 'Move Window (Drag)', 'Hold left mouse button')\n"
            + "        if 'mouse:273' in key_label: return ('Windows', 'Resize Window (Drag)', 'Hold right mouse button')\n"
            + "        if 'workspace = \"e+1\"' in expr: return ('Workspaces', 'Next Workspace', 'Scroll down on desktop')\n"
            + "        if 'workspace = \"e-1\"' in expr: return ('Workspaces', 'Previous Workspace', 'Scroll up on desktop')\n"
            + "        if 'wpctl set-volume' in low and '+' in expr: return ('Media', 'Volume Up', 'Increase output volume 5%')\n"
            + "        if 'wpctl set-volume' in low and '-' in expr: return ('Media', 'Volume Down', 'Decrease output volume 5%')\n"
            + "        if 'audio_sink@ toggle' in low: return ('Media', 'Mute Speakers', 'Toggle default output mute')\n"
            + "        if 'audio_source@ toggle' in low: return ('Media', 'Mute Microphone', 'Toggle default mic mute')\n"
            + "        if 'brightnessctl' in low and '+' in expr: return ('Media', 'Brightness Up', 'Increase backlight 5%')\n"
            + "        if 'brightnessctl' in low and '-' in expr: return ('Media', 'Brightness Down', 'Decrease backlight 5%')\n"
            + "        if 'playerctl next' in low: return ('Media', 'Next Track', 'Skip forward media')\n"
            + "        if 'playerctl prev' in low: return ('Media', 'Previous Track', 'Skip backward media')\n"
            + "        if 'playerctl play-pause' in low: return ('Media', 'Play / Pause', 'Toggle media playback')\n"
            + "        if 'hyprlock' in low: return ('System', 'Lock Screen', 'Run hyprlock')\n"
            + "        if 'hyprshutdown' in low or 'dsp.exit' in low: return ('System', 'Exit Hyprland', 'Log out of session')\n"
            + "        if 'grim' in low and 'slurp' in low and 'last_capture_path' in low: return ('System', 'Capture Region (Save)', 'Save & copy screenshot')\n"
            + "        if 'grim' in low and 'slurp' in low: return ('System', 'Capture Region', 'Copy screenshot region')\n"
            + "        if 'grim' in low: return ('System', 'Capture Full Screen', 'Copy full display screenshot')\n"
            + "        if 'exec_cmd(terminal)' in expr: return ('System', 'Open Terminal', term)\n"
            + "        if 'exec_cmd(fileManager)' in expr: return ('System', 'Open File Manager', fm)\n"
            + "        if 'waybar' in low: return ('System', 'Restart Waybar', 'Reload legacy bar')\n"
            + "        clean = re.sub(r'\\s+', ' ', expr).strip()\n"
            + "        return ('System', key_label, clean[:80])\n"
            + "    for line in txt.splitlines():\n"
            + "        st = line.strip()\n"
            + "        if not st or st.startswith('--'): continue\n"
            + "        if 'hl.bind(' not in st: continue\n"
            + "        if '.. key' in st:\n"
            + "            continue\n"
            + "        m = re.search(r'hl\\.bind\\((.+?)\\s*,\\s*(.+?)\\)\\s*$', st)\n"
            + "        if not m: continue\n"
            + "        raw_k = m.group(1).strip()\n"
            + "        rhs = m.group(2).strip()\n"
            + "        k = raw_k.replace('mainMod .. ', '\"' + main_mod).replace('\"\"', '')\n"
            + "        k = re.sub(r'\"\\s*\\.\\.\\s*\"', '', k).strip('\"').strip()\n"
            + "        k = k.replace('mainMod', main_mod)\n"
            + "        tokens = [t.strip() for t in k.split('+') if t.strip()]\n"
            + "        k_label = ' + '.join(tokens)\n"
            + "        cat, title, cmd = friendly(rhs, k_label)\n"
            + "        items.append({'category': cat, 'title': title, 'command': cmd, 'keys': tokens, 'rawRule': st})\n"
            + "    items.append({'category': 'Workspaces', 'title': 'Switch Workspace (1–10)', 'command': 'Focus workspace 1 through 0', 'keys': [main_mod, '1..0'], 'rawRule': main_mod + ' + 1..0 -> focus workspace'})\n"
            + "    items.append({'category': 'Workspaces', 'title': 'Move Window to Workspace', 'command': 'Send focused window to workspace 1–10', 'keys': [main_mod, 'SHIFT', '1..0'], 'rawRule': main_mod + ' + SHIFT + 1..0 -> move window'})\n"
            + "items.append({'category': 'NOVA', 'title': 'Toggle Settings Sidebar', 'command': 'Expand / collapse NOVA Settings sidebar', 'keys': ['Ctrl', 'B'], 'rawRule': 'NOVA Settings: Ctrl + B'})\n"
            + "items.append({'category': 'NOVA', 'title': 'Search Settings', 'command': 'Focus NOVA Settings search field', 'keys': ['Ctrl', 'K'], 'rawRule': 'NOVA Settings: Ctrl + K'})\n"
            + "items.append({'category': 'NOVA', 'title': 'Back / Close Settings', 'command': 'Step back to hub or close window', 'keys': ['Escape'], 'rawRule': 'NOVA Settings: Escape'})\n"
            + "print(json.dumps(items))\n"
        ];
        shortcutsProc.running = true;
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
        Quickshell.execDetached(["sh", "-c", "sleep 0.25 && qs -c nova kill && sleep 0.4 && qs -c nova -n -d"]);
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
