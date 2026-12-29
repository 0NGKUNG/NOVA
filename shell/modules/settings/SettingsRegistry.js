.pragma library

// Single source of truth for NOVA Settings navigation, deep sub-page search, and lazy Loader URLs.
// Adding a new page (e.g. Mascot) only requires adding one entry here + its QML file.
var PAGES = [
    {
        id: "api",
        group: "NOVA",
        icon: "󰌆",
        label: "API & Providers",
        subtitle: "Gemini failover pool and optional chat provider keys",
        source: "ApiProvidersPage.qml",
        keywords: "gemini api key pool failover quota 429 openai anthropic groq openrouter",
        subPages: []
    },
    {
        id: "voice",
        group: "NOVA",
        icon: "󰍬",
        label: "Voice & Vision",
        subtitle: "Offline wake word, barge-in tuning, and Computer Use",
        source: "VoiceVisionPage.qml",
        keywords: "wake word onnx hey nova barge in rms mic computer use atspi vision",
        subPages: []
    },
    {
        id: "agents",
        group: "NOVA",
        icon: "󰚩",
        label: "Agents & Sessions",
        subtitle: "Models, effort, accounts, skills, and MCP servers",
        source: "AgentsSessionsPage.qml",
        keywords: "agent agy antigravity claude codex model permission hook mcp plugin skill session quota",
        subPages: [
            {
                id: "account",
                icon: "󰀄",
                label: "Account & Quota",
                subtitle: "AGY sign-in status, account tier, and usage quota windows",
                keywords: "login sign in logout quota usage tier worker"
            },
            {
                id: "models",
                icon: "󰚩",
                label: "Models & Policies",
                subtitle: "Default model, permission preset, telemetry, and hook groups",
                keywords: "model orchestrator permission auto ask plan telemetry hook"
            },
            {
                id: "extensions",
                icon: "󰐱",
                label: "Extensions, Skills & MCP",
                subtitle: "Toggle plugins, inspect MCP servers, and browse installed skills",
                keywords: "plugin mcp server skill extension tool"
            },
            {
                id: "sessions",
                icon: "󰋚",
                label: "Session History",
                subtitle: "Search and clean up saved CLI conversations",
                keywords: "history conversation delete saved session"
            }
        ]
    },
    {
        id: "memory",
        group: "NOVA",
        icon: "󰋚",
        label: "Memory & Privacy",
        subtitle: "Shared memory, history cleanup, and audit log",
        source: "MemoryPrivacyPage.qml",
        keywords: "memory facts remember forget clear threads chat history audit log privacy",
        subPages: []
    },
    {
        id: "system",
        group: "SYSTEM",
        icon: "󰒓",
        label: "System & Hardware",
        subtitle: "Monitors, audio routing, network, and power",
        source: "SystemHardwarePage.qml",
        keywords: "hardware display monitor sound audio wifi network bluetooth power battery",
        subPages: [
            {
                id: "display",
                icon: "󰍹",
                label: "Display",
                subtitle: "Monitors, resolution, refresh rate, scale, brightness, and Night Light",
                keywords: "monitor resolution refresh hz scale rotate brightness night light gamma color temperature cast projector"
            },
            {
                id: "appearance",
                icon: "󰸉",
                label: "Appearance & Wallpaper",
                subtitle: "Native wallpaper renderer, picker, and dynamic accent palette",
                keywords: "wallpaper background theme palette accent color catppuccin auto kmeans"
            },
            {
                id: "sound",
                icon: "󰕾",
                label: "Sound",
                subtitle: "Default output & input devices, volume levels, and echo cancel",
                keywords: "speaker headphone volume mute mic microphone echo cancel pipewire sink source"
            },
            {
                id: "network",
                icon: "󰤨",
                label: "Network",
                subtitle: "Wi-Fi networks, saved connections, and Ethernet status",
                keywords: "wifi wi-fi ethernet ssid password scan internet"
            },
            {
                id: "bluetooth",
                icon: "󰂯",
                label: "Bluetooth",
                subtitle: "Paired accessories, device battery, and discovery scan",
                keywords: "bt pair connect disconnect forget headphones mouse"
            },
            {
                id: "power",
                icon: "󰁹",
                label: "Power",
                subtitle: "Battery level, Power Saver, 80% charge limit, and idle controls",
                keywords: "battery saver 80 charge limit stay awake hypridle sleep lock"
            }
        ]
    },
    {
        id: "shortcuts",
        group: "SYSTEM",
        icon: "󰌌",
        label: "Shortcuts",
        subtitle: "Searchable Hyprland and NOVA keybinds",
        source: "ShortcutsPage.qml",
        keywords: "keybind hotkey keyboard shortcut super ctrl hyprland",
        subPages: []
    },
    {
        id: "diagnostics",
        group: "SYSTEM",
        icon: "󰨇",
        label: "Diagnostics",
        subtitle: "Memory usage, PipeWire xruns, logs, and restarts",
        source: "DiagnosticsPage.qml",
        keywords: "ram memory pid restart log journal pipewire xrun quantum export report",
        subPages: []
    }
];

function _matchesQuery(obj, q) {
    if (!obj) return false;
    var hay = (
        String(obj.id || "") + " "
        + String(obj.label || "") + " "
        + String(obj.subtitle || "") + " "
        + String(obj.keywords || "")
    ).toLowerCase();
    return hay.indexOf(q) !== -1;
}

function findPage(id) {
    var target = String(id || "");
    for (var i = 0; i < PAGES.length; i++) {
        if (PAGES[i].id === target) return PAGES[i];
    }
    return PAGES[0];
}

function findSubPage(pageId, subId) {
    var sub = String(subId || "");
    if (!sub) return null;
    var p = findPage(pageId);
    if (!p || !p.subPages) return null;
    for (var i = 0; i < p.subPages.length; i++) {
        if (p.subPages[i].id === sub) return p.subPages[i];
    }
    return null;
}

function filterGroup(group, query) {
    var q = String(query || "").trim().toLowerCase();
    var out = [];
    for (var i = 0; i < PAGES.length; i++) {
        var p = PAGES[i];
        if (p.group !== group) continue;
        if (!q || _matchesQuery(p, q)) {
            out.push(p);
            continue;
        }
        var subs = p.subPages || [];
        for (var j = 0; j < subs.length; j++) {
            if (_matchesQuery(subs[j], q)) {
                out.push(p);
                break;
            }
        }
    }
    return out;
}

function searchSubPages(query) {
    var q = String(query || "").trim().toLowerCase();
    if (!q) return [];
    var out = [];
    for (var i = 0; i < PAGES.length; i++) {
        var p = PAGES[i];
        var subs = p.subPages || [];
        for (var j = 0; j < subs.length; j++) {
            if (_matchesQuery(subs[j], q)) {
                out.push({
                    pageId: p.id,
                    subId: subs[j].id,
                    icon: subs[j].icon || p.icon,
                    label: subs[j].label,
                    parentLabel: p.label
                });
                if (out.length >= 8) return out;
            }
        }
    }
    return out;
}
