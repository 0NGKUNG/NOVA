// Dual-runtime pure-JS unit test suite shared by Qt 6 (run_qml.qml) and Node.js (run_node.js).
// Zero external dependencies and zero hardcoded hexes.

function runAll(mods) {
    var passed = 0;
    var failed = 0;
    var failures = [];

    function assert(cond, msg) {
        if (cond) {
            passed++;
        } else {
            failed++;
            failures.push("FAIL: " + msg);
        }
    }

    function assertEq(actual, expected, msg) {
        var ok = actual === expected || (actual !== actual && expected !== expected);
        if (ok) {
            passed++;
        } else {
            failed++;
            failures.push("FAIL: " + msg + " (expected " + JSON.stringify(expected) + ", got " + JSON.stringify(actual) + ")");
        }
    }

    // ---- 1. MathEval ----
    var MathEval = mods.MathEval;
    assertEq(MathEval.evaluate("2 + 3 * 4"), 14, "MathEval precedence");
    assertEq(MathEval.evaluate("(2 + 3) * 4"), 20, "MathEval parentheses");
    assertEq(MathEval.evaluate("10 - 3 - 2"), 5, "MathEval left-associative subtraction");
    assertEq(MathEval.evaluate("2^3^2"), 512, "MathEval right-associative power");
    assertEq(MathEval.evaluate("-5 + 2"), -3, "MathEval unary minus");
    assertEq(MathEval.evaluate("-(2 + 3)"), -5, "MathEval negated group");
    assertEq(MathEval.evaluate("17 % 5"), 2, "MathEval modulo");
    assertEq(MathEval.evaluate("sqrt(16)"), 4, "MathEval sqrt");
    assertEq(MathEval.evaluate("abs(-7)"), 7, "MathEval abs");
    assertEq(MathEval.evaluate("pow(2, 10)"), 1024, "MathEval pow");
    assertEq(MathEval.evaluate("min(4, 2, 9)"), 2, "MathEval min");
    assertEq(MathEval.evaluate("max(4, 2, 9)"), 9, "MathEval max");
    assertEq(MathEval.evaluate("round(pi * 100)"), 314, "MathEval pi constant");
    assert(isNaN(MathEval.evaluate("process.exit(1)")), "MathEval rejects arbitrary call");
    assert(isNaN(MathEval.evaluate("Function('return 1')()")), "MathEval rejects Function constructor");
    assert(isNaN(MathEval.evaluate("")), "MathEval rejects empty");
    assert(isNaN(MathEval.evaluate("1 +")), "MathEval rejects trailing operator");
    var deep = "";
    for (var di = 0; di < 35; di++) deep += "(";
    deep += "1";
    for (var dj = 0; dj < 35; dj++) deep += ")";
    assert(isNaN(MathEval.evaluate(deep)), "MathEval rejects >32 nesting depth");
    var tooLong = "";
    for (var li = 0; li < 260; li++) tooLong += "1";
    assert(isNaN(MathEval.evaluate(tooLong)), "MathEval rejects >256-char expression");

    // ---- 2. CalendarLogic ----
    var Cal = mods.CalendarLogic;
    assertEq(Cal.isValidDateKey("2026-12-27"), true, "Cal valid date key");
    assertEq(Cal.isValidDateKey("2026-02-29"), false, "Cal rejects non-leap Feb 29");
    assertEq(Cal.isValidDateKey("2028-02-29"), true, "Cal accepts leap Feb 29");
    assertEq(Cal.isValidDateKey("2026-13-01"), false, "Cal rejects month 13");

    var cells = Cal.buildMonthCells(2026, 11); // Dec 2026
    assertEq(cells.length, 42, "Cal month grid always has 42 cells");
    var feb2027 = Cal.buildMonthCells(2027, 1); // Feb 2027 starts on Monday, 28 days
    assertEq(feb2027.length, 42, "Cal Feb 2027 has 42 cells");
    assertEq(feb2027[7].key, "2027-02-01", "Cal centers 4-week Feb 2027 with leading row");

    var q1 = Cal.parseQuickTaskText("14:00-15:30 Lecture");
    assert(q1 && q1.title === "Lecture" && q1.start === "14:00" && q1.end === "15:30", "Cal quick form 1 (time range prefix)");
    var q2 = Cal.parseQuickTaskText("Standup 0930 1000");
    assert(q2 && q2.title === "Standup" && q2.start === "09:30" && q2.end === "10:00", "Cal quick form 2 (time range suffix)");
    var q3 = Cal.parseQuickTaskText("10:00 Quiz");
    assert(q3 && q3.title === "Quiz" && q3.start === "10:00" && q3.end === "", "Cal quick form 3 (single time prefix)");
    var q4 = Cal.parseQuickTaskText("Submit lab 2359");
    assert(q4 && q4.title === "Submit lab" && q4.start === "23:59" && q4.end === "", "Cal quick form 4 (single time suffix)");
    assertEq(Cal.parseQuickTaskText("No time here"), null, "Cal quick returns null without time");
    assert(Cal.validateParsedEvent({ title: "Bad", start: "15:00", end: "14:00" }).length > 0, "Cal rejects end <= start");

    var metaEnc = Cal.encodeSlotMeta("2026-12-01", "2026-12-31", ["2026-12-27"], false);
    var repItem = { id: "r1", title: "Lab", slots: [{ days: [0], start: "10:00", end: "12:00", note: metaEnc }] };
    assertEq(Cal.slotMatchesDate(repItem, repItem.slots[0], "2026-12-20", "2026-12-20"), true, "Cal repeat matches Sunday inside bounds");
    assertEq(Cal.slotMatchesDate(repItem, repItem.slots[0], "2026-12-27", "2026-12-20"), false, "Cal repeat respects skip date");
    assertEq(Cal.slotMatchesDate(repItem, repItem.slots[0], "2026-12-21", "2026-12-20"), false, "Cal repeat rejects Monday");
    assertEq(Cal.slotMatchesDate(repItem, repItem.slots[0], "2027-01-03", "2026-12-20"), false, "Cal repeat respects until bound");
    var archItem = { id: "r2", title: "Old", slots: [{ days: [0], start: "09:00", end: "10:00", note: Cal.encodeSlotMeta("", "", [], true) }] };
    assertEq(Cal.slotMatchesDate(archItem, archItem.slots[0], "2026-12-27", "2026-12-27"), false, "Cal archived hides today/future");
    assertEq(Cal.slotMatchesDate(archItem, archItem.slots[0], "2026-12-20", "2026-12-27"), true, "Cal archived keeps past");

    var oneTime = { id: "e1", title: "Exam", date: "2026-12-15", start: "09:00", end: "11:00" };
    var special = { id: "s1", tag: "special", date: "2000-12-27", note: "2020", title: "★ | Anniversary" };
    var idx = Cal.buildDateIndex([repItem, oneTime, special], cells, "2026-12-27", "blue", "pink");
    assert(idx && idx.dotsByDate["2026-12-15"] && idx.dotsByDate["2026-12-15"].length === 1, "Cal date index counts one-time dot");
    assert(!idx.dotsByDate["2026-12-20"], "Cal date index excludes repeating from month dots");
    assert(idx.specialsByDate["2026-12-27"] && idx.specialsByDate["2026-12-27"][0].yearsLabel === "6y", "Cal date index computes special date yearsLabel");
    assertEq(Cal.specialIconKind("🎂"), "birthday", "Cal specialIconKind matches cake emoji");
    assertEq(Cal.specialIconKind("bd"), "birthday", "Cal specialIconKind matches bd token");
    assertEq(Cal.specialIconKind("💕"), "anniversary", "Cal specialIconKind matches two-hearts emoji");
    assertEq(Cal.specialIconKind("❤️"), "anniversary", "Cal specialIconKind matches heart emoji with VS16");
    assertEq(Cal.specialIconKind("anni"), "anniversary", "Cal specialIconKind matches anni token");
    assertEq(Cal.specialIconKind("⭐"), "", "Cal specialIconKind returns empty for unknown emote");
    assertEq(Cal.specialIconKind(""), "", "Cal specialIconKind returns empty for blank");
    assertEq(Cal.applySpecialEmote("🎂 | My Birthday", "anni"), "anni | My Birthday", "Cal applySpecialEmote swaps existing prefix");
    assertEq(Cal.applySpecialEmote("🎂 | My Birthday", ""), "My Birthday", "Cal applySpecialEmote strips prefix when token empty");
    assertEq(Cal.applySpecialEmote("Mom's BD", "bd"), "bd | Mom's BD", "Cal applySpecialEmote adds prefix to plain name");

    var layout = Cal.computeTimelineLayout([
        { id: "a", startMin: 600, endMin: 720 },
        { id: "b", startMin: 660, endMin: 780 },
        { id: "c", startMin: 900, endMin: 960 }
    ]);
    assertEq(layout.length, 3, "Cal layout preserves count");
    assert(layout[0].col !== layout[1].col && layout[0].cols === 2 && layout[1].cols === 2, "Cal overlapping events split into 2 cols");
    assert(layout[2].col === 0 && layout[2].cols === 1, "Cal isolated event uses 1 col");

    var split = Cal.splitTimeline([
        { start: "10:00", end: "12:00", item: { title: "Class" } },
        { start: "10:15", end: "", item: { title: "Roll call" } }
    ], "blue", "yellow");
    assertEq(split.ranges.length, 1, "Cal splitTimeline keeps timed range");
    assertEq(split.flags.length, 1, "Cal splitTimeline keeps flag event");
    assertEq(split.flags[0].inRange, true, "Cal flag inside range marked inRange");

    // ---- 3. AgentMarkdownHtml ----
    var Md = mods.AgentMarkdownHtml;
    var pal = {
        strongColor: "rgb(200,200,220)",
        bodyColor: "rgb(170,176,200)",
        linkColor: "rgb(125,168,240)",
        inlineCodeColor: "rgb(157,180,230)",
        inlineCodeBg: "rgb(29,32,48)",
        tableHeaderText: "rgb(142,150,179)",
        tableHeaderBg: "rgb(27,29,43)",
        tableStripeBg: "rgb(21,23,36)",
        hrBg: "rgb(38,42,61)",
        quoteColor: "rgb(142,150,179)"
    };
    assertEq(Md.isSafeUrl("https://example.com"), true, "Md allows https");
    assertEq(Md.isSafeUrl("http://example.com"), true, "Md allows http");
    assertEq(Md.isSafeUrl("mailto:user@example.com"), true, "Md allows mailto");
    assertEq(Md.isSafeUrl("javascript:alert(1)"), false, "Md rejects javascript:");
    assertEq(Md.isSafeUrl("file:///etc/passwd"), false, "Md rejects file:");
    assertEq(Md.isSafeUrl("data:text/html,hi"), false, "Md rejects data:");

    var xssHtml = Md.toRichHtml("<script>alert(1)</script> [click](javascript:alert(1))", pal);
    assert(xssHtml.indexOf("<script>") === -1 && xssHtml.indexOf("&lt;script&gt;") !== -1, "Md escapes HTML script tags");
    assert(xssHtml.indexOf("<a href") === -1, "Md strips unsafe javascript link href");

    var linkHtml = Md.toRichHtml("See [docs](https://example.com/foo_bar_baz) and snake_case_id", pal);
    assert(linkHtml.indexOf('href="https://example.com/foo_bar_baz"') !== -1, "Md preserves underscores in URL");
    assert(linkHtml.indexOf("snake_case_id") !== -1 && linkHtml.indexOf("<i>case</i>") === -1, "Md does not italicize snake_case");

    var tableHtml = Md.toRichHtml("| A | B |\n| :--- | ---: |\n| `code` | **bold** |", pal);
    assert(tableHtml.indexOf("<table") !== -1 && tableHtml.indexOf("<th") !== -1 && tableHtml.indexOf("<td") !== -1, "Md renders GFM pipe table");
    assert(tableHtml.indexOf("<b ") !== -1 && tableHtml.indexOf("code") !== -1, "Md renders bold and inline code inside table");

    // ---- 4. AgentThemeUtils ----
    var U = mods.AgentThemeUtils;
    assertEq(U.effortLabel("medium"), "Med", "Utils effortLabel medium");
    assertEq(U.effortLevel("xhigh"), 4, "Utils effortLevel xhigh");
    assertEq(U.effortFillFraction("low", 4), 0.25, "Utils effortFillFraction low");
    assertEq(U.formatCompactTokens(950), "950", "Utils compact tokens <1k");
    assertEq(U.formatCompactTokens(12400), "12k", "Utils compact tokens k");
    assertEq(U.formatCompactTokens(1500000), "1.5M", "Utils compact tokens M");
    assertEq(U.expandHome("~/foo", "/tmp/home"), "/tmp/home/foo", "Utils expandHome ~/foo");
    assertEq(U.expandHome("~", "/tmp/home"), "/tmp/home", "Utils expandHome ~");
    assertEq(U.expandHome("/abs/path", "/tmp/home"), "/abs/path", "Utils expandHome leaves absolute path");
    assertEq(U.formatDurationMs(450), "450ms", "Utils formatDurationMs ms");
    assertEq(U.formatDurationMs(75000), "1m 15s", "Utils formatDurationMs min/sec");
    assertEq(U.basename("/a/b/file.qml"), "file.qml", "Utils basename");
    assertEq(U.relPath("/repo/src/main.rs", "/repo"), "src/main.rs", "Utils relPath");
    assertEq(U.toolDisplayName("run_command", ""), "Bash", "Utils toolDisplayName run_command");
    var deduped = U.dedupeDiffs({
        diffs: [{ filePath: "/a.rs" }, { filePath: "/b.rs" }],
        turns: [{ diffs: [{ filePath: "/a.rs" }, { filePath: "/c.rs" }] }]
    });
    assertEq(deduped.length, 3, "Utils dedupeDiffs removes duplicate paths");

    // ---- 5. ConfigLoader ----
    var C = mods.ConfigLoader;
    var cfgDefaults = {
        barHeight: 32,
        barMarginX: 0,
        barMarginTop: 0,
        persistentWorkspaces: 5,
        enableBuiltinIsland: true,
        enableTopBar: false,
        daemonBaseUrl: "http://127.0.0.1:47920",
        terminalBin: "kitty",
        volumeStep: 5,
        brightnessStep: 5,
        maxNotifHistory: 80,
        taskHistoryLen: 36,
        defaultInternalMonitor: "eDP-1",
        internalModeNormal: "2880x1800@120",
        internalModeSaver: "2880x1800@48",
        internalScale: 2,
        powerSaverScript: "/home/user/.config/hypr/scripts/power-saver.sh",
        accentPreset: "blue",
        fontUI: "Adwaita Sans",
        fontMono: "JetBrainsMono Nerd Font"
    };

    var emptyCfg = C.mergeConfig(cfgDefaults, "   ", "/home/user");
    assert(emptyCfg.valid === true && emptyCfg.error === "" && !emptyCfg.hasTopBarOverride, "ConfigLoader empty input valid");
    assertEq(emptyCfg.values.barHeight, 32, "ConfigLoader empty input keeps default barHeight");

    var badJson = C.mergeConfig(cfgDefaults, "{not valid json", "/home/user");
    assert(badJson.valid === false && badJson.error.length > 0, "ConfigLoader rejects malformed JSON");
    assertEq(badJson.values.terminalBin, "kitty", "ConfigLoader keeps defaults on malformed JSON");

    var arrJson = C.mergeConfig(cfgDefaults, "[1,2,3]", "/home/user");
    assert(arrJson.valid === false && arrJson.error.length > 0, "ConfigLoader rejects non-object root");

    var validOverride = C.mergeConfig(cfgDefaults, JSON.stringify({
        defaultInternalMonitor: "eDP-2",
        internalScale: 1.5,
        internalModeNormal: "preferred",
        terminalBin: "foot",
        accentPreset: "Mauve",
        enableTopBar: true,
        powerSaverScript: "~/bin/saver.sh"
    }), "/home/user");
    assert(validOverride.valid === true && validOverride.hasTopBarOverride === true, "ConfigLoader accepts valid partial override");
    assertEq(validOverride.values.defaultInternalMonitor, "eDP-2", "ConfigLoader overrides monitor");
    assertEq(validOverride.values.internalScale, 1.5, "ConfigLoader supports fractional scale");
    assertEq(validOverride.values.internalModeNormal, "preferred", "ConfigLoader accepts preferred mode");
    assertEq(validOverride.values.terminalBin, "foot", "ConfigLoader overrides terminalBin");
    assertEq(validOverride.values.accentPreset, "mauve", "ConfigLoader normalizes accentPreset");
    assertEq(validOverride.values.enableTopBar, true, "ConfigLoader overrides enableTopBar");
    assertEq(validOverride.values.powerSaverScript, "/home/user/bin/saver.sh", "ConfigLoader expands ~ in powerSaverScript");
    assertEq(validOverride.values.volumeStep, 5, "ConfigLoader preserves unspecified default");

    var clamped = C.mergeConfig(cfgDefaults, JSON.stringify({
        barHeight: 500,
        volumeStep: 0,
        internalScale: 9
    }), "/home/user");
    assertEq(clamped.values.barHeight, 72, "ConfigLoader clamps barHeight max");
    assertEq(clamped.values.volumeStep, 1, "ConfigLoader clamps volumeStep min");
    assertEq(clamped.values.internalScale, 4, "ConfigLoader clamps internalScale max");

    assert(C.isLoopbackUrl("http://localhost:47920") === true, "ConfigLoader allows localhost loopback");
    assert(C.isLoopbackUrl("http://[::1]:47920") === true, "ConfigLoader allows IPv6 loopback");
    assert(C.isLoopbackUrl("http://192.168.1.5:47920") === false, "ConfigLoader blocks LAN URL");
    assert(C.isLoopbackUrl("https://evil.example") === false, "ConfigLoader blocks external URL");

    var badFields = C.mergeConfig(cfgDefaults, JSON.stringify({
        daemonBaseUrl: "http://192.168.1.5:47920",
        accentPreset: "neon-pink",
        defaultInternalMonitor: "eDP-1; rm -rf /",
        internalModeNormal: "bad-mode!"
    }), "/home/user");
    assertEq(badFields.values.daemonBaseUrl, "http://127.0.0.1:47920", "ConfigLoader rejects non-loopback daemonBaseUrl");
    assertEq(badFields.values.accentPreset, "blue", "ConfigLoader rejects unknown accentPreset");
    assertEq(badFields.values.defaultInternalMonitor, "eDP-1", "ConfigLoader rejects unsafe monitor name");
    assertEq(badFields.values.internalModeNormal, "2880x1800@120", "ConfigLoader rejects invalid monitor mode");

    var goodLocal = C.mergeConfig(cfgDefaults, JSON.stringify({
        daemonBaseUrl: "http://localhost:47920/"
    }), "/home/user");
    assertEq(goodLocal.values.daemonBaseUrl, "http://localhost:47920", "ConfigLoader strips trailing slash on valid loopback");

    // ---- 6. TaskModelBuilder ----
    var TM = mods.TaskModelBuilder;
    assertEq(TM.formatCpu(0.01), "0%", "TaskModelBuilder formatCpu zero threshold");
    assertEq(TM.formatCpu(4.36), "4.4%", "TaskModelBuilder formatCpu <10 decimal");
    assertEq(TM.formatCpu(42.7), "43%", "TaskModelBuilder formatCpu >=10 integer");
    assertEq(TM.formatRam(0), "0 MB", "TaskModelBuilder formatRam zero");
    assertEq(TM.formatRam(51200), "50 MB", "TaskModelBuilder formatRam MB");
    assertEq(TM.formatRam(2097152), "2.00 GB", "TaskModelBuilder formatRam GB");
    assertEq(TM.formatRateShort(2048), "2 KB/s", "TaskModelBuilder formatRateShort KB/s");
    assertEq(TM.formatRateOrZero(100), "0", "TaskModelBuilder formatRateOrZero noise floor");
    assertEq(TM.formatUptime(90061), "1d 1h", "TaskModelBuilder formatUptime days");
    assertEq(TM.formatUptime(3720), "1h 2m", "TaskModelBuilder formatUptime hours");
    assertEq(TM.formatUptime(180), "3m", "TaskModelBuilder formatUptime minutes");

    var ra = TM.makeRow({ rowKey: "a", title: "Alpha", cpu: 10, rssKb: 500 });
    var rb = TM.makeRow({ rowKey: "b", title: "Beta", cpu: 30, rssKb: 100 });
    assert(TM.cmpRows(ra, rb, "cpu", false) > 0, "TaskModelBuilder cmpRows cpu desc");
    assert(TM.cmpRows(ra, rb, "name", true) < 0, "TaskModelBuilder cmpRows name asc");
    assert(TM.cmpRows(ra, rb, "ram", false) < 0, "TaskModelBuilder cmpRows ram desc");

    var built = TM.buildUnifiedRows({
        windows: [{ rowKey: "win:1", cls: "kitty", title: "Terminal", wsId: 1, pid: 100, winAddr: "0x1", iconSrc: "" }],
        trays: [{ rowKey: "tray:steam:0", rawId: "steam", label: "Steam", iconSrc: "" }],
        processes: [
            { pid: 100, comm: "kitty", state: "S", cpu: 5, rssKb: 1000 },
            { pid: 101, comm: "bash", state: "S", cpu: 1, rssKb: 200 },
            { pid: 200, comm: "steam", state: "S", cpu: 2, rssKb: 3000 },
            { pid: 300, comm: "daemon", state: "S", cpu: 0.5, rssKb: 400 }
        ],
        pidTreeStats: {
            "100": {
                cpu: 6, rssKb: 1200, count: 2, pids: [100, 101],
                children: [{ pid: 101, comm: "bash", state: "S", cpu: 1, rssKb: 200 }]
            }
        },
        filterText: "",
        sortBy: "cpu",
        sortAsc: false,
        groupAppsOpen: true,
        groupBgOpen: true,
        expandedAppPids: { "100": true },
        selectedRowKey: "proc:300"
    });
    assertEq(built.treePids["tray:steam:0"].length, 1, "TaskModelBuilder matches tray PID");
    assertEq(built.treePids["tray:steam:0"][0], 200, "TaskModelBuilder resolves steam tray PID");
    assert(built.rows.some(function(r) { return r.rowKey === "child:100:101"; }), "TaskModelBuilder expands child row");
    assert(!built.rows.some(function(r) { return r.rowKey === "proc:100"; }), "TaskModelBuilder excludes owned window PID from bg");
    assert(!built.rows.some(function(r) { return r.rowKey === "proc:101"; }), "TaskModelBuilder excludes owned child PID from bg");
    assert(built.rows.some(function(r) { return r.rowKey === "proc:300"; }), "TaskModelBuilder keeps unowned bg proc");
    assert(built.selectedRowInfo && built.selectedRowInfo.pid === 300, "TaskModelBuilder refreshes selectedRowInfo");

    var filtered = TM.buildUnifiedRows({
        windows: [{ rowKey: "win:1", cls: "kitty", title: "Terminal", wsId: 1, pid: 100 }],
        processes: [{ pid: 300, comm: "daemon", cpu: 1, rssKb: 100 }],
        filterText: "term"
    });
    assert(filtered.rows.some(function(r) { return r.rowKey === "win:1"; }), "TaskModelBuilder filter keeps matching window");
    assert(!filtered.rows.some(function(r) { return r.rowKey === "proc:300"; }), "TaskModelBuilder filter drops non-matching proc");

    var dupProcs = [
        { pid: 694, comm: "dbus-broker", cpu: 0.2, rssKb: 4000, diskReadBps: 0, diskWriteBps: 0, netRxBps: 0, netTxBps: 0, gpu: 0 },
        { pid: 951, comm: "dbus-broker", cpu: 0.5, rssKb: 3000, diskReadBps: 0, diskWriteBps: 0, netRxBps: 0, netTxBps: 0, gpu: 0 },
        { pid: 1158, comm: "dbus-broker", cpu: 0.1, rssKb: 2500, diskReadBps: 0, diskWriteBps: 0, netRxBps: 0, netTxBps: 0, gpu: 0 }
    ];
    var grouped = TM.buildUnifiedRows({
        windows: [], trays: [], processes: dupProcs, pidTreeStats: {},
        expandedAppPids: {}, groupAppsOpen: true, groupBgOpen: true,
        filterText: "", sortBy: "ram", sortAsc: false, selectedRowKey: ""
    });
    var grpRow = grouped.rows.filter(function(r) { return r.rowKey === "procgrp:dbus-broker"; })[0];
    assert(!!grpRow && grpRow.hasKids && grpRow.treeCount === 3, "TaskModelBuilder groups same-name bg procs");
    assertEq(grpRow ? grpRow.rssKb : 0, 9500, "TaskModelBuilder sums rssKb across grouped bg procs");
    assert(Math.abs((grpRow ? grpRow.cpu : 0) - 0.8) < 0.001, "TaskModelBuilder sums cpu across grouped bg procs");

    var expandedBg = TM.buildUnifiedRows({
        windows: [], trays: [], processes: dupProcs, pidTreeStats: {},
        expandedAppPids: { "bg:dbus-broker": true }, groupAppsOpen: true, groupBgOpen: true,
        filterText: "", sortBy: "ram", sortAsc: false, selectedRowKey: ""
    });
    assert(expandedBg.rows.some(function(r) { return r.rowKey === "procchild:dbus-broker:694"; }), "TaskModelBuilder expands bg child 694");
    assert(expandedBg.rows.some(function(r) { return r.rowKey === "procchild:dbus-broker:951"; }), "TaskModelBuilder expands bg child 951");
    assert(expandedBg.rows.some(function(r) { return r.rowKey === "procchild:dbus-broker:1158"; }), "TaskModelBuilder expands bg child 1158");

    var singlePid = TM.buildUnifiedRows({
        windows: [], trays: [], processes: dupProcs, pidTreeStats: {},
        expandedAppPids: {}, groupAppsOpen: true, groupBgOpen: true,
        filterText: "951", sortBy: "ram", sortAsc: false, selectedRowKey: ""
    });
    assert(singlePid.rows.some(function(r) { return r.rowKey === "proc:951"; }), "TaskModelBuilder ungroups single PID filter match");

    // ---- 7. AgentKeyRouter ----
    var KR = mods.AgentKeyRouter;
    assertEq(KR.routeComposerKey({ key: "2", ctrl: true }).action, "select_session_index", "KeyRouter Ctrl+2");
    assertEq(KR.routeComposerKey({ key: "2", ctrl: true }).arg, 1, "KeyRouter Ctrl+2 zero-indexed arg");
    assertEq(KR.routeComposerKey({ key: "o", ctrl: true }).action, "toggle_steps", "KeyRouter Ctrl+O");
    assertEq(KR.routeComposerKey({ key: "n", ctrl: true }).action, "new_chat", "KeyRouter Ctrl+N");
    assertEq(KR.routeComposerKey({ key: "w", ctrl: true }).action, "close_chat", "KeyRouter Ctrl+W");
    assertEq(KR.routeComposerKey({ key: "c", ctrl: true, hasSession: true, isSessionLive: true, hasSelection: false }).action, "stop_session", "KeyRouter Ctrl+C stops live session");
    assertEq(KR.routeComposerKey({ key: "c", ctrl: true, hasSession: true, isSessionLive: true, hasSelection: true }).action, "noop", "KeyRouter Ctrl+C respects text selection");
    assertEq(KR.routeComposerKey({ key: "Left", ctrl: true }).arg, -1, "KeyRouter Ctrl+Left cycles prev");
    assertEq(KR.routeComposerKey({ key: "Up", alt: true }).action, "history_prev", "KeyRouter Alt+Up history");
    assertEq(KR.routeComposerKey({ key: "4", alt: true }).action, "select_island_tab", "KeyRouter Alt+4 switches tab");
    assertEq(KR.routeComposerKey({ key: "4", alt: true }).arg, 3, "KeyRouter Alt+4 index 3");
    assertEq(KR.routeComposerKey({ key: "Backtab" }).action, "cycle_permission", "KeyRouter Shift+Tab cycles permission");
    assertEq(KR.routeComposerKey({ key: "Escape" }).action, "escape", "KeyRouter Escape");
    assertEq(KR.routeComposerKey({ key: "Tab", fileMenuOpen: true }).action, "file_accept", "KeyRouter file picker accept");
    assertEq(KR.routeComposerKey({ key: "Return", slashMenuOpen: true }).action, "slash_execute", "KeyRouter slash execute");
    assertEq(KR.routeComposerKey({ key: "y", hasSessionApproval: true, hasInputText: false }).action, "approval_allow", "KeyRouter y approves");
    assertEq(KR.routeComposerKey({ key: "a", hasSessionApproval: true, hasInputText: false }).action, "approval_allow_session", "KeyRouter a approves session");
    assertEq(KR.routeComposerKey({ key: "n", hasSessionApproval: true, hasInputText: false }).action, "approval_deny", "KeyRouter n denies");
    assertEq(KR.routeComposerKey({ key: "y", hasSessionApproval: true, hasInputText: true }).action, "noop", "KeyRouter y types normally when composer non-empty");
    assertEq(KR.routeComposerKey({ key: "Return", shift: false }).action, "submit", "KeyRouter Enter submits");
    assertEq(KR.routeComposerKey({ key: "Return", shift: true }).accepted, false, "KeyRouter Shift+Enter inserts newline");
    assertEq(KR.routeComposerKey({ key: "Up", cursorPosition: 0 }).action, "focus_sub_bar", "KeyRouter Up at pos 0 jumps to bar");

    assertEq(KR.parseInitialQuery("search:foo"), null, "KeyRouter ignores non-agent query");
    assertEq(KR.parseInitialQuery("agent:model").kind, "model", "KeyRouter parses agent:model");
    var ms = KR.parseInitialQuery("agent:model:2:3");
    assert(ms.kind === "model_select" && ms.arg === "2" && ms.subArg === "3", "KeyRouter parses agent:model:idx:zone");
    assertEq(KR.parseInitialQuery("agent:effort:high").arg, "high", "KeyRouter parses agent:effort:high");
    assertEq(KR.parseInitialQuery("agent:history").arg, "resume", "KeyRouter maps history -> resume");
    assertEq(KR.parseInitialQuery("agent:admin:mcp").arg, "mcp", "KeyRouter parses agent:admin:mcp");
    assertEq(KR.parseInitialQuery("agent:admin").arg, "mcp", "KeyRouter defaults agent:admin -> mcp");
    assertEq(KR.parseInitialQuery("agent:slash:diff").arg, "diff", "KeyRouter parses agent:slash:diff");
    assertEq(KR.parseInitialQuery("agent:restore_orch").kind, "restore_orch", "KeyRouter parses agent:restore_orch");

    // ---- 8. MonitorHistory ----
    var MH = mods.MonitorHistory;
    assertEq(MH.HISTORY_MAX, 60, "MonitorHistory HISTORY_MAX is 60");
    var sampleTs = new Date(2026, 11, 27, 9, 5, 7).getTime();
    assertEq(MH.formatTimeLabel(sampleTs), "09:05:07", "MonitorHistory formatTimeLabel pads HH:MM:SS");

    var sampleProcs = [
        { pid: 10, comm: "idle", cpu: 0.01, rssKb: 10240, diskReadBps: 0, diskWriteBps: 0, netRxBps: 0, netTxBps: 0, gpu: 0, vramKb: 0 },
        { pid: 20, comm: "zen", cpu: 14.2, rssKb: 2097152, diskReadBps: 524288, diskWriteBps: 524288, netRxBps: 2048, netTxBps: 1024, gpu: 12.5, vramKb: 262144 },
        { pid: 30, comm: "cargo", cpu: 72.8, rssKb: 524288, diskReadBps: 10485760, diskWriteBps: 2097152, netRxBps: 0, netTxBps: 0, gpu: 0, vramKb: 0 },
        { pid: 40, comm: "hyprland", cpu: 4.5, rssKb: 262144, diskReadBps: 0, diskWriteBps: 0, netRxBps: 0, netTxBps: 0, gpu: 38.2, vramKb: 524288 }
    ];
    var top = MH.extractTopConsumers(sampleProcs, 2);
    assertEq(top.cpu.length, 2, "MonitorHistory cpu top limited to 2");
    assertEq(top.cpu[0].comm, "cargo", "MonitorHistory cpu sorted desc");
    assertEq(top.cpu[0].label, "73%", "MonitorHistory cpu >=10 rounded");
    assertEq(top.memory[0].comm, "zen", "MonitorHistory memory sorted desc");
    assertEq(top.memory[0].label, "2.00 GB", "MonitorHistory memory GB label");
    assertEq(top.disk[0].comm, "cargo", "MonitorHistory disk sorted desc");
    assertEq(top.network.length, 1, "MonitorHistory network skips zero entries");
    assertEq(top.network[0].label, "3 KB/s", "MonitorHistory network KB/s label");
    assertEq(top.gpu[0].comm, "hyprland", "MonitorHistory gpu sorted desc");

    var gpuMix = MH.extractTopConsumers([
        { pid: 1, comm: "comp", cpu: 0, rssKb: 0, diskReadBps: 0, diskWriteBps: 0, netRxBps: 0, netTxBps: 0, gpu: 58.0, vramKb: 512000 },
        { pid: 2, comm: "term", cpu: 0, rssKb: 0, diskReadBps: 0, diskWriteBps: 0, netRxBps: 0, netTxBps: 0, gpu: 1.3, vramKb: 90000 },
        { pid: 3, comm: "browser", cpu: 0, rssKb: 0, diskReadBps: 0, diskWriteBps: 0, netRxBps: 0, netTxBps: 0, gpu: 0, vramKb: 606000 }
    ], 5).gpu;
    assert(gpuMix[0].pct >= gpuMix[1].pct && gpuMix[1].pct >= gpuMix[2].pct, "MonitorHistory GPU bars stay monotonic");
    assertEq(gpuMix[2].pct, 0, "MonitorHistory 0% GPU VRAM-only bar is 0 when active GPU present");

    assert(!MH.isSpikeSample({ cpu: 5, gpu: 4, diskMb: 0.2, netKb: 50, ram: 30 }), "MonitorHistory idle not a spike");
    assert(MH.isSpikeSample({ cpu: 32, gpu: 0, diskMb: 0, netKb: 0, ram: 20 }), "MonitorHistory cpu>=30 is spike");
    assert(MH.isSpikeSample({ cpu: 5, gpu: 40, diskMb: 0, netKb: 0, ram: 20 }), "MonitorHistory gpu>=35 is spike");
    assert(MH.isSpikeSample({ cpu: 5, gpu: 0, diskMb: 15, netKb: 0, ram: 20 }), "MonitorHistory disk>=12MB is spike");
    assert(MH.isSpikeSample({ cpu: 5, gpu: 0, diskMb: 0, netKb: 4096, ram: 20 }), "MonitorHistory net>=2048KB is spike");
    assert(MH.isSpikeSample({ cpu: 5, gpu: 0, diskMb: 0, netKb: 0, ram: 85 }), "MonitorHistory ram>=80 is spike");

    var meta = [
        { timeLabel: "10:00:00", cpu: 8,  hasTop: false, top: null },
        { timeLabel: "10:00:03", cpu: 22, hasTop: true,  top: top },
        { timeLabel: "10:00:06", cpu: 10, hasTop: false, top: null },
        { timeLabel: "10:00:09", cpu: 12, hasTop: false, top: null },
        { timeLabel: "10:00:12", cpu: 45, hasTop: true,  top: top },
        { timeLabel: "10:00:15", cpu: 65, hasTop: true,  top: top },
        { timeLabel: "10:00:18", cpu: 55, hasTop: true,  top: top },
        { timeLabel: "10:00:21", cpu: 40, hasTop: true,  top: top }
    ];
    var snapExact = MH.findSnapshotForIndex(meta, 1);
    assert(snapExact.exact && snapExact.offset === 0 && snapExact.snapEntry === meta[1], "MonitorHistory exact snapshot");
    var snapNear = MH.findSnapshotForIndex(meta, 2);
    assert(!snapNear.exact && snapNear.offset === 1 && snapNear.snapEntry === meta[1], "MonitorHistory nearest left snapshot");
    var snapNone = MH.findSnapshotForIndex([{ timeLabel: "10:00:00", cpu: 5, hasTop: false, top: null }], 0);
    assert(!snapNone.exact && snapNone.snapEntry === null && snapNone.offset === -1, "MonitorHistory no snapshot available");

    var spikes = MH.topSpikesForMetric(meta, "cpu", 3);
    assertEq(spikes.length, 2, "MonitorHistory spikes respect 4-sample spacing");
    assertEq(spikes[0].index, 5, "MonitorHistory highest spike first");
    assertEq(spikes[1].index, 1, "MonitorHistory second spaced spike");

    assertEq(MH.indexFromX(0, 590, 60, 60), 0, "MonitorHistory indexFromX left edge");
    assertEq(MH.indexFromX(590, 590, 60, 60), 59, "MonitorHistory indexFromX right edge");
    assertEq(MH.indexFromX(0, 590, 10, 60), 0, "MonitorHistory indexFromX clamps partial left");
    assertEq(MH.indexFromX(590, 590, 10, 60), 9, "MonitorHistory indexFromX partial right");
    assertEq(MH.indexFromX(100, 590, 0, 60), -1, "MonitorHistory indexFromX empty returns -1");

    var tsMeta = [
        { tsMs: 1000 },
        { tsMs: 2000 },
        { tsMs: 3000 }
    ];
    assertEq(MH.findIndexByTs(tsMeta, 2000), 1, "MonitorHistory findIndexByTs finds exact timestamp");
    assertEq(MH.findIndexByTs(tsMeta.slice(1), 2000), 0, "MonitorHistory findIndexByTs follows shifted timestamp");
    assertEq(MH.findIndexByTs(tsMeta.slice(2), 2000), -1, "MonitorHistory findIndexByTs returns -1 once scrolled off");

    // ---- 9. MonitorHistory anomaly tracker ----
    var tr = {};
    var res = null;
    for (var ti = 0; ti < 5; ti++) {
        res = MH.updateAnomalyTracker(tr, [
            { pid: 101, rssKb: 200000 + ti * 12000, cpu: 5, gpu: 0, diskReadBps: 0, diskWriteBps: 0 },
            { pid: 102, rssKb: 100000, cpu: 82, gpu: 0, diskReadBps: 0, diskWriteBps: 0 },
            { pid: 103, rssKb: 100000, cpu: 5, gpu: 0, diskReadBps: 30000000, diskWriteBps: 0 },
            { pid: 104, rssKb: 100000, cpu: 2, gpu: 0, diskReadBps: 0, diskWriteBps: 0 }
        ], 100000 + ti * 6000);
        tr = res.state;
    }
    assertEq(res.badges["101"], "LEAK", "Anomaly detects sustained RAM growth");
    assertEq(res.badges["102"], "HOT", "Anomaly detects sustained CPU>=65");
    assertEq(res.badges["103"], "IO", "Anomaly detects sustained disk I/O");
    assertEq(res.badges["104"], undefined, "Anomaly does not flag stable process");
    var pruned = MH.updateAnomalyTracker(tr, [{ pid: 104, rssKb: 100000, cpu: 1, gpu: 0, diskReadBps: 0, diskWriteBps: 0 }], 200000);
    assertEq(pruned.state["101"], undefined, "Anomaly prunes exited PID");

    // ---- 10. OverviewLogic (Visual Workspace Overview) ----
    var OV = mods.OverviewLogic;
    var ovWs = [
        { id: 1, name: "1" },
        { id: 2, name: "2" },
        { id: 7, name: "7" },
        { id: -99, name: "special:magic" }
    ];
    var ovTls = [
        { address: "0xaaa", title: "agy — NOVA", workspace: { id: 1 }, lastIpcObject: { address: "0xaaa", class: "kitty", at: [0, 0], size: [960, 1080], floating: false, focusHistoryID: 0 } },
        { address: "0xbbb", title: "Lecture.pdf", workspace: { id: 1 }, lastIpcObject: { address: "0xbbb", class: "zathura", at: [960, 0], size: [960, 1080], floating: false, focusHistoryID: 1 } },
        { address: "0xccc", title: "Calculator", workspace: { id: 1 }, lastIpcObject: { address: "0xccc", class: "qalc", at: [400, 300], size: [300, 200], floating: true, focusHistoryID: 2 } },
        { address: "0xddd", title: "Discord", workspace: { id: 2 }, lastIpcObject: { address: "0xddd", class: "discord", at: [0, 0], size: [1920, 1080], floating: false, focusHistoryID: 0 } },
        { address: "0xeee", title: "Scratch", workspace: { id: -99 }, lastIpcObject: { address: "0xeee", class: "kitty", at: [0, 0], size: [800, 600], floating: true, focusHistoryID: 0 } }
    ];
    var ovModel = OV.buildWorkspaces(ovWs, ovTls, 2, 5, "");
    assertEq(ovModel.workspaces.length, 6, "Overview builds persistent 1..5 plus ws 7, skipping special");
    assertEq(ovModel.totalWindows, 4, "Overview counts non-special windows only");
    assertEq(ovModel.nextEmptyWsId, 6, "Overview finds smallest unused workspace id");
    assert(ovModel.workspaces[1].isActive === true, "Overview marks active workspace");
    assertEq(ovModel.workspaces[0].windows[2].address, "0xccc", "Overview sorts floating windows after tiled");

    var ovFilt = OV.buildWorkspaces(ovWs, ovTls, 2, 5, "lect");
    assertEq(ovFilt.workspaces.length, 1, "Overview filter hides empty workspaces");
    assertEq(ovFilt.workspaces[0].id, 1, "Overview filter retains matching workspace");
    assertEq(ovFilt.workspaces[0].windows[0].title, "Lecture.pdf", "Overview filter matches window title");

    var mini = OV.computeMiniLayout(ovModel.workspaces[0].windows, 0, 0, 1920, 1080, 320, 180, 4);
    assertEq(mini.length, 3, "Overview mini layout preserves window count");
    assert(mini[0].w < 160 && mini[0].x >= 0 && mini[0].x + mini[0].w <= 320, "Overview mini layout scales & clamps X");
    assert(mini[2].zOrder > mini[0].zOrder, "Overview mini layout places floating window above tiled");

    var gridFallback = OV.computeMiniLayout([
        { address: "0x1", at: [0, 0], size: [0, 0], floating: false },
        { address: "0x2", at: [0, 0], size: [0, 0], floating: false }
    ], 0, 0, 1920, 1080, 320, 180, 4);
    assertEq(gridFallback.length, 2, "Overview mini layout falls back to grid for missing sizes");
    assert(gridFallback[1].x > gridFallback[0].x, "Overview fallback grid places windows side-by-side");

    var navRight = OV.stepSelection(ovModel.workspaces, 0, 1, 1, 0);
    assert(navRight.wsIdx === 1 && navRight.winIdx === 0, "Overview stepSelection moves right and selects first window");
    var navWrapLeft = OV.stepSelection(ovModel.workspaces, 0, 0, -1, 0);
    assert(navWrapLeft.wsIdx === 5 && navWrapLeft.winIdx === -1, "Overview stepSelection wraps left onto empty workspace");
    var navDown = OV.stepSelection(ovModel.workspaces, 0, 2, 0, 1);
    assert(navDown.wsIdx === 0 && navDown.winIdx === 0, "Overview stepSelection wraps window index down");

    var rects = [
        { wsId: 1, isNew: false, x: 10, y: 10, w: 100, h: 60 },
        { wsId: 6, isNew: true,  x: 120, y: 10, w: 100, h: 60 }
    ];
    var hit1 = OV.hitWorkspaceCard(150, 40, rects);
    assert(hit1 && hit1.wsId === 6 && hit1.isNew === true, "Overview hitWorkspaceCard hits +New card");
    assertEq(OV.hitWorkspaceCard(5, 5, rects), null, "Overview hitWorkspaceCard returns null outside cards");

    // Fixed 10-slot overview (5x2 grid: 1-5, 6-9, 0)
    var fixed = OV.buildFixedWorkspaces(ovWs, ovTls, 2, 10, "");
    assertEq(fixed.workspaces.length, 10, "Overview fixed builds exact 10 slots");
    assertEq(fixed.workspaces[9].displayKey, "0", "Overview slot 10 uses displayKey 0");
    assertEq(fixed.workspaces[1].isActive, true, "Overview fixed marks active workspace 2");
    assertEq(fixed.activeCount, 2, "Overview fixed counts occupied workspaces");

    var fixedFilt = OV.buildFixedWorkspaces(ovWs, ovTls, 2, 10, "disc");
    assertEq(fixedFilt.workspaces.length, 10, "Overview fixed keeps all 10 slots while filtering");
    assertEq(fixedFilt.workspaces[1].hasMatch, true, "Overview fixed tags matching workspace 2");
    assertEq(fixedFilt.workspaces[0].hasMatch, false, "Overview fixed tags non-matching workspace 1");
    assertEq(fixedFilt.workspaces[1].windows[0].matchesFilter, true, "Overview fixed tags matching window");

    assertEq(OV.stepGridSelection(10, 0, 5, 1, 0), 1, "Overview 5x2 grid steps right");
    assertEq(OV.stepGridSelection(10, 0, 5, -1, 0), 9, "Overview 5x2 grid wraps left to slot 0");
    assertEq(OV.stepGridSelection(10, 1, 5, 0, 1), 6, "Overview 5x2 grid steps down a row");
    assertEq(OV.stepGridSelection(10, 1, 5, 0, -1), 6, "Overview 5x2 grid wraps up to bottom row");
    assertEq(OV.stepGridSelection(10, 7, 5, 0, 1), 2, "Overview 5x2 grid wraps down to top row");

    // Fixed 9-slot overview (3x3 grid: 1-3, 4-6, 7-9)
    var fixed9 = OV.buildFixedWorkspaces(ovWs, ovTls, 2, 9, "");
    assertEq(fixed9.workspaces.length, 9, "Overview fixed builds exact 9 slots for 3x3");
    assertEq(fixed9.workspaces[8].displayKey, "9", "Overview slot 9 uses displayKey 9");
    assertEq(fixed9.workspaces[1].isActive, true, "Overview 3x3 marks active workspace 2");
    assertEq(fixed9.activeCount, 2, "Overview 3x3 counts occupied workspaces");

    assertEq(OV.stepGridSelection(9, 0, 3, 1, 0), 1, "Overview 3x3 grid steps right");
    assertEq(OV.stepGridSelection(9, 0, 3, -1, 0), 8, "Overview 3x3 grid wraps left to slot 9");
    assertEq(OV.stepGridSelection(9, 1, 3, 0, 1), 4, "Overview 3x3 grid steps down a row");
    assertEq(OV.stepGridSelection(9, 1, 3, 0, -1), 7, "Overview 3x3 grid wraps up to bottom row");
    assertEq(OV.stepGridSelection(9, 7, 3, 0, 1), 1, "Overview 3x3 grid wraps down to top row");

    var hiDpi = OV.logicalMonitorSize(2880, 1800, 2, 0);
    assert(hiDpi.w === 1440 && hiDpi.h === 900, "Overview logicalMonitorSize scales 2880x1800@2 to 1440x900");
    var frac = OV.logicalMonitorSize(2560, 1440, 1.5, 0);
    assert(frac.w === 1707 && frac.h === 960, "Overview logicalMonitorSize handles fractional scale 1.5");
    var rot = OV.logicalMonitorSize(2880, 1800, 2, 1);
    assert(rot.w === 900 && rot.h === 1440, "Overview logicalMonitorSize swaps dimensions on rotated transform");

    // ---- Formatters ----
    var Fmt = mods.Formatters;
    assertEq(Fmt.formatCpu(0), "0%", "Formatters formatCpu zero");
    assertEq(Fmt.formatCpu(4.34), "4.3%", "Formatters formatCpu <10");
    assertEq(Fmt.formatCpu(23.7), "24%", "Formatters formatCpu >=10");
    assertEq(Fmt.formatRam(0), "0 MB", "Formatters formatRam zero");
    assertEq(Fmt.formatRam(512), "1 MB", "Formatters formatRam clamps tiny positive to 1 MB");
    assertEq(Fmt.formatRam(1048576 * 2.5), "2.50 GB", "Formatters formatRam GB");
    assertEq(Fmt.formatRateShort(0), "0 B/s", "Formatters formatRateShort zero");
    assertEq(Fmt.formatRateShort(2048), "2 KB/s", "Formatters formatRateShort KB/s");
    assertEq(Fmt.formatRateShort(5 * 1048576), "5.0 MB/s", "Formatters formatRateShort MB/s");
    assertEq(Fmt.formatRateShort(20 * 1048576), "20 MB/s", "Formatters formatRateShort >=10 MB/s");
    assertEq(Fmt.formatRateOrZero(256), "0", "Formatters formatRateOrZero below threshold");
    assertEq(Fmt.formatRateOrZero(2048), "2 KB/s", "Formatters formatRateOrZero above threshold");
    assertEq(Fmt.formatUptime(90060), "1d 1h", "Formatters formatUptime days");
    assertEq(Fmt.formatUptime(7260), "2h 1m", "Formatters formatUptime hours");
    assertEq(Fmt.formatUptime(300), "5m", "Formatters formatUptime mins");
    assertEq(Fmt.formatDurationMs(450), "450ms", "Formatters formatDurationMs ms");
    assertEq(Fmt.formatDurationMs(2340), "2.3s", "Formatters formatDurationMs short s");
    assertEq(Fmt.formatDurationMs(75000), "1m 15s", "Formatters formatDurationMs m s");
    assertEq(Fmt.formatCompactTokens(0), "0", "Formatters formatCompactTokens zero");
    assertEq(Fmt.formatCompactTokens(1540), "2k", "Formatters formatCompactTokens k");
    assertEq(Fmt.formatCompactTokens(2500000), "2.5M", "Formatters formatCompactTokens M");
    assertEq(Fmt.formatElapsed("2026-01-01T00:00:00Z", "2026-01-01T00:00:05Z"), "5.0s", "Formatters formatElapsed");
    var baseNow = Date.parse("2026-06-15T12:00:00Z");
    assertEq(Fmt.formatRelativeTime(baseNow - 20000, baseNow), "just now", "Formatters formatRelativeTime now");
    assertEq(Fmt.formatRelativeTime(baseNow - 180000, baseNow), "3m ago", "Formatters formatRelativeTime mins");
    assertEq(Fmt.formatRelativeTimeCompact(baseNow - 20000, baseNow), "now", "Formatters compact now");
    assertEq(Fmt.formatRelativeTimeCompact(baseNow - 7200000, baseNow), "2h", "Formatters compact hours");
    assertEq(Fmt.formatRelativeTimeCompact(baseNow - 86400000 * 3, baseNow), "3d", "Formatters compact days");
    assertEq(Fmt.formatMediaTime(3723), "1:02:03", "Formatters formatMediaTime h:mm:ss");
    assertEq(Fmt.formatMediaTime(65), "1:05", "Formatters formatMediaTime m:ss");
    assertEq(Fmt.basename("/home/user/proj/"), "proj", "Formatters basename strips trailing slash");
    assertEq(Fmt.expandHome("~/notes", "/tmp/h"), "/tmp/h/notes", "Formatters expandHome");
    assertEq(Fmt.escapeHtml("<a href=\"x\">&"), "&lt;a href=&quot;x&quot;&gt;&amp;", "Formatters escapeHtml");
    assertEq(Fmt.cpuHeatLevel(55), 4, "Formatters cpuHeatLevel critical");
    assertEq(Fmt.ramHeatLevel(500 * 1024), 2, "Formatters ramHeatLevel med");
    assertEq(Fmt.diskHeatLevel(10000), 0, "Formatters diskHeatLevel quiet");
    assertEq(Fmt.netHeatLevel(2000000), 3, "Formatters netHeatLevel high");
    assertEq(Fmt.gpuHeatLevel(1), 1, "Formatters gpuHeatLevel low");

    // ---- 10. AnnotateDraw ----
    var AD = mods.AnnotateDraw;
    assertEq(AD.toolIndex("arrow"), 0, "AnnotateDraw toolIndex arrow");
    assertEq(AD.toolIndex("box"), 1, "AnnotateDraw toolIndex box");
    assertEq(AD.toolIndex("pen"), 2, "AnnotateDraw toolIndex pen");
    assertEq(AD.toolIndex("highlighter"), 3, "AnnotateDraw toolIndex highlighter");
    assertEq(AD.toolIndex("blur"), 4, "AnnotateDraw toolIndex blur");
    assertEq(AD.toolIndex("text"), 5, "AnnotateDraw toolIndex text");
    assertEq(AD.toolIndex("unknown"), 0, "AnnotateDraw toolIndex fallback");
    assertEq(AD.toolLabel("arrow"), "Arrow", "AnnotateDraw toolLabel arrow");
    assertEq(AD.toolLabel("box"), "Box", "AnnotateDraw toolLabel box");
    assertEq(AD.toolLabel("pen"), "Pen", "AnnotateDraw toolLabel pen");
    assertEq(AD.toolLabel("highlighter"), "Highlighter", "AnnotateDraw toolLabel highlighter");
    assertEq(AD.toolLabel("blur"), "Blur", "AnnotateDraw toolLabel blur");
    assertEq(AD.toolLabel("text"), "Text", "AnnotateDraw toolLabel text");
    assertEq(AD.toolLabel("unknown"), "Arrow", "AnnotateDraw toolLabel fallback");

    function makeMockCtx() {
        var calls = [];
        var c = {
            calls: calls,
            saves: 0,
            restores: 0,
            lineWidth: 2,
            globalAlpha: 1.0,
            strokeStyle: "",
            fillStyle: "",
            lineCap: "",
            lineJoin: "",
            font: "",
            textBaseline: "",
            save: function() { c.saves++; calls.push("save"); },
            restore: function() { c.restores++; calls.push("restore"); },
            beginPath: function() { calls.push("beginPath"); },
            closePath: function() { calls.push("closePath"); },
            moveTo: function(x, y) { calls.push("moveTo"); },
            lineTo: function(x, y) { calls.push("lineTo"); },
            quadraticCurveTo: function() { calls.push("quadraticCurveTo"); },
            arc: function() { calls.push("arc"); },
            fill: function() { calls.push("fill"); },
            stroke: function() { calls.push("stroke"); },
            strokeRect: function() { calls.push("strokeRect"); },
            fillRect: function() { calls.push("fillRect"); },
            setLineDash: function() { calls.push("setLineDash"); },
            strokeText: function(t) { calls.push("strokeText:" + t); },
            fillText: function(t) { calls.push("fillText:" + t); }
        };
        return c;
    }

    var adColors = {
        blurFallback: "rgba(0,0,0,0.6)",
        draftStroke: "rgba(255,255,255,0.8)",
        textStroke: "rgba(0,0,0,0.7)"
    };
    var c1 = makeMockCtx();
    AD.drawSmoothStroke(c1, [{ x: 0.5, y: 0.5 }], 100, 100);
    assert(c1.calls.indexOf("arc") !== -1 && c1.calls.indexOf("fill") !== -1, "AnnotateDraw 1pt stroke uses arc+fill");

    var c2 = makeMockCtx();
    AD.drawSmoothStroke(c2, [{ x: 0.1, y: 0.2 }, { x: 0.8, y: 0.9 }], 100, 100);
    assert(c2.calls.indexOf("moveTo") !== -1 && c2.calls.indexOf("lineTo") !== -1 && c2.calls.indexOf("stroke") !== -1, "AnnotateDraw 2pt stroke uses lineTo+stroke");

    var c4 = makeMockCtx();
    AD.drawSmoothStroke(c4, [{ x: 0.1, y: 0.1 }, { x: 0.3, y: 0.4 }, { x: 0.6, y: 0.2 }, { x: 0.9, y: 0.8 }], 100, 100);
    assert(c4.calls.indexOf("quadraticCurveTo") !== -1 && c4.calls.indexOf("stroke") !== -1, "AnnotateDraw 4pt stroke uses quadraticCurveTo+stroke");

    var cn = makeMockCtx();
    AD.drawShape(cn, null, 100, 100, false, null, 0, 0, adColors);
    assertEq(cn.calls.length, 0, "AnnotateDraw null shape is no-op");

    var cb = makeMockCtx();
    AD.drawShape(cb, { kind: "box", x0: 0.8, y0: 0.7, x1: 0.2, y1: 0.1, color: "rgba(255,0,0,1)", size: 3 }, 200, 100, false, null, 0, 0, adColors);
    assert(cb.calls.indexOf("strokeRect") !== -1 && cb.saves === cb.restores, "AnnotateDraw box draws & balances save/restore");

    var ca = makeMockCtx();
    AD.drawShape(ca, { kind: "arrow", x0: 0.1, y0: 0.1, x1: 0.9, y1: 0.5, color: "rgba(0,255,0,1)", size: 4 }, 200, 100, false, null, 0, 0, adColors);
    assert(ca.calls.indexOf("stroke") !== -1 && ca.calls.indexOf("fill") !== -1 && ca.saves === ca.restores, "AnnotateDraw arrow draws shaft+head");

    var cp = makeMockCtx();
    AD.drawShape(cp, { kind: "pen", points: [{ x: 0.2, y: 0.2 }, { x: 0.5, y: 0.5 }], color: "rgba(0,0,255,1)", size: 3 }, 200, 100, false, null, 0, 0, adColors);
    assert(cp.calls.indexOf("stroke") !== -1 && cp.saves === cp.restores, "AnnotateDraw pen draws & balances");

    var ch = makeMockCtx();
    AD.drawShape(ch, { kind: "highlighter", points: [{ x: 0.1, y: 0.2 }, { x: 0.4, y: 0.2 }], color: "rgba(255,255,0,1)", size: 4 }, 200, 100, false, null, 0, 0, adColors);
    assertEq(ch.globalAlpha, 0.36, "AnnotateDraw highlighter sets globalAlpha 0.36");
    assert(ch.saves === ch.restores, "AnnotateDraw highlighter balances save/restore");

    var cbl = makeMockCtx();
    var px = [12, 34, 56, 255, 78, 90, 12, 255, 34, 56, 78, 255, 90, 12, 34, 255];
    AD.drawShape(cbl, { kind: "blur", x0: -0.2, y0: -0.1, x1: 1.2, y1: 1.1, size: 3 }, 64, 64, true, px, 2, 2, adColors);
    assert(cbl.calls.indexOf("fillRect") !== -1 && cbl.calls.indexOf("setLineDash") !== -1 && cbl.saves === cbl.restores, "AnnotateDraw blur mosaic clamps + draft dash + balances");

    var cbf = makeMockCtx();
    AD.drawShape(cbf, { kind: "blur", x0: 0.1, y0: 0.1, x1: 0.5, y1: 0.5, size: 3 }, 100, 100, false, null, 0, 0, adColors);
    assertEq(cbf.fillStyle, adColors.blurFallback, "AnnotateDraw blur falls back without sample pixels");
    assert(cbf.saves === cbf.restores, "AnnotateDraw blur fallback balances");

    var ct = makeMockCtx();
    AD.drawShape(ct, { kind: "text", x: 0.2, y: 0.3, text: "Hello", color: "rgba(255,255,255,1)", size: 4 }, 200, 100, false, null, 0, 0, adColors);
    assert(ct.calls.indexOf("strokeText:Hello") !== -1 && ct.calls.indexOf("fillText:Hello") !== -1 && ct.saves === ct.restores, "AnnotateDraw text draws stroke+fill & balances");

    return { passed: passed, failed: failed, failures: failures };
}

if (typeof module !== "undefined" && module.exports) {
    module.exports = { runAll: runAll };
}
