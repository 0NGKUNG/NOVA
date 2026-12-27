.pragma library

// Single source of truth for AGY-native slash commands, aliases, and 4-tier search ranking.

var NATIVE_COMMANDS = [
    { id: "resume",         aliases: ["switch", "conversation", "history"], desc: "Search & resume past AGY chats",          kind: "action", badge: "AGY" },
    { id: "rewind",         aliases: ["undo", "rollback"],                  desc: "Rewind turns & undo code changes",         kind: "action", badge: "AGY" },
    { id: "diff",           aliases: ["changes", "revert"],                 desc: "Inspect changed files & revert edits",     kind: "action", badge: "AGY" },
    { id: "btw",            aliases: [],                                    desc: "Ask a side-question without interrupting", kind: "action", badge: "AGY" },
    { id: "model",          aliases: ["models"],                            desc: "Switch AGY model & effort",                kind: "action", badge: "AGY" },
    { id: "effort",         aliases: ["thinking-level", "reasoning"],       desc: "Set reasoning effort (low..xhigh)",        kind: "action", badge: "AGY" },
    { id: "usage",          aliases: ["quota"],                             desc: "Quota windows, resets & context",          kind: "action", badge: "AGY" },
    { id: "login",          aliases: ["switch-account", "account"],         desc: "Sign in or switch Google account",         kind: "action", badge: "AGY" },
    { id: "logout",         aliases: ["signout"],                           desc: "Sign out of current AGY account",          kind: "action", badge: "AGY" },
    { id: "projects",       aliases: ["project", "dir", "cd"],              desc: "Switch or add workspace folder",           kind: "action", badge: "AGY" },
    { id: "rename",         aliases: ["title"],                             desc: "Rename the active conversation",           kind: "action", badge: "AGY" },
    { id: "add-dir",        aliases: ["dirs", "extra-dir"],                 desc: "Attach extra directories to session",      kind: "action", badge: "AGY" },
    { id: "agents",         aliases: ["agent"],                             desc: "Select custom AGY agent profile",          kind: "action", badge: "AGY" },
    { id: "sandbox",        aliases: [],                                    desc: "Toggle sandbox mode for this session",     kind: "action", badge: "AGY" },
    { id: "permissions",    aliases: ["mode", "perm"],                      desc: "Cycle Auto / Accept / Default / Plan",     kind: "action", badge: "AGY" },
    { id: "artifact",       aliases: ["artifacts"],                         desc: "View generated session artifacts",         kind: "action", badge: "AGY" },
    { id: "tasks",          aliases: ["queue", "subagents"],                desc: "Manage queued messages & subagents",       kind: "action", badge: "AGY" },
    { id: "mcp",            aliases: [],                                    desc: "Manage MCP servers",                       kind: "action", badge: "AGY" },
    { id: "plugin",         aliases: ["plugins"],                           desc: "Toggle AGY plugins",                       kind: "action", badge: "AGY" },
    { id: "skills",         aliases: ["skill"],                             desc: "Browse installed AGY skills",              kind: "action", badge: "AGY" },
    { id: "hooks",          aliases: [],                                    desc: "Toggle AGY lifecycle hook groups",         kind: "action", badge: "AGY" },
    { id: "config",         aliases: ["settings"],                          desc: "AGY CLI settings & trusted workspaces",    kind: "action", badge: "AGY" },
    { id: "remote-control", aliases: ["remote"],                            desc: "Start / stop AGY remote control",          kind: "action", badge: "AGY" },
    { id: "clear",          aliases: ["new"],                               desc: "Start a fresh AGY chat",                   kind: "action", badge: "AGY" },
    { id: "fork",           aliases: ["branch"],                            desc: "Fork the active conversation",             kind: "action", badge: "AGY" },
    { id: "copy",           aliases: [],                                    desc: "Copy last assistant reply",                kind: "action", badge: "AGY" },
    { id: "thinking",       aliases: ["steps"],                             desc: "Toggle thinking & tool steps",             kind: "action", badge: "AGY" },
    { id: "compact",        aliases: [],                                    desc: "Compact conversation context",             kind: "cli",    badge: "AGY" }
];

var TAB_COMMANDS = [
    { id: "stop",  aliases: ["cancel"], desc: "Stop the active AGY turn", kind: "action", badge: "Tab" },
    { id: "close", aliases: [],         desc: "Close active chat tab",    kind: "action", badge: "Tab" }
];

