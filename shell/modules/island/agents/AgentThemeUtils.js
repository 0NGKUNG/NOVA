.pragma library

// Shared stateless helpers for the NOVA Agent tab (effort, quota, tokens, time, roles, keys).

// Soft, calm AGY-style feed palette tokens (low-glare Catppuccin Mocha).
var C = {
    textBody:   "#a8b0cb",
    textStrong: "#bcc4de",
    textSubtle: "#8e96b3",
    textMuted:  "#78809e",
    textFaint:  "#5d6582",
    link:       "#7da8f0",
    rail:       "#24cdd6f4",
    railAccent: "#3889b4fa",
    railThink:  "#30cba6f7"
};

function effortLabel(eff) {
    const e = String(eff || "").toLowerCase();
    if (e === "low") return "Low";
    if (e === "medium" || e === "med") return "Med";
    if (e === "high") return "High";
    if (e === "xhigh") return "XHigh";
    if (e === "max") return "Max";
    return e ? (e.charAt(0).toUpperCase() + e.slice(1)) : "Med";
}

function effortLevel(eff) {
    const e = String(eff || "").toLowerCase();
    if (e === "low") return 1;
    if (e === "medium" || e === "med") return 2;
    if (e === "high") return 3;
    if (e === "xhigh" || e === "max") return 4;
    return 2;
}

// Effort colors strictly follow user spec: Grey · Yellow · Blue · Purple.
function effortColor(eff) {
    const e = String(eff || "").toLowerCase();
    if (e === "low") return "#a6adc8";
    if (e === "medium" || e === "med") return "#f9e2af";
    if (e === "high") return "#89b4fa";
    if (e === "xhigh" || e === "max") return "#cba6f7";
    return "#f9e2af";
}

function effortFillFraction(eff, count) {
    const max = (count && count > 0) ? count : 4;
    const lvl = effortLevel(eff);
    return Math.max(0.25, Math.min(1.0, lvl / max));
}

function quotaColor(pct) {
    const p = Number(pct);
    if (isNaN(p) || p <= 0) return "#f38ba8";
    if (p >= 50) return "#a6e3a1";
    if (p >= 25) return "#f9e2af";
    return "#f38ba8";
}

function quotaGradStart(pct) {
    const p = Number(pct);
    if (isNaN(p) || p >= 50) return "#89dceb";
    if (p >= 25) return "#fab387";
    return "#eba0ac";
}

function quotaGradEnd(pct) {
    const p = Number(pct);
    if (isNaN(p) || p >= 50) return "#a6e3a1";
    if (p >= 25) return "#f9e2af";
    return "#f38ba8";
}

function formatCompactTokens(n) {
    const v = Number(n);
    if (!v || isNaN(v) || v < 0) return "0";
    if (v >= 1000000) return (v / 1000000).toFixed(1).replace(/\.0$/, "") + "M";
    if (v >= 1000) return Math.round(v / 1000) + "k";
    return String(Math.round(v));
}

function effortIndex(efforts, cur) {
    const list = (efforts && typeof efforts.length === "number") ? efforts : [];
    const norm = function(v) {
        const s = String(v || "").toLowerCase();
        return s === "med" ? "medium" : s;
    };
    const target = norm(cur);
    for (let i = 0; i < list.length; i++) {
        if (norm(list[i]) === target) return i;
    }
    return -1;
}

function expandHome(raw, homeDir) {
    const s = String(raw || "");
    const h = String(homeDir || "");
    if (!h) return s;
    return s.replace(/^~(?=$|\/)/, h);
}

function formatDurationMs(ms) {
    const v = Number(ms);
    if (!v || isNaN(v) || v < 0) return "";
    if (v < 1000) return Math.round(v) + "ms";
    const s = v / 1000;
    if (s < 9.95) return s.toFixed(1) + "s";
    const rounded = Math.round(s);
    if (rounded < 60) return rounded + "s";
    const m = Math.floor(rounded / 60);
    const rem = rounded % 60;
    return rem > 0 ? (m + "m " + rem + "s") : (m + "m");
}

