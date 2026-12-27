.pragma library

// Pure-JS keyboard & IPC initialQuery router for AgentsTab.
// Uses normalized key names so it runs cleanly without Qt globals in both Qt 6 V4 and Node.js.

function routeComposerKey(ctx) {
    var c = ctx || {};
    var key = String(c.key || "");
    var ctrl = !!c.ctrl;
    var alt = !!c.alt;
    var shift = !!c.shift;
    var digit = (key.length === 1 && key >= "1" && key <= "9") ? (key.charCodeAt(0) - 49) : -1;

    // Ctrl shortcuts (without Alt)
    if (ctrl && !alt) {
        if (digit >= 0) return { accepted: true, action: "select_session_index", arg: digit };
        if (key === "v") return { accepted: true, action: "paste", arg: null };
        if (key === "o") return { accepted: true, action: "toggle_steps", arg: null };
        if (key === "n") return { accepted: true, action: "new_chat", arg: null };
        if (key === "w") return { accepted: true, action: "close_chat", arg: null };
        if (key === "c" && c.hasSession && c.isSessionLive && !c.hasSelection) {
            return { accepted: true, action: "stop_session", arg: null };
        }
        if (key === "Up") return { accepted: true, action: "scroll_by", arg: -96 };
        if (key === "Down") return { accepted: true, action: "scroll_by", arg: 96 };
        if (key === "PageUp") return { accepted: true, action: "scroll_page", arg: -1 };
        if (key === "PageDown") return { accepted: true, action: "scroll_page", arg: 1 };
        if (key === "Home") return { accepted: true, action: "scroll_top", arg: null };
        if (key === "End") return { accepted: true, action: "scroll_bottom", arg: null };
        if (key === "Left") return { accepted: true, action: "cycle_session", arg: -1 };
        if (key === "Right") return { accepted: true, action: "cycle_session", arg: 1 };
    }

    // Alt shortcuts (without Ctrl)
    if (alt && !ctrl) {
        if (key === "Up") return { accepted: true, action: "history_prev", arg: null };
        if (key === "Down") return { accepted: true, action: "history_next", arg: null };
        if (digit >= 0 && digit < 8) return { accepted: true, action: "select_island_tab", arg: digit };
    }

    // Shift+Tab cycles permission preset
    if (key === "Backtab" || (key === "Tab" && shift)) {
        return { accepted: true, action: "cycle_permission", arg: null };
    }

    if (key === "Escape") return { accepted: true, action: "escape", arg: null };

    // @file mention picker navigation
    if (c.fileMenuOpen) {
        if (key === "Down") return { accepted: true, action: "file_move", arg: 1 };
        if (key === "Up") return { accepted: true, action: "file_move", arg: -1 };
        if (key === "Tab" || key === "Return") return { accepted: true, action: "file_accept", arg: null };
    }

    // Slash command palette navigation
    if (c.slashMenuOpen) {
        if (key === "Down") return { accepted: true, action: "slash_move", arg: 1 };
        if (key === "Up") return { accepted: true, action: "slash_move", arg: -1 };
        if (key === "Tab") return { accepted: true, action: "slash_complete", arg: null };
        if (key === "Return") return { accepted: true, action: "slash_execute", arg: null };
    }

    // Quick approval hotkeys when composer is empty
    if (c.hasSessionApproval && !c.hasInputText) {
        if (key === "y") return { accepted: true, action: "approval_allow", arg: null };
        if (key === "a") return { accepted: true, action: "approval_allow_session", arg: "session" };
        if (key === "n") return { accepted: true, action: "approval_deny", arg: null };
    }

    // Enter submits (Shift+Enter inserts newline)
    if (key === "Return") {
        if (shift) return { accepted: false, action: "noop", arg: null };
        return { accepted: true, action: "submit", arg: null };
    }

    // Up arrow at column 0 jumps focus to context bar
    if (key === "Up" && Number(c.cursorPosition || 0) === 0) {
        return { accepted: true, action: "focus_sub_bar", arg: null };
    }

    return { accepted: false, action: "noop", arg: null };
}

function parseInitialQuery(rawQuery) {
    var q = String(rawQuery || "").trim();
    if (q.indexOf("agent:") !== 0) return null;
    var spec = q.slice(6);

    if (spec === "model") return { kind: "model", arg: "", subArg: "" };
    if (spec.indexOf("model:") === 0) {
        var parts = spec.split(":");
        return {
            kind: "model_select",
            arg: parts.length >= 2 ? parts[1] : "",
            subArg: parts.length >= 3 ? parts[2] : ""
        };
    }
    if (spec === "effort") return { kind: "effort", arg: "", subArg: "" };
    if (spec.indexOf("effort:") === 0) return { kind: "effort_set", arg: spec.slice(7), subArg: "" };
    if (spec === "usage" || spec === "project" || spec === "diff" || spec === "rewind"
        || spec === "tasks" || spec === "rename" || spec === "agents" || spec === "add_dir"
        || spec === "artifact") {
        return { kind: "popover", arg: spec, subArg: "" };
    }
    if (spec === "resume" || spec === "history") return { kind: "popover", arg: "resume", subArg: "" };
    if (spec === "admin") return { kind: "admin", arg: "mcp", subArg: "" };
    if (spec.indexOf("admin:") === 0) return { kind: "admin", arg: spec.slice(6), subArg: "" };
    if (spec.indexOf("slash:") === 0) return { kind: "slash", arg: spec.slice(6), subArg: "" };
    if (spec === "restore_orch") return { kind: "restore_orch", arg: "", subArg: "" };
    if (spec === "new") return { kind: "new", arg: "", subArg: "" };
    if (spec === "restore_session") return { kind: "restore_session", arg: "", subArg: "" };
    return null;
}