var CORE_DAEMON_NAMES = {
    "help": true, "clear": true, "compact": true, "model": true, "effort": true,
    "usage": true, "quota": true, "login": true, "logout": true, "resume": true, "fork": true, "copy": true,
    "permissions": true, "hooks": true, "mcp": true, "plugin": true, "skills": true,
    "agents": true, "config": true, "rename": true, "add-dir": true, "sandbox": true,
    "diff": true, "rewind": true, "btw": true, "tasks": true, "artifact": true,
    "remote-control": true, "projects": true, "thinking": true, "status": true,
    "memory": true, "doctor": true, "changelog": true, "export": true, "cost": true
};

function buildSlashItems(liveCommands) {
    const out = [];
    const seen = {};

    for (let i = 0; i < NATIVE_COMMANDS.length; i++) {
        const c = NATIVE_COMMANDS[i];
        out.push(c);
        seen[c.id] = true;
    }

    const list = (liveCommands && typeof liveCommands.length === "number") ? liveCommands : [];
    const coreExtras = [];
    const skillExtras = [];
    for (let i = 0; i < list.length; i++) {
        const item = list[i];
        if (!item) continue;
        const name = String(item.name || "").replace(/^\/+/, "").trim();
        if (!name || seen[name]) continue;
        seen[name] = true;
        const entry = {
            id: name,
            aliases: [],
            desc: String(item.description || ("Run /" + name)),
            kind: "cli",
            badge: CORE_DAEMON_NAMES[name] ? "AGY" : "Skill"
        };
        if (CORE_DAEMON_NAMES[name]) coreExtras.push(entry);
        else skillExtras.push(entry);
    }

    for (let i = 0; i < coreExtras.length; i++) out.push(coreExtras[i]);
    for (let i = 0; i < skillExtras.length; i++) out.push(skillExtras[i]);
    for (let i = 0; i < TAB_COMMANDS.length; i++) {
        const t = TAB_COMMANDS[i];
        if (!seen[t.id]) {
            seen[t.id] = true;
            out.push(t);
        }
    }
    return out;
}

// 4-tier ranking: id.startsWith -> alias.startsWith -> id/alias includes -> desc (only if 1-3 empty).
function filterSlashItems(allItems, rawQuery) {
    const q = String(rawQuery || "").replace(/^\/+/, "").trim().toLowerCase();
    const list = (allItems && typeof allItems.length === "number") ? allItems : [];
    if (!q) return list;

    const t1 = [];
    const t2 = [];
    const t3 = [];
    const t4 = [];
    for (let i = 0; i < list.length; i++) {
        const item = list[i];
        const id = String(item.id || "").toLowerCase();
        const aliases = (item.aliases && typeof item.aliases.length === "number") ? item.aliases : [];
        const desc = String(item.desc || "").toLowerCase();

        if (id.indexOf(q) === 0) {
            t1.push(item);
            continue;
        }
        let aliasStart = false;
        let aliasHit = false;
        for (let a = 0; a < aliases.length; a++) {
            const al = String(aliases[a] || "").toLowerCase();
            if (al.indexOf(q) === 0) { aliasStart = true; break; }
            if (al.indexOf(q) !== -1) aliasHit = true;
        }
        if (aliasStart) {
            t2.push(item);
            continue;
        }
        if (id.indexOf(q) !== -1 || aliasHit) {
            t3.push(item);
            continue;
        }
        if (desc.indexOf(q) !== -1) {
            t4.push(item);
        }
    }
    const merged = t1.concat(t2).concat(t3);
    return merged.length > 0 ? merged : t4;
}

function resolveAlias(rawName) {
    const clean = String(rawName || "").replace(/^\/+/, "").trim().toLowerCase();
    for (let i = 0; i < NATIVE_COMMANDS.length; i++) {
        const c = NATIVE_COMMANDS[i];
        if (c.id === clean) return c.id;
        for (let a = 0; a < c.aliases.length; a++) {
            if (c.aliases[a] === clean) return c.id;
        }
    }
    for (let i = 0; i < TAB_COMMANDS.length; i++) {
        const t = TAB_COMMANDS[i];
        if (t.id === clean) return t.id;
        for (let a = 0; a < t.aliases.length; a++) {
            if (t.aliases[a] === clean) return t.id;
        }
    }
    return clean;
}
