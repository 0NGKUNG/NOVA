import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../components"
import "../../../services"
import "AgentThemeUtils.js" as U

// Unified inline /model drawer (ListView prevents overflow clipping, live-select green halo dot,
// single effort bar on active model, inline Orchestrator Planner -> Executor troughs).
DrawerShell {
    id: modelDrawer

    required property var controller
    readonly property var modelMenuEntries: AgentService.agyModels
    readonly property int selIdx: modelDrawer.controller.modelSelectedIndex
    readonly property int focusZone: modelDrawer.controller.modelFocusZone

    readonly property var orchModelObj: {
        for (let i = 0; i < modelDrawer.modelMenuEntries.length; i++) {
            const m = modelDrawer.modelMenuEntries[i];
            if (m && m.orchestrator) return m;
        }
        return null;
    }
    readonly property var orchCfg: modelDrawer.orchModelObj ? modelDrawer.orchModelObj.orchestrator : null
    readonly property var plannersList: modelDrawer.orchCfg ? AgentService.asList(modelDrawer.orchCfg.planners) : []
    readonly property var executorsList: modelDrawer.orchCfg ? AgentService.asList(modelDrawer.orchCfg.executors) : []

    readonly property var activePlannerParsed: U.parseRoleSlug(
        AgentService.selectedPlanner || (modelDrawer.orchCfg ? modelDrawer.orchCfg.defaultPlanner : ""),
        modelDrawer.plannersList
    )
    readonly property var activeExecutorParsed: U.parseRoleSlug(
        AgentService.selectedExecutor || (modelDrawer.orchCfg ? modelDrawer.orchCfg.defaultExecutor : ""),
        modelDrawer.executorsList
    )

    title: "Model"
    hintText: "↑↓ model · Tab slot · ↔ pick · 1-4 effort · ↵ · Esc"
    implicitHeight: Math.min(296, Math.max(120, 34 + modelDrawer.modelMenuEntries.length * 40))

    function focusModal() {
        modelDrawer.focusDrawer();
    }

    function ensureOrchSelected() {
        if (modelDrawer.orchModelObj && AgentService.selectedModelId !== modelDrawer.orchModelObj.id) {
            AgentService.selectModel(modelDrawer.orchModelObj.id);
        }
    }

    function idxOfRole(list, modelId) {
        for (let i = 0; i < list.length; i++) {
            if (list[i] && String(list[i].id || "") === modelId) return i;
        }
        return 0;
    }

    function stepRoleModel(role, delta, wrap) {
        modelDrawer.ensureOrchSelected();
        const list = role === "planner" ? modelDrawer.plannersList : modelDrawer.executorsList;
        if (list.length === 0) return;
        const parsed = role === "planner" ? modelDrawer.activePlannerParsed : modelDrawer.activeExecutorParsed;
        const curIdx = modelDrawer.idxOfRole(list, parsed.modelId);
        const nextIdx = wrap
            ? (curIdx + delta + list.length) % list.length
            : Math.max(0, Math.min(list.length - 1, curIdx + delta));
        if (nextIdx === curIdx) return;
        const next = list[nextIdx];
        const kept = AgentService.savedRoleEffort(next);
        AgentService.setOrchestratorRole(role, next.id + (kept ? ("-" + kept) : ""));
    }

    function stepRoleEffort(role, delta, wrap) {
        modelDrawer.ensureOrchSelected();
        const parsed = role === "planner" ? modelDrawer.activePlannerParsed : modelDrawer.activeExecutorParsed;
        if (!parsed.roleObj) return;
        const effs = AgentService.asList(parsed.roleObj.supportedEfforts);
        if (effs.length === 0) return;
        const curIdx = Math.max(0, effs.indexOf(parsed.effort));
        const nextIdx = wrap
            ? (curIdx + delta + effs.length) % effs.length
            : Math.max(0, Math.min(effs.length - 1, curIdx + delta));
        if (nextIdx === curIdx) return;
        AgentService.setOrchestratorRole(role, parsed.roleObj.id + "-" + String(effs[nextIdx]));
    }

    onSelIdxChanged: {
        if (modelDrawer.selIdx >= 0 && modelDrawer.selIdx < modelList.count) {
            modelList.positionViewAtIndex(modelDrawer.selIdx, ListView.Contain);
        }
    }

    onCloseRequested: modelDrawer.controller.closePopover()
    onTabSwitchRequested: index => {
        if (typeof IslandState !== "undefined") IslandState.selectTabIndex(index);
    }
    onKeyPressed: event => modelDrawer.handleKey(event)

    function handleKey(event) {
        const entries = modelDrawer.modelMenuEntries;
        if (entries.length === 0) {
            if (U.isNavKey(event.key)) event.accepted = true;
            return;
        }
        const curIdx = Math.max(0, Math.min(entries.length - 1, modelDrawer.selIdx));
        const curModel = entries[curIdx];
        const isOrch = !!(curModel && curModel.orchestrator);

        if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
            const delta = event.key === Qt.Key_Down ? 1 : -1;
            const nextIdx = Math.max(0, Math.min(entries.length - 1, curIdx + delta));
            if (nextIdx !== curIdx) {
                modelDrawer.controller.modelSelectedIndex = nextIdx;
                AgentService.selectModel(entries[nextIdx].id);
                modelDrawer.controller.modelFocusZone = entries[nextIdx].orchestrator ? 1 : 0;
            }
            event.accepted = true;
            return;
        }

        if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
            if (isOrch) {
                const shift = (event.key === Qt.Key_Backtab) || !!(event.modifiers & Qt.ShiftModifier);
                const z = modelDrawer.focusZone >= 1 && modelDrawer.focusZone <= 4 ? modelDrawer.focusZone : 1;
                modelDrawer.controller.modelFocusZone = shift ? (z <= 1 ? 4 : z - 1) : (z >= 4 ? 1 : z + 1);
            }
            event.accepted = true;
            return;
        }

        if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
            const delta = event.key === Qt.Key_Right ? 1 : -1;
            if (isOrch) {
                const z = modelDrawer.focusZone;
                if (z === 1) modelDrawer.stepRoleModel("planner", delta, false);
                else if (z === 2) modelDrawer.stepRoleEffort("planner", delta, false);
                else if (z === 3) modelDrawer.stepRoleModel("executor", delta, false);
                else if (z === 4) modelDrawer.stepRoleEffort("executor", delta, false);
            } else if (curModel) {
                const effs = AgentService.asList(curModel.supportedEfforts);
                if (effs.length > 0) {
                    const activeEff = AgentService.selectedEffort || String(curModel.defaultEffort || effs[0]);
                    const eIdx = Math.max(0, effs.indexOf(activeEff));
                    const nextEIdx = Math.max(0, Math.min(effs.length - 1, eIdx + delta));
                    if (nextEIdx !== eIdx) {
                        AgentService.selectModel(curModel.id);
                        AgentService.setEffort(String(effs[nextEIdx]));
                    }
                }
            }
            event.accepted = true;
            return;
        }

        // Direct 1-4 effort jump
        if (event.key >= Qt.Key_1 && event.key <= Qt.Key_4 && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier))) {
            const targetIdx = event.key - Qt.Key_1;
            if (isOrch) {
                const isExec = modelDrawer.focusZone === 3 || modelDrawer.focusZone === 4;
                const role = isExec ? "executor" : "planner";
                const parsed = isExec ? modelDrawer.activeExecutorParsed : modelDrawer.activePlannerParsed;
                const effs = parsed.roleObj ? AgentService.asList(parsed.roleObj.supportedEfforts) : [];
                if (targetIdx < effs.length) {
                    modelDrawer.ensureOrchSelected();
                    AgentService.setOrchestratorRole(role, parsed.roleObj.id + "-" + String(effs[targetIdx]));
                }
            } else if (curModel) {
                const effs = AgentService.asList(curModel.supportedEfforts);
                if (targetIdx < effs.length) {
                    AgentService.selectModel(curModel.id);
                    AgentService.setEffort(String(effs[targetIdx]));
                }
            }
            event.accepted = true;
            return;
        }

        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (curModel) {
                AgentService.selectModel(curModel.id);
                modelDrawer.controller.showCliToast("Model: " + (curModel.name || curModel.id));
            }
            modelDrawer.controller.closePopover();
            event.accepted = true;
            return;
        }

        if (U.isNavKey(event.key)) event.accepted = true;
    }

    ListView {
        id: modelList
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        spacing: 2
        boundsBehavior: Flickable.StopAtBounds
        model: modelDrawer.modelMenuEntries

        delegate: Rectangle {
            id: mRow
            required property var modelData
            required property int index
            readonly property bool activeModel: AgentService.selectedModelId === mRow.modelData.id
            readonly property bool kbSelected: index === modelDrawer.selIdx
            readonly property var efforts: AgentService.asList(mRow.modelData.supportedEfforts)
            readonly property string curEff: mRow.activeModel
                ? (AgentService.selectedEffort || AgentService.effortForModel(mRow.modelData))
                : AgentService.effortForModel(mRow.modelData)

            width: modelList.width
            height: 34
            radius: 8
            color: mRow.kbSelected
                ? Theme.islandPill
                : (mMouse.containsMouse ? Theme.glassPillHover : "transparent")

            MouseArea {
                id: mMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    modelDrawer.controller.modelSelectedIndex = mRow.index;
                    AgentService.selectModel(mRow.modelData.id);
                    modelDrawer.controller.modelFocusZone = mRow.modelData.orchestrator ? 1 : 0;
                    if (!mRow.modelData.orchestrator) modelDrawer.controller.closePopover();
                    else modelDrawer.focusDrawer();
                }
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                spacing: 8

                Item {
                    Layout.preferredWidth: 14
                    Layout.fillHeight: true
                    Rectangle {
                        anchors.centerIn: parent
                        width: 12
                        height: 12
                        radius: 6
                        color: mRow.activeModel ? Theme.successTint : "transparent"
                        Rectangle {
                            anchors.centerIn: parent
                            width: 6
                            height: 6
                            radius: 3
                            color: mRow.activeModel ? Theme.green : "transparent"
                        }
                    }
                }

                Text {
                    Layout.preferredWidth: 148
                    text: String(mRow.modelData.name || mRow.modelData.id || "")
                    color: (mRow.kbSelected || mRow.activeModel) ? Theme.textPrimary : Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: (mRow.kbSelected || mRow.activeModel) ? Font.DemiBold : Font.Normal
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    text: U.modelHint(mRow.modelData)
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    elide: Text.ElideRight
                }

                AgentEffortGauge {
                    variant: "pill"
                    visible: mRow.kbSelected && mRow.efforts.length > 0
                    Layout.alignment: Qt.AlignVCenter
                    efforts: mRow.efforts
                    currentEffort: mRow.curEff
                    onEffortPicked: eff => {
                        modelDrawer.controller.modelFocusZone = 0;
                        modelDrawer.controller.modelSelectedIndex = mRow.index;
                        AgentService.selectModel(mRow.modelData.id);
                        AgentService.setEffort(eff);
                        modelDrawer.controller.showCliToast((mRow.modelData.name || mRow.modelData.id) + " · " + U.effortLabel(eff));
                        modelDrawer.focusDrawer();
                    }
                }

                RowLayout {
                    visible: mRow.kbSelected && !!mRow.modelData.orchestrator
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 6

                    AgentOrchRoleTrough {
                        roleLabel: U.shortRoleName(modelDrawer.activePlannerParsed.roleObj)
                        accentColor: Theme.accent
                        modelFocused: mRow.kbSelected && modelDrawer.focusZone === 1
                        effortFocused: mRow.kbSelected && modelDrawer.focusZone === 2
                        currentEffort: modelDrawer.activePlannerParsed.effort
                        segments: Math.max(3, (modelDrawer.activePlannerParsed.roleObj ? AgentService.asList(modelDrawer.activePlannerParsed.roleObj.supportedEfforts).length : 4))
                        onModelClicked: {
                            modelDrawer.controller.modelSelectedIndex = mRow.index;
                            modelDrawer.controller.modelFocusZone = 1;
                            modelDrawer.stepRoleModel("planner", 1, true);
                            modelDrawer.focusDrawer();
                        }
                        onEffortClicked: {
                            modelDrawer.controller.modelSelectedIndex = mRow.index;
                            modelDrawer.controller.modelFocusZone = 2;
                            modelDrawer.stepRoleEffort("planner", 1, true);
                            modelDrawer.focusDrawer();
                        }
                    }

                    Text {
                        text: "→"
                        color: Theme.textDim
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }

                    AgentOrchRoleTrough {
                        roleLabel: U.shortRoleName(modelDrawer.activeExecutorParsed.roleObj)
                        accentColor: Theme.cyan
                        modelFocused: mRow.kbSelected && modelDrawer.focusZone === 3
                        effortFocused: mRow.kbSelected && modelDrawer.focusZone === 4
                        currentEffort: modelDrawer.activeExecutorParsed.effort
                        segments: Math.max(3, (modelDrawer.activeExecutorParsed.roleObj ? AgentService.asList(modelDrawer.activeExecutorParsed.roleObj.supportedEfforts).length : 4))
                        onModelClicked: {
                            modelDrawer.controller.modelSelectedIndex = mRow.index;
                            modelDrawer.controller.modelFocusZone = 3;
                            modelDrawer.stepRoleModel("executor", 1, true);
                            modelDrawer.focusDrawer();
                        }
                        onEffortClicked: {
                            modelDrawer.controller.modelSelectedIndex = mRow.index;
                            modelDrawer.controller.modelFocusZone = 4;
                            modelDrawer.stepRoleEffort("executor", 1, true);
                            modelDrawer.focusDrawer();
                        }
                    }
                }
            }
        }
    }
}
