import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../components"
import "../../../services"
import "AgentThemeUtils.js" as U

// Inline /effort drawer built on DrawerShell wrapping AgentEffortGauge (hero variant).
DrawerShell {
    id: effortDrawer

    required property var controller
    readonly property var activeModelObj: AgentService.activeModelObject()
    readonly property var efforts: {
        if (effortDrawer.activeModelObj) {
            const list = AgentService.asList(effortDrawer.activeModelObj.supportedEfforts);
            if (list.length > 0) return list;
        }
        return ["low", "medium", "high", "xhigh"];
    }
    readonly property string currentEffort: AgentService.selectedEffort || "medium"

    title: "Reasoning Effort"
    hintText: "←→ / 1-4 stage · ↵ apply · Esc"
    implicitHeight: 124

    function focusModal() {
        effortDrawer.focusDrawer();
    }

    function applyEffortIdx(idx) {
        if (effortDrawer.efforts.length === 0) return;
        const clamped = Math.max(0, Math.min(effortDrawer.efforts.length - 1, idx));
        const val = String(effortDrawer.efforts[clamped]);
        AgentService.setEffort(val);
        effortDrawer.controller.showCliToast("Effort: " + U.effortLabel(val));
    }

    onCloseRequested: effortDrawer.controller.closePopover()
    onTabSwitchRequested: index => {
        if (typeof IslandState !== "undefined") IslandState.selectTabIndex(index);
    }
    onKeyPressed: event => {
        if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
            const curIdx = Math.max(0, effortDrawer.efforts.indexOf(effortDrawer.currentEffort));
            const nextIdx = Math.max(0, Math.min(effortDrawer.efforts.length - 1, curIdx + (event.key === Qt.Key_Right ? 1 : -1)));
            if (nextIdx !== curIdx) effortDrawer.applyEffortIdx(nextIdx);
            event.accepted = true;
            return;
        }
        if (event.key >= Qt.Key_1 && event.key <= Qt.Key_4 && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier))) {
            const target = event.key - Qt.Key_1;
            if (target < effortDrawer.efforts.length) effortDrawer.applyEffortIdx(target);
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            effortDrawer.controller.closePopover();
            event.accepted = true;
            return;
        }
        if (U.isNavKey(event.key)) event.accepted = true;
    }

    AgentEffortGauge {
        Layout.fillWidth: true
        variant: "hero"
        efforts: effortDrawer.efforts
        currentEffort: effortDrawer.currentEffort
        activeVisible: effortDrawer.visible
        onEffortPicked: eff => {
            AgentService.setEffort(eff);
            effortDrawer.controller.showCliToast("Effort: " + U.effortLabel(eff));
            effortDrawer.focusDrawer();
        }
    }
}
