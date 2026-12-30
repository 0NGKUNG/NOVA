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
    property bool _panelOpenedByCmd: false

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
        if (!preserveCal && !IslandState.hasPendingCalendarCommand) {
            calendarCard.refresh();
        }
    }

    function consumePendingSystemPanel() {
        const target = String(IslandState.systemPanelTarget || "");
        IslandState.systemPanelTarget = "";
        if (target.length > 0) {
            root._panelOpenedByCmd = true;
            rightPanel.setPanel(target);
            return true;
        }
        return false;
    }

    Component.onCompleted: {
        if (IslandState.open && IslandState.activeTab === "system") {
            refreshNow(IslandState.hasPendingCalendarCommand);
            if (!root.consumePendingSystemPanel()) {
                rightPanel.resetPanel();
            }
            if (IslandState.hasPendingCalendarCommand) {
                Qt.callLater(() => calendarCard.drainExternalCommands());
            }
        }
    }

    Timer {
        id: deferredRefreshTimer
        interval: 220
        repeat: false
        onTriggered: {
            if (IslandState.open && IslandState.activeTab === "system") {
                root.refreshNow(false);
            }
        }
    }

    Connections {
        target: IslandState
        function onOpenSerialChanged() {
            if (IslandState.activeTab === "system") {
                const hasCalCmd = IslandState.hasPendingCalendarCommand;
                if (hasCalCmd) {
                    deferredRefreshTimer.stop();
                    root.refreshNow(true);
                    Qt.callLater(() => calendarCard.drainExternalCommands());
                } else {
                    deferredRefreshTimer.restart();
                }
                Qt.callLater(() => calendarCard.ensureNavFocus());
                mediaCard.snapLyricsToCurrent();
                if (!root.consumePendingSystemPanel() && !root._panelOpenedByCmd) {
                    rightPanel.resetPanel();
                }
                root._panelOpenedByCmd = false;
            } else {
                deferredRefreshTimer.stop();
                root._panelOpenedByCmd = false;
                rightPanel.resetPanel();
            }
        }
        function onSystemPanelCommandSerialChanged() {
            if (!root.consumePendingSystemPanel()) {
                root._panelOpenedByCmd = false;
                rightPanel.resetPanel();
            }
        }
        function onActiveTabChanged() {
            if (IslandState.activeTab !== "system") {
                root._panelOpenedByCmd = false;
                rightPanel.resetPanel();
            } else if (IslandState.open) {
                if (!IslandState.hasPendingCalendarCommand) calendarCard.refresh();
                mediaCard.snapLyricsToCurrent();
            }
        }
        function onOpenChanged() {
            if (IslandState.open) {
                if (IslandState.activeTab === "system") {
                    mediaCard.snapLyricsToCurrent();
                }
            } else {
                deferredRefreshTimer.stop();
                root._panelOpenedByCmd = false;
                IslandState.systemPanelTarget = "";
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
