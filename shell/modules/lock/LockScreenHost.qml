import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../config"
import "../../services"

// Wayland ext-session-lock-v1 host managing multi-monitor LockScreenSurface instances.
// Tier 1 safety: loads LockScreenSurface through a Loader + timeout watchdog inside
// the SAME WlSessionLockSurface so any QML/UI failure swaps in 0 ms to a minimal
// built-in Safe-Mode UI without ever dropping the lock or triggering Hyprland's error page.
Item {
    id: host

    signal unlockedCleanly()

    WlSessionLock {
        id: sessionLock
        locked: false
        onSecureStateChanged: LockService.secure = sessionLock.secure

        WlSessionLockSurface {
            id: lockSurface
            color: LockService.inPlaceFallback ? Theme.wallpaperBlack : "transparent"

            Item {
                id: surfaceHost
                anchors.fill: parent

                Loader {
                    id: surfaceLoader
                    anchors.fill: parent
                    active: !LockService.inPlaceFallback
                    source: Quickshell.env("NOVA_LOCK_FORCE_UI_ERROR") === "1"
                        ? Qt.resolvedUrl("__nova_nonexistent_lock_surface__.qml")
                        : Qt.resolvedUrl("LockScreenSurface.qml")
                    onLoaded: {
                        if (item) item.surfaceScreen = lockSurface.screen;
                    }
                    onStatusChanged: {
                        if (status === Loader.Error) {
                            LockService.inPlaceFallback = true;
                            FaultGuard.reportFault(
                                "lock:surface",
                                "LockScreenSurface failed to load; switched to 0ms in-place Safe Mode",
                                "inplace_fallback"
                            );
                        }
                    }
                }

                Timer {
                    id: uiLoadWatchdog
                    interval: 1500
                    repeat: false
                    running: LockService.locked && !LockService.inPlaceFallback && surfaceLoader.status !== Loader.Ready
                    onTriggered: {
                        if (LockService.locked && !LockService.inPlaceFallback && surfaceLoader.status !== Loader.Ready) {
                            LockService.inPlaceFallback = true;
                            FaultGuard.reportFault(
                                "lock:surface",
                                "LockScreenSurface load timeout; switched to 0ms in-place Safe Mode",
                                "inplace_fallback"
                            );
                        }
                    }
                }

                // Zero-shader, borderless built-in Safe-Mode UI (keeps WlSessionLock alive)
                Column {
                    visible: LockService.inPlaceFallback
                    anchors.centerIn: parent
                    width: 340
                    spacing: 12

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "NOVA Safe Mode Lock"
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 22
                        font.weight: Font.DemiBold
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: "Lock UI failed — switched in-place (see errors.jsonl)"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 280
                        height: 40
                        radius: 20
                        color: Theme.surfaceCard

                        TextInput {
                            id: safePwdInput
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            verticalAlignment: TextInput.AlignVCenter
                            horizontalAlignment: TextInput.AlignHCenter
                            echoMode: TextInput.Password
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 14
                            focus: LockService.inPlaceFallback
                            enabled: !LockService.authenticating && !LockService.unlocking

                            onTextChanged: {
                                if (LockService.passwordText !== text) {
                                    LockService.passwordText = text;
                                }
                            }
                            Keys.onReturnPressed: LockService.submitPassword()
                            Keys.onEnterPressed: LockService.submitPassword()
                            Keys.onEscapePressed: {
                                text = "";
                                LockService.clearInput();
                            }
                        }
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        height: 20
                        text: LockService.statusMessage
                        color: LockService.unlocking ? Theme.green : Theme.red
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }
                }
            }
        }
    }

    Component.onCompleted: {
        if (LockService.locked) {
            sessionLock.locked = true;
        }
    }

    Connections {
        target: LockService
        function onLockedChanged() {
            if (LockService.locked) {
                sessionLock.locked = true;
            } else {
                sessionLock.locked = false;
                host.unlockedCleanly();
            }
        }
    }
}
