import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"
import "system"

// Modular Bento System Control Center (988x370 — balanced 316 | 316 | 316):
// Left (316):   CalendarCard (Today/Week Timeline <-> Month Grid <-> Repeat/Special Manager)
// Center (316): QuickControlsColumn (2x2 Selectors · Sliders + Wave Battery · 4x2 Toggles)
// Right (316):  RightAdaptivePanel (Notifications <-> lazy Wi-Fi/BT/Sound/Display) · MediaPlayerCard
Item {
    id: root

    readonly property int preferredWidth: 988
    readonly property int preferredHeight: 370
    property var panelWindow: null

    function handleEscape() {
        if (calendarCard.handleEscape()) return true;
        if (rightPanel.handleEscape()) return true;
        return false;
    }

    function refreshNow(preserveCal) {
        PowerDisplayService.refreshBrightness();
        PowerDisplayService.refreshNightLight();
        PowerDisplayService.refreshChargeLimit();
        PowerDisplayService.refreshAutoRotate();
        AudioService.refreshAudioSinks();
        PowerDisplayService.refreshDisplays();
        CalendarService.refreshCalendar();
        if (!preserveCal && IslandState.calendarCommand === null) {
            calendarCard.refresh();
        }
    }

    Component.onCompleted: {
        refreshNow(IslandState.calendarCommand !== null);
        if (IslandState.systemPanelTarget.length > 0) {
            rightPanel.setPanel(IslandState.systemPanelTarget);
        } else {
            rightPanel.resetPanel();
        }
        if (IslandState.calendarCommand) {
            Qt.callLater(() => calendarCard.applyExternalCommand(IslandState.calendarCommand));
        }
    }

    Connections {
        target: IslandState
        function onOpenSerialChanged() {
            if (IslandState.activeTab === "system") {
                const hasCalCmd = IslandState.calendarCommand !== null;
                root.refreshNow(hasCalCmd);
                if (hasCalCmd) {
                    Qt.callLater(() => calendarCard.applyExternalCommand(IslandState.calendarCommand));
                }
                Qt.callLater(() => calendarCard.ensureNavFocus());
                mediaCard.snapLyricsToCurrent();
            }
            if (IslandState.activeTab === "system" && IslandState.systemPanelTarget.length > 0) {
                rightPanel.setPanel(IslandState.systemPanelTarget);
            } else {
                rightPanel.resetPanel();
            }
        }
        function onSystemPanelCommandSerialChanged() {
            rightPanel.setPanel(IslandState.systemPanelTarget);
        }
        function onActiveTabChanged() {
            if (IslandState.activeTab !== "system") {
                rightPanel.resetPanel();
            } else if (IslandState.open) {
                mediaCard.snapLyricsToCurrent();
            }
        }
        function onOpenChanged() {
            if (IslandState.open) {
                if (IslandState.activeTab === "system") {
                    mediaCard.snapLyricsToCurrent();
                }
            } else {
                calendarCard.clearHoverFocus();
                rightPanel.resetPanel();
            }
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.topMargin: 8
        anchors.bottomMargin: 12
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        spacing: 8

        CalendarCard {
            id: calendarCard
            externalInputFocused: rightPanel.passwordInputFocused
        }

        QuickControlsColumn {
            rightPanelMode: rightPanel.rightPanelMode
            onToggleOverlay: mode => rightPanel.togglePanel(mode)
            onWifiRadioToggled: willEnable => {
                if (!willEnable) {
                    rightPanel.setPanel(rightPanel.rightPanelMode === "wifi" ? "wifi" : "");
                    NetworkService.setWifiScanning(false);
                } else if (rightPanel.rightPanelMode === "wifi") {
                    NetworkService.setWifiScanning(true);
                }
            }
            onBtRadioToggled: willEnable => {
                if (!willEnable) rightPanel.stopBtScanTimeout();
            }
        }

        ColumnLayout {
            id: rightCol
            Layout.minimumWidth: 316
            Layout.preferredWidth: 316
            Layout.maximumWidth: 316
            Layout.fillHeight: true
            spacing: Theme.spaceSm

            RightAdaptivePanel {
                id: rightPanel
            }

            MediaPlayerCard {
                id: mediaCard
                targetHeight: rightPanel.targetMediaHeight
            }
        }
    }
}
