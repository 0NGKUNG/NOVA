import QtQuick
import "../../shell/utils/MathEval.js" as MathEval
import "../../shell/utils/CalendarLogic.js" as CalendarLogic
import "../../shell/modules/island/agents/AgentMarkdownHtml.js" as AgentMarkdownHtml
import "../../shell/modules/island/agents/AgentThemeUtils.js" as AgentThemeUtils
import "../../shell/config/ConfigLoader.js" as ConfigLoader
import "../../shell/modules/island/tasks/TaskModelBuilder.js" as TaskModelBuilder
import "../../shell/modules/island/agents/AgentKeyRouter.js" as AgentKeyRouter
import "../../shell/modules/island/tasks/MonitorHistory.js" as MonitorHistory
import "../../shell/utils/OverviewLogic.js" as OverviewLogic
import "../../shell/utils/Formatters.js" as Formatters
import "../../shell/modules/capture/AnnotateDraw.js" as AnnotateDraw
import "suite.js" as Suite

// Headless Qt 6 V4 JS unit test runner:
//   QT_QPA_PLATFORM=offscreen qml6 tests/js/run_qml.qml
QtObject {
    Component.onCompleted: {
        var res = Suite.runAll({
            MathEval: MathEval,
            CalendarLogic: CalendarLogic,
            AgentMarkdownHtml: AgentMarkdownHtml,
            AgentThemeUtils: AgentThemeUtils,
            ConfigLoader: ConfigLoader,
            TaskModelBuilder: TaskModelBuilder,
            AgentKeyRouter: AgentKeyRouter,
            MonitorHistory: MonitorHistory,
            OverviewLogic: OverviewLogic,
            Formatters: Formatters,
            AnnotateDraw: AnnotateDraw
        });
        for (var i = 0; i < res.failures.length; i++) {
            console.error(res.failures[i]);
        }
        console.log("JS unit tests (Qt 6 V4): " + res.passed + " passed, " + res.failed + " failed");
        Qt.exit(res.failed > 0 ? 1 : 0);
    }
}
