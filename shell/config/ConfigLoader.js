.pragma library

// Pure-JS validator & merger for optional ~/.config/nova/shell.json overrides.
// Zero hardcoded hex colors or usernames; safe to run in both Qt 6 V4 and Node.js.

var ACCENT_PRESETS = [
    "blue", "mauve", "lavender", "teal", "cyan",
    "green", "peach", "pink", "yellow", "red"
];

function _hasControlChars(s) {
    return /[\x00-\x1f\x7f]/.test(s);
}

function _clampInt(val, min, max) {
    if (typeof val !== "number" || !isFinite(val)) return null;
    var n = Math.round(val);
    if (n < min) return min;
    if (n > max) return max;
    return n;
}

function _clampReal(val, min, max) {
    if (typeof val !== "number" || !isFinite(val)) return null;
    if (val < min) return min;
    if (val > max) return max;
    return val;
}

function _safeString(val, pattern) {
    if (typeof val !== "string") return null;
    var t = val.trim();
    if (!t || _hasControlChars(t)) return null;
    if (pattern && !pattern.test(t)) return null;
    return t;
}

function isLoopbackUrl(url) {
    if (typeof url !== "string") return false;
    var u = url.trim().replace(/\/+$/, "");
    return /^https?:\/\/(127\.0\.0\.1|localhost|\[::1\])(:\d{1,5})?$/i.test(u);
}

function expandHome(path, homeDir) {
    if (typeof path !== "string") return "";
    var p = path.trim();
    var h = String(homeDir || "").replace(/\/+$/, "");
    if (!h) return p;
    if (p === "~") return h;
    if (p.indexOf("~/") === 0) return h + p.slice(1);
    return p;
}

function mergeConfig(defaults, rawJsonText, homeDir) {
    var values = {};
    var src = defaults || {};
    var keys = Object.keys(src);
    for (var i = 0; i < keys.length; i++) {
        values[keys[i]] = src[keys[i]];
    }

    var text = (rawJsonText === undefined || rawJsonText === null) ? "" : String(rawJsonText).trim();
    if (!text) {
        return { values: values, valid: true, error: "", hasTopBarOverride: false };
    }

    var raw;
    try {
        raw = JSON.parse(text);
    } catch (e) {
        return {
            values: values,
            valid: false,
            error: "Invalid shell.json: " + String(e && e.message ? e.message : e),
            hasTopBarOverride: false
        };
    }

    if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
        return {
            values: values,
            valid: false,
            error: "Invalid shell.json: root must be a JSON object",
            hasTopBarOverride: false
        };
    }

    // Integer layout & UX limits
    var intRanges = {
        barHeight:            [20, 72],
        barMarginX:           [0, 64],
        barMarginTop:         [0, 64],
        persistentWorkspaces: [1, 10],
        volumeStep:           [1, 25],
        brightnessStep:       [1, 25],
        maxNotifHistory:      [10, 500],
        taskHistoryLen:       [12, 240]
    };
    var intKeys = Object.keys(intRanges);
    for (var j = 0; j < intKeys.length; j++) {
        var ik = intKeys[j];
        if (raw[ik] !== undefined) {
            var clamped = _clampInt(raw[ik], intRanges[ik][0], intRanges[ik][1]);
            if (clamped !== null) values[ik] = clamped;
        }
    }

    // Fractional display scale
    if (raw.internalScale !== undefined) {
        var sc = _clampReal(raw.internalScale, 0.5, 4.0);
        if (sc !== null) values.internalScale = sc;
    }

    // Booleans
    if (typeof raw.enableBuiltinIsland === "boolean") {
        values.enableBuiltinIsland = raw.enableBuiltinIsland;
    }
    var hasTopBarOverride = false;
    if (typeof raw.enableTopBar === "boolean") {
        values.enableTopBar = raw.enableTopBar;
        hasTopBarOverride = true;
    }

    // Loopback-only daemon URL
    if (typeof raw.daemonBaseUrl === "string") {
        var u = raw.daemonBaseUrl.trim().replace(/\/+$/, "");
        if (isLoopbackUrl(u)) values.daemonBaseUrl = u;
    }

    // Safe command, monitor, mode & font strings
    var term = _safeString(raw.terminalBin, /^\S+$/);
    if (term !== null) values.terminalBin = term;

    var mon = _safeString(raw.defaultInternalMonitor, /^[A-Za-z0-9._-]+$/);
    if (mon !== null) values.defaultInternalMonitor = mon;

    var modeRe = /^(preferred|highres|highrr|\d+x\d+(@\d+(\.\d+)?)?)$/i;
    var modeNorm = _safeString(raw.internalModeNormal, modeRe);
    if (modeNorm !== null) values.internalModeNormal = modeNorm;

    var modeSave = _safeString(raw.internalModeSaver, modeRe);
    if (modeSave !== null) values.internalModeSaver = modeSave;

    var fUi = _safeString(raw.fontUI);
    if (fUi !== null) values.fontUI = fUi;

    var fMono = _safeString(raw.fontMono);
    if (fMono !== null) values.fontMono = fMono;

    // Optional power-saver script path (~ expansion supported)
    var psScript = _safeString(raw.powerSaverScript);
    if (psScript !== null) values.powerSaverScript = expandHome(psScript, homeDir);

    // Theme accent preset (lowercase Catppuccin Mocha slot name)
    if (typeof raw.accentPreset === "string") {
        var preset = raw.accentPreset.trim().toLowerCase();
        if (ACCENT_PRESETS.indexOf(preset) !== -1) values.accentPreset = preset;
    }

    return {
        values: values,
        valid: true,
        error: "",
        hasTopBarOverride: hasTopBarOverride
    };
}