function formatElapsed(startedAt, completedAt, nowMs) {
    if (!startedAt) return "";
    const t0 = Date.parse(String(startedAt));
    if (isNaN(t0)) return "";
    const t1 = completedAt ? Date.parse(String(completedAt)) : (nowMs || Date.now());
    if (isNaN(t1) || t1 < t0) return "";
    return formatDurationMs(t1 - t0);
}

function extractRoleEffort(slug, fallbackRole) {
    const s = String(slug || "");
    const idx = s.lastIndexOf("-");
    if (idx > 0) {
        const tail = s.slice(idx + 1).toLowerCase();
        if (tail === "low" || tail === "medium" || tail === "med" || tail === "high" || tail === "xhigh" || tail === "max") {
            return tail === "med" ? "medium" : tail;
        }
    }
    return fallbackRole && fallbackRole.defaultEffort ? String(fallbackRole.defaultEffort) : "high";
}

function parseRoleSlug(slug, rolesList) {
    const s = String(slug || "").trim();
    const list = (rolesList && typeof rolesList.length === "number") ? rolesList : [];
    let matched = null;
    for (let i = 0; i < list.length; i++) {
        const r = list[i];
        if (!r || !r.id) continue;
        if (s === r.id || s.indexOf(r.id + "-") === 0) {
            matched = r;
            break;
        }
    }
    if (!matched && list.length > 0) matched = list[0];
    const eff = extractRoleEffort(s, matched);
    return {
        roleObj: matched,
        modelId: matched ? String(matched.id || "") : "",
        effort: eff
    };
}

function shortRoleName(roleObj) {
    if (!roleObj) return "";
    const n = String(roleObj.name || roleObj.id || "");
    return n.replace(/^Gemini\s+/i, "").replace(/^Claude\s+/i, "").trim();
}

function modelHint(m) {
    if (!m) return "";
    if (m.hint && String(m.hint).trim().length > 0) return String(m.hint).trim();
    const id = String(m.id || "").toLowerCase();
    if (id.indexOf("helium") !== -1) return "Fast daily coding & execution";
    if (id.indexOf("neon") !== -1) return "General reasoning";
    if (id.indexOf("carbon") !== -1) return "Frontier coding default";
    if (id.indexOf("hydrogen") !== -1) return "Architecture & deep debug";
    if (id.indexOf("orchestrator") !== -1) return "Plan with one model, execute with another";
    if (id.indexOf("opus") !== -1) return "Anthropic Opus";
    if (id.indexOf("sonnet") !== -1) return "Anthropic Sonnet";
    return "";
}

function basename(p) {
    const clean = String(p || "").replace(/[\/\\]+$/, "");
    if (!clean) return "";
    const idx = Math.max(clean.lastIndexOf("/"), clean.lastIndexOf("\\"));
    return idx >= 0 ? clean.slice(idx + 1) : clean;
}

function relPath(p, workspacePath) {
    const full = String(p || "").replace(/\\/g, "/");
    const ws = String(workspacePath || "").replace(/\\/g, "/").replace(/\/+$/, "");
    if (!full) return "";
    if (ws && full.indexOf(ws + "/") === 0) return full.slice(ws.length + 1);
    return full;
}

function isNavKey(key) {
    // Qt.Key constants are fixed integer codes so .pragma library JS stays dependency-free.
    return key === 0x01000013 // Up
        || key === 0x01000015 // Down
        || key === 0x01000012 // Left
        || key === 0x01000014 // Right
        || key === 0x01000001 // Tab
        || key === 0x01000002 // Backtab
        || key === 0x01000004 // Return
        || key === 0x01000005 // Enter
        || key === 0x01000000 // Escape
        || key === 0x20       // Space
        || key === 0x01000016 // PageUp
        || key === 0x01000017 // PageDown
        || key === 0x01000010 // Home
        || key === 0x01000011;// End
}

function dedupeDiffs(session) {
    if (!session) return [];
    const seen = {};
    const out = [];
    const pushList = function(list) {
        if (!list || typeof list.length !== "number") return;
        for (let i = list.length - 1; i >= 0; i--) {
            const d = list[i];
            if (!d || !d.filePath) continue;
            const k = String(d.filePath);
            if (seen[k]) continue;
            seen[k] = true;
            out.push(d);
        }
    };
    pushList(session.diffs);
    const turns = session.turns;
    if (turns && typeof turns.length === "number") {
        for (let t = turns.length - 1; t >= 0; t--) {
            if (turns[t]) pushList(turns[t].diffs);
        }
    }
    return out;
}

