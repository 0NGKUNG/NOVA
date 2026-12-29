"use strict";

// Node.js runner for the shared Qt .pragma library JS unit test suite (used in CI).
const fs = require("fs");
const path = require("path");
const vm = require("vm");
const { runAll } = require("./suite.js");

const root = path.resolve(__dirname, "..", "..");

function loadPragmaModule(relPath, exportNames) {
    const abs = path.join(root, relPath);
    const raw = fs.readFileSync(abs, "utf8");
    const stripped = raw.replace(/^\s*\.pragma\s+library\s*\r?\n/, "");
    const suffix = "\n({ " + exportNames.map(n => n + ": " + n).join(", ") + " });\n";
    const ctx = vm.createContext({
        Math,
        Date,
        JSON,
        RegExp,
        Number,
        String,
        Array,
        Object,
        parseInt,
        parseFloat,
        isNaN,
        isFinite,
        encodeURIComponent,
        decodeURIComponent
    });
    return vm.runInContext(stripped + suffix, ctx, { filename: abs });
}

const mods = {
    MathEval: loadPragmaModule("shell/utils/MathEval.js", ["evaluate"]),
    CalendarLogic: loadPragmaModule("shell/utils/CalendarLogic.js", [
        "isValidDateKey",
        "buildMonthCells",
        "parseQuickTaskText",
        "validateParsedEvent",
        "encodeSlotMeta",
        "slotMeta",
        "slotMatchesDate",
        "buildDateIndex",
        "specialIconKind",
        "applySpecialEmote",
        "computeTimelineLayout",
        "splitTimeline"
    ]),
    AgentMarkdownHtml: loadPragmaModule("shell/modules/island/agents/AgentMarkdownHtml.js", [
        "isSafeUrl",
        "toRichHtml"
    ]),
    AgentThemeUtils: loadPragmaModule("shell/modules/island/agents/AgentThemeUtils.js", [
        "effortLabel",
        "effortLevel",
        "effortFillFraction",
        "formatCompactTokens",
        "expandHome",
        "formatDurationMs",
        "basename",
        "relPath",
        "toolDisplayName",
        "dedupeDiffs"
    ]),
    ConfigLoader: loadPragmaModule("shell/config/ConfigLoader.js", [
        "ACCENT_PRESETS",
        "isLoopbackUrl",
        "expandHome",
        "mergeConfig"
    ]),
    TaskModelBuilder: loadPragmaModule("shell/modules/island/tasks/TaskModelBuilder.js", [
        "numOr",
        "formatCpu",
        "formatRam",
        "formatRateShort",
        "formatRateOrZero",
        "formatUptime",
        "makeRow",
        "sameRow",
        "cmpRows",
        "buildUnifiedRows"
    ]),
    AgentKeyRouter: loadPragmaModule("shell/modules/island/agents/AgentKeyRouter.js", [
        "routeComposerKey",
        "parseInitialQuery"
    ]),
    MonitorHistory: loadPragmaModule("shell/modules/island/tasks/MonitorHistory.js", [
        "HISTORY_MAX",
        "formatTimeLabel",
        "extractTopConsumers",
        "isSpikeSample",
        "metricValueForEntry",
        "findSnapshotForIndex",
        "topSpikesForMetric",
        "indexFromX",
        "findIndexByTs",
        "updateAnomalyTracker"
    ]),
    OverviewLogic: loadPragmaModule("shell/utils/OverviewLogic.js", [
        "buildWorkspaces",
        "computeMiniLayout",
        "stepSelection",
        "hitWorkspaceCard",
        "buildFixedWorkspaces",
        "stepGridSelection",
        "logicalMonitorSize"
    ])
};

const res = runAll(mods);
for (const line of res.failures) {
    console.error(line);
}
console.log(`JS unit tests (Node.js): ${res.passed} passed, ${res.failed} failed`);
process.exit(res.failed > 0 ? 1 : 0);
