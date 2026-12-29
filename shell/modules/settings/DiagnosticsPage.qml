import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// Diagnostics page (Phase C): live service RAM/status, PipeWire health, logs, restarts & report export.
Flickable {
    id: page

    contentWidth: width
    contentHeight: col.implicitHeight + 48
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    signal navigateRequested(string pageId, string subId)

    property string logTab: "daemon"
    property string toastText: ""
    property bool toastError: false

    readonly property var dDaemon: (SettingsDiagService.diag && SettingsDiagService.diag.daemon) ? SettingsDiagService.diag.daemon : ({})
    readonly property var dQs: (SettingsDiagService.diag && SettingsDiagService.diag.quickshell) ? SettingsDiagService.diag.quickshell : ({})
    readonly property var dWake: (SettingsDiagService.diag && SettingsDiagService.diag.wakeword) ? SettingsDiagService.diag.wakeword : ({})
    readonly property var dPw: (SettingsDiagService.diag && SettingsDiagService.diag.pipewire) ? SettingsDiagService.diag.pipewire : ({})

    function _list(v) {
        return (v && typeof v.length === "number") ? v : [];
    }

    readonly property string activeLogText: {
        const src = page.logTab === "qs"
            ? page._list(SettingsDiagService.diag ? SettingsDiagService.diag.qsLogs : [])
            : page._list(SettingsDiagService.diag ? SettingsDiagService.diag.daemonLogs : []);
        return src.length > 0 ? src.join("\n") : (SettingsDiagService.diagLoading ? "Loading logs…" : "No log lines available.");
    }

    Timer {
        id: toastTimer
        interval: 2800
        onTriggered: page.toastText = ""
    }

    function showToast(msg, isErr) {
        page.toastText = String(msg || "");
        page.toastError = !!isErr;
        if (page.toastText.length > 0) toastTimer.restart();
    }

    Connections {
        target: SettingsDiagService
        function onActionToast(ok, msg) {
            page.showToast(msg, !ok);
        }
    }

    Component.onCompleted: SettingsDiagService.refreshDiagnostics()

    ColumnLayout {
        id: col
        width: Math.max(320, page.width - 64)
        x: 32
        y: 24
        spacing: 24

        // Toast banner
        Rectangle {
            visible: page.toastText.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: 38
            radius: 10
            color: page.toastError ? Theme.surfaceErrorBg : Theme.alpha(Theme.textPrimary, 0.09)

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                spacing: 8

                Text {
                    text: page.toastError ? "󰅙" : "󰄬"
                    color: page.toastError ? Theme.red : Theme.textPrimary
                    font.family: Theme.fontIcon
                    font.pixelSize: 14
                }

                Text {
                    Layout.fillWidth: true
                    text: page.toastText
                    color: page.toastError ? Theme.red : Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                }
            }
        }

        // Group 1: Services & Runtime
        SettingsGroup {
            title: "Services & Runtime"
            subtitle: "Live memory, service health, and PipeWire audio engine status."

            headerRight: [
                SettingsButton {
                    icon: "󰑓"
                    variant: "ghost"
                    compact: true
                    enabled: !SettingsDiagService.diagLoading
                    onClicked: SettingsDiagService.refreshDiagnostics()
                },
                SettingsButton {
                    text: "Export Report"
                    variant: "primary"
                    compact: true
                    onClicked: SettingsDiagService.exportReport()
                }
            ]

            // nova-daemon
            SettingsRow {
                showDivider: false
                icon: "󰒋"
                iconColor: page.dDaemon.active ? Theme.green : Theme.red
                title: "nova-daemon"
                subtitle: page.dDaemon.active
                    ? ("PID " + (page.dDaemon.pid || "?") + " · " + (page.dDaemon.rssMb || 0) + " MB RAM · Port 47920")
                    : "Service is stopped"

                Row {
                    spacing: 8
                    Layout.alignment: Qt.AlignVCenter

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        implicitWidth: dStTxt.implicitWidth + 14
                        implicitHeight: 22
                        radius: 11
                        color: page.dDaemon.active ? Theme.alpha(Theme.green, 0.16) : Theme.alpha(Theme.red, 0.16)

                        Text {
                            id: dStTxt
                            anchors.centerIn: parent
                            text: page.dDaemon.active ? "Running" : "Stopped"
                            color: page.dDaemon.active ? Theme.green : Theme.red
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }
                    }

                    SettingsButton {
                        text: "Restart"
                        variant: "subtle"
                        compact: true
                        onClicked: SettingsDiagService.restartDaemon()
                    }
                }
            }

            // Quickshell
            SettingsRow {
                icon: "󰨇"
                iconColor: page.dQs.active ? Theme.green : Theme.textSubtext0
                title: "Quickshell (NOVA UI)"
                subtitle: page.dQs.active
                    ? ("PID " + (page.dQs.pid || "?") + " · " + (page.dQs.rssMb || 0) + " MB RAM")
                    : "Running externally or PID unavailable"

                Row {
                    spacing: 8
                    Layout.alignment: Qt.AlignVCenter

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        implicitWidth: qStTxt.implicitWidth + 14
                        implicitHeight: 22
                        radius: 11
                        color: Theme.alpha(Theme.green, 0.16)

                        Text {
                            id: qStTxt
                            anchors.centerIn: parent
                            text: "Running"
                            color: Theme.green
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }
                    }

                    SettingsButton {
                        text: "Restart"
                        variant: "subtle"
                        compact: true
                        onClicked: SettingsDiagService.restartQuickshell()
                    }
                }
            }

            // Offline Wake Word
            SettingsRow {
                icon: "󰍬"
                iconColor: (page.dWake.active || VoiceService.wakeWordEnabled) ? Theme.green : Theme.textSubtext0
                title: "Offline Wake Word"
                subtitle: page.dWake.active
                    ? ("PID " + (page.dWake.pid || "?") + " · " + (page.dWake.rssMb || 0) + " MB RAM")
                    : "Not running (zero mic & CPU usage)"

                Rectangle {
                    implicitWidth: wStTxt.implicitWidth + 14
                    implicitHeight: 22
                    radius: 11
                    color: page.dWake.active ? Theme.alpha(Theme.green, 0.16) : Theme.alpha(Theme.textPrimary, 0.07)

                    Text {
                        id: wStTxt
                        anchors.centerIn: parent
                        text: page.dWake.active ? "Listening" : "Off"
                        color: page.dWake.active ? Theme.green : Theme.textFeedMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }
                }
            }

            // PipeWire Audio Engine
            SettingsRow {
                readonly property int xruns: Number(page.dPw.xruns || 0)
                icon: "󰕾"
                iconColor: xruns === 0 ? Theme.green : (xruns < 10 ? Theme.peach : Theme.red)
                title: "PipeWire Audio Engine"
                subtitle: {
                    const srv = String(page.dPw.server || "PipeWire");
                    const spec = page.dPw.spec ? (" · " + page.dPw.spec) : "";
                    const q = page.dPw.quantum ? (" · quantum " + page.dPw.quantum) : "";
                    return srv + spec + q;
                }

                Rectangle {
                    readonly property int xruns: Number(page.dPw.xruns || 0)
                    implicitWidth: pwStTxt.implicitWidth + 14
                    implicitHeight: 22
                    radius: 11
                    color: xruns === 0
                        ? Theme.alpha(Theme.green, 0.16)
                        : (xruns < 10 ? Theme.alpha(Theme.peach, 0.18) : Theme.alpha(Theme.red, 0.16))

                    Text {
                        id: pwStTxt
                        anchors.centerIn: parent
                        text: parent.xruns + (parent.xruns === 1 ? " xrun" : " xruns")
                        color: parent.xruns === 0 ? Theme.green : (parent.xruns < 10 ? Theme.peach : Theme.red)
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }
                }
            }
        }

        // Group 2: Service Logs
        SettingsGroup {
            title: "Service Logs"
            subtitle: "Last 30 lines from the selected component."

            headerRight: [
                SettingsSegmented {
                    compact: true
                    currentValue: page.logTab
                    model: [
                        { id: "daemon", label: "nova-daemon" },
                        { id: "qs",     label: "Quickshell" }
                    ]
                    onSelected: id => page.logTab = id
                },
                SettingsButton {
                    icon: "󰆏"
                    variant: "ghost"
                    compact: true
                    onClicked: SettingsDiagService.copyText(page.activeLogText)
                }
            ]

            Item {
                Layout.fillWidth: true
                implicitHeight: logTxt.implicitHeight + 28

                Text {
                    id: logTxt
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    anchors.topMargin: 14
                    text: page.activeLogText
                    color: Theme.textSubtext0
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    wrapMode: Text.WrapAnywhere
                    lineHeight: 1.35
                }
            }
        }

        // Related Settings
        SettingsGroup {
            title: "Related Settings"

            SettingsNavRow {
                showDivider: false
                icon: "󰒓"
                title: "System & Hardware"
                subtitle: "Monitors, audio routing, network, Bluetooth, and power"
                onClicked: page.navigateRequested("system", "")
            }

            SettingsNavRow {
                icon: "󰌆"
                title: "API & Providers"
                subtitle: "Gemini failover pool and optional chat provider keys"
                onClicked: page.navigateRequested("api", "")
            }
        }
    }

    SettingsScrollBar { flickable: page }
}
