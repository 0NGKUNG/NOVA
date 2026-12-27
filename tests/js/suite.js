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

    return { passed: passed, failed: failed, failures: failures };
}

if (typeof module !== "undefined" && module.exports) {
    module.exports = { runAll: runAll };
}
