import QtQuick
import Quickshell
import "."

// Cross-service orchestrator: connects pure hardware/daemon signals to UI state
// (IslandState, NotifService, ChatService, desktop notifications) so individual services stay decoupled.
QtObject {
    id: root

    function _syncFullscreen(fs) {
        IslandState.fullscreenSuppressed = fs;
        NotifService.fullscreenSuppressed = fs;
        if (fs) {
            IslandState.clearTransient();
            NotifService.dismissToast();
            NetworkService.setWifiScanning(false);
            BluetoothService.setBtDiscovering(false);
            if (IslandState.open) IslandState.close();
        }
    }

    function _syncUsageWarm() {
        AgyAuthUsageService.warmActive = IslandState.open
            && IslandState.activeTab === "agents"
            && !DesktopService.fullscreenActive;
    }

    function _sendDesktopNotif(appName, iconName, title, body) {
        DaemonClient.apiRequest("POST", "/api/system/notify", {
            appName: String(appName || "NOVA"),
            icon: String(iconName || ""),
            summary: String(title || ""),
            body: String(body || "")
        }, null, null);
    }

    Component.onCompleted: {
        // Touch daemon-backed singletons so they subscribe before the first NDJSON snapshot arrives
        void CalendarService.calendarItems;
        void ChatService.chatThreads;
        void VoiceService.voiceState;
        void AgyAuthUsageService.agyAccountEmail;
        void MissionControlService.sessions;
        void AgentService.selectedModelId;
        _syncFullscreen(DesktopService.fullscreenActive);
        _syncUsageWarm();
    }

    property Connections desktopConn: Connections {
        target: DesktopService
        function onFullscreenChanged(active) {
            root._syncFullscreen(active);
            root._syncUsageWarm();
        }
        function onKeyboardLayoutOsdRequested() {
            IslandState.showTransient("layout", 1250);
        }
    }

    property Connections audioConn: Connections {
        target: AudioService
        function onVolumeOsdRequested() {
            IslandState.showTransient("volume", 1350);
        }
    }

    property Connections powerDisplayConn: Connections {
        target: PowerDisplayService
        function onBrightnessOsdRequested() {
            IslandState.showTransient("brightness", 1350);
        }
    }

    property Connections networkConn: Connections {
        target: NetworkService
        function onConnectivityNotify(appName, iconName, title, body) {
            root._sendDesktopNotif(appName, iconName, title, body);
        }
    }

    property Connections bluetoothConn: Connections {
        target: BluetoothService
        function onConnectivityNotify(appName, iconName, title, body) {
            root._sendDesktopNotif(appName, iconName, title, body);
        }
    }

    property Connections missionControlConn: Connections {
        target: MissionControlService
        function onSessionCountDropped() {
            AgyAuthUsageService.schedulePostTurnRefresh();
        }
    }

    property Connections agyAuthConn: Connections {
        target: AgyAuthUsageService
        function onLoginStarted() {
            if (IslandState.open) {
                AgyAuthUsageService.markReopenAfterLogin();
                IslandState.close();
            }
        }
        function onLoginFlowFinished(reopen) {
            if (reopen) {
                IslandState.openMode("agents");
                IslandState.initialQuery = "agent:usage";
            }
        }
    }

    property Connections voiceConn: Connections {
        target: VoiceService
        function onVoiceTranscriptReady(text) {
            ChatService.chatError = "";
            if (!IslandState.open || IslandState.activeTab !== "chat") {
                IslandState.openMode("chat");
            }
        }
        function onVoiceNoteReady(label, body, transcript) {
            ChatService.appendSystemNoteToChat(label, body, transcript);
            ChatService.chatError = "";
        }
        function onVoiceError(message) {
            ChatService.chatError = message;
        }
        function onLiveThreadCreateRequested(title, modeId, modelName) {
            const tid = ChatService.createLiveThread(title, modeId, modelName);
            VoiceService.setLiveThreadId(tid);
        }
        function onLiveTurnMessageReady(threadId, role, text, modelName) {
            ChatService.appendLiveTurnMessage(threadId, role, text, modelName);
        }
    }

    property Timer notchFollowTimer: Timer {
        interval: 140
        repeat: false
        onTriggered: {
            VoiceService.reportNotchContext(
                IslandState.open,
                IslandState.activeTab,
                IslandState.systemSubTab
            );
        }
    }

    property Connections islandConn: Connections {
        target: IslandState
        function onOpenChanged() {
            root._syncUsageWarm();
            if (VoiceService.voiceState === "live_talk") root.notchFollowTimer.restart();
        }
        function onActiveTabChanged() {
            root._syncUsageWarm();
            if (VoiceService.voiceState === "live_talk") root.notchFollowTimer.restart();
        }
        function onSystemSubTabChanged() {
            if (VoiceService.voiceState === "live_talk") root.notchFollowTimer.restart();
        }
    }
}
