"use strict";

// Node.js runner for the shared Qt .pragma library JS unit test suite (used in CI).
const fs = require("fs");
const path = require("path");
const vm = require("vm");
const { runAll } = require("./suite.js");

const root = path.resolve(__dirname, "..", "..");

function loadPragmaModule(relPath, exportNames, cache) {
    const abs = path.resolve(root, relPath);
    const memo = cache || Object.create(null);
    if (memo[abs] && !exportNames) return memo[abs];
    const raw = fs.readFileSync(abs, "utf8");
    const importLines = [];
    const stripped = raw
        .replace(/^\s*\.pragma\s+library\s*\r?\n/, "")
        .replace(/^\s*\.import\s+"([^"]+)"\s+as\s+([A-Za-z_][A-Za-z0-9_]*)\s*$/gm, (_, depRel, alias) => {
            importLines.push({ depRel, alias });
            return "";
        });
    const ctxObj = {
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
    };
    for (const imp of importLines) {
        const depAbs = path.resolve(path.dirname(abs), imp.depRel);
        const depRelFromRoot = path.relative(root, depAbs);
        ctxObj[imp.alias] = loadPragmaModule(depRelFromRoot, null, memo);
    }
    const suffix = exportNames
        ? "\n({ " + exportNames.map(n => n + ": " + n).join(", ") + " });\n"
        : "\n(function() { var __exp = {}; " +
          [...stripped.matchAll(/^function\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(/gm)]
              .map(m => `__exp.${m[1]} = ${m[1]};`)
              .join(" ") +
          " return __exp; })();\n";
    const ctx = vm.createContext(ctxObj);
    const loaded = vm.runInContext(stripped + suffix, ctx, { filename: abs });
    if (!exportNames) memo[abs] = loaded;
    return loaded;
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
    ]),
    Formatters: loadPragmaModule("shell/utils/Formatters.js", [
        "formatCpu",
        "formatRam",
        "formatRateShort",
        "formatRateOrZero",
        "formatUptime",
        "formatDurationMs",
        "formatCompactTokens",
        "formatElapsed",
        "formatRelativeTime",
        "formatRelativeTimeCompact",
        "formatMediaTime",
        "basename",
        "expandHome",
        "escapeHtml",
        "cpuHeatLevel",
        "ramHeatLevel",
        "diskHeatLevel",
        "netHeatLevel",
        "gpuHeatLevel"
    ]),
    AnnotateDraw: loadPragmaModule("shell/modules/capture/AnnotateDraw.js", [
        "toolIndex",
        "toolLabel",
        "drawSmoothStroke",
        "drawShape"
    ])
};

const res = runAll(mods);
for (const line of res.failures) {
    console.error(line);
}
console.log(`JS unit tests (Node.js): ${res.passed} passed, ${res.failed} failed`);
process.exit(res.failed > 0 ? 1 : 0);