function verbColor(verb) {
    const v = String(verb || "").toLowerCase();
    if (v === "run" || v === "ran" || v === "exec" || v === "shell" || v === "bash" || v === "cmd") return "#e8ab82";
    if (v === "edit" || v === "edited" || v === "write" || v === "wrote" || v === "patch" || v === "patched" || v === "create" || v === "created") return "#9ad697";
    if (v === "read" || v === "analyzed" || v === "view" || v === "viewed" || v === "open" || v === "opened") return "#89b4fa";
    if (v === "search" || v === "searched" || v === "grep" || v === "grepped" || v === "find" || v === "found" || v === "list" || v === "listed" || v === "fetch" || v === "fetched") return "#bfa0eb";
    if (v === "delete" || v === "deleted" || v === "remove" || v === "removed") return "#e68ba4";
    return "#8ad1c6";
}

function processSummaryLabel(stepsCount, hasThinking, elapsedLabel) {
    const parts = [];
    if (hasThinking) parts.push("Thought");
    const n = Number(stepsCount || 0);
    if (n > 0) parts.push(n + (n === 1 ? " step" : " steps"));
    const el = String(elapsedLabel || "").trim();
    if (el.length > 0) parts.push(el);
    return parts.length > 0 ? parts.join(" · ") : "Process";
}

function toolDisplayName(toolName, verb) {
    const t = String(toolName || "").toLowerCase();
    if (t === "run_command" || t === "bash") return "Bash";
    if (t === "read_file" || t === "view_file" || t === "read") return "Read";
    if (t === "edit_file" || t === "replace_file_content" || t === "multi_replace_file_content" || t === "edit" || t === "multiedit") return "Edit";
    if (t === "write_file" || t === "write_to_file" || t === "write") return "Write";
    if (t === "grep_search" || t === "find_by_name" || t === "grep" || t === "glob" || t === "list_dir") return "Grep";
    if (t === "search_web" || t === "websearch") return "Search";
    if (t === "invoke_subagent" || t === "task" || t === "swarm") return "Subagent";
    if (t === "manage_task") return "Task";
    if (t === "ask_question" || t === "askuserquestion") return "Ask";
    const v = String(verb || "").trim();
    return v.length > 0 ? v : (toolName ? String(toolName) : "Tool");
}

function shortDisplayPath(p, workspacePath) {
    const raw = String(p || "").replace(/\\/g, "/");
    if (!raw) return "";
    const ws = String(workspacePath || "").replace(/\\/g, "/").replace(/\/+$/, "");
    let s = raw;
    if (ws && raw.indexOf(ws + "/") === 0) {
        s = raw.slice(ws.length + 1);
    } else if (raw.indexOf("/home/") === 0) {
        const rest = raw.slice(6);
        const slash = rest.indexOf("/");
        if (slash >= 0) s = "~" + rest.slice(slash);
    }
    if (s.length <= 44) return s;
    const parts = s.split("/");
    if (parts.length <= 2) return s;
    const head = parts[0] === "~" ? "~/" + (parts[1] || "") : parts[0];
    return head + "/…/" + parts[parts.length - 1];
}

function runningActivityLabel(toolName, verb) {
    const name = toolDisplayName(toolName, verb);
    if (name === "Bash") return "Running command…";
    if (name === "Read") return "Reading file…";
    if (name === "Edit" || name === "Write") return "Writing file…";
    if (name === "Grep" || name === "Search") return "Searching…";
    if (name === "Subagent") return "Running subagent…";
    return "Running…";
}

function thoughtMetaLabel(durationMs, tokens, isActive) {
    const parts = [];
    const d = Number(durationMs || 0);
    if (d >= 100) parts.push("for " + formatDurationMs(d));
    const tok = Number(tokens || 0);
    if (tok > 0) parts.push(formatCompactTokens(tok) + " tokens");
    if (parts.length === 0) return isActive ? "Thinking…" : "Thought";
    return (isActive ? "Thinking " : "Thought ") + parts.join(", ");
}
