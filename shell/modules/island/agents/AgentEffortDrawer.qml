import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Standalone inline /effort drawer wrapping the Hero AgentEffortBar with clamped keyboard nav.
Item {
    id: effortDrawer

    required property var controller
    readonly property var activeModelObj: NovaDaemon.activeModelObject()
    readonly property var efforts: {
        if (effortDrawer.activeModelObj) {
            const list = NovaDaemon.asList(effortDrawer.activeModelObj.supportedEfforts);
            if (list.length > 0) return list;
        }
        return ["low", "medium", "high", "xhigh"];
    }
    readonly property string currentEffort: NovaDaemon.selectedEffort || "medium"

    implicitHeight: 124

    function focusModal() {
        effortKeyHost.forceActiveFocus();
    }

    function applyEffortIdx(idx) {
        if (effortDrawer.efforts.length === 0) return;
        const clamped = Math.max(0, Math.min(effortDrawer.efforts.length - 1, idx));
        const val = String(effortDrawer.efforts[clamped]);
        NovaDaemon.setEffort(val);
        effortDrawer.controller.showCliToast("Effort: " + U.effortLabel(val));
    }

    FocusScope {
        id: effortKeyHost
        width: 0
        height: 0
        focus: true

        Keys.onPressed: event => {
            if ((event.modifiers & Qt.AltModifier) && !(event.modifiers & Qt.ControlModifier)) {
                const num = event.key - Qt.Key_1;
                if (num >= 0 && num < 8 && typeof IslandState !== "undefined") {
                    IslandState.selectTabIndex(num);
                    event.accepted = true;
                    return;
                }
            }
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
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Escape) {
                effortDrawer.controller.closePopover();
                event.accepted = true;
                return;
            }
            if (U.isNavKey(event.key)) event.accepted = true;
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.topMargin: 8
        anchors.bottomMargin: 8
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        spacing: 6

        RowLayout {
            Layout.fillWidth: true
            Text {
                text: "Reasoning Effort"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.weight: Font.DemiBold
            }
            Item { Layout.fillWidth: true }
            Text {
                text: "←→ / 1-4 stage · ↵ apply · Esc"
                color: Theme.textDim
                font.family: Theme.fontIcon
                font.pixelSize: 9
            }
        }

        AgentEffortBar {
            Layout.fillWidth: true
            efforts: effortDrawer.efforts
            currentEffort: effortDrawer.currentEffort
            activeVisible: effortDrawer.visible
            onEffortPicked: eff => {
                NovaDaemon.setEffort(eff);
                effortDrawer.controller.showCliToast("Effort: " + U.effortLabel(eff));
                effortKeyHost.forceActiveFocus();
            }
        }
    }
}
