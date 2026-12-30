import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import Quickshell.Services.Pam

// Ultra-minimal NOVA Safe-Mode Lock Screen fallback.
// Zero local imports, zero hex colors, zero images, zero shaders, zero animations.
// Engaged instantly by scripts/nova-lock if the primary lock_entry.qml crashes.
ShellRoot {
    id: root

    readonly property bool testMode: Quickshell.env("NOVA_LOCK_TEST_MODE") === "1"
    readonly property string currentUser: String(Quickshell.env("USER") || "").trim()

    property bool authenticating: false
    property bool unlocking: false
    property string passwordText: ""
    property string _pendingPassword: ""
    property string statusMessage: ""
    property string _pamNotice: ""
    property int failedAttempts: 0

    function submitPassword() {
        if (root.authenticating || root.unlocking) return;
        if (root.passwordText.length === 0) {
            root.statusMessage = "Enter password";
            return;
        }
        if (!root.currentUser) {
            root.passwordText = "";
            root.statusMessage = "No active user found";
            return;
        }
        root._pendingPassword = root.passwordText;
        root.passwordText = "";
        root.statusMessage = "Checking...";
        root._pamNotice = "";
        root.authenticating = true;
        pamTimeoutTimer.restart();
        if (!pam.start()) {
            pamTimeoutTimer.stop();
            root._pendingPassword = "";
            root.authenticating = false;
            root.statusMessage = "Could not start authentication";
        }
    }

    function finishUnlock() {
        if (root.unlocking) return;
        root.unlocking = true;
        root.passwordText = "";
        root._pendingPassword = "";
        root._pamNotice = "";
        root.statusMessage = "Unlocked";
        sessionLock.locked = false;
        console.log("[NOVA-LOCK-FALLBACK] UNLOCKED_CLEANLY");
        exitFlushTimer.restart();
    }

    Timer {
        id: exitFlushTimer
        interval: 60
        repeat: false
        onTriggered: Qt.exit(0)
    }

    Timer {
        id: pamTimeoutTimer
        interval: 12000
        repeat: false
        onTriggered: {
            pam.abort();
            root._pendingPassword = "";
            root.passwordText = "";
            root.authenticating = false;
            root.statusMessage = "Authentication timed out";
        }
    }

    PamContext {
        id: pam
        configDirectory: "/etc/pam.d"
        config: "login"
        user: root.currentUser

        onPamMessage: {
            if (pam.responseRequired) {
                const pwd = root._pendingPassword;
                root._pendingPassword = "";
                pam.respond(pwd);
            } else {
                const msg = String(pam.message || "").trim();
                if (msg.length > 0) {
                    root._pamNotice = root._pamNotice.length > 0 ? (root._pamNotice + " " + msg) : msg;
                    root.statusMessage = root._pamNotice;
                }
            }
        }

        onCompleted: result => {
            pamTimeoutTimer.stop();
            root._pendingPassword = "";
            root.authenticating = false;
            if (result === PamResult.Success) {
                root.failedAttempts = 0;
                root.finishUnlock();
            } else if (result === PamResult.MaxTries) {
                root.failedAttempts += 1;
                root.statusMessage = root._pamNotice.length > 0 ? root._pamNotice : "Too many attempts — try again";
            } else {
                root.failedAttempts += 1;
                root.statusMessage = root._pamNotice.length > 0 ? root._pamNotice : "Incorrect password";
            }
        }

        onError: _err => {
            pamTimeoutTimer.stop();
            root._pendingPassword = "";
            root.passwordText = "";
            root.authenticating = false;
            root.statusMessage = "Authentication error";
        }
    }

    WlSessionLock {
        id: sessionLock
        locked: true

        WlSessionLockSurface {
            color: "black"

            Item {
                anchors.fill: parent

                Column {
                    anchors.centerIn: parent
                    spacing: 12
                    width: 360

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "NOVA Safe Mode Lock"
                        color: "white"
                        font.pixelSize: 22
                        font.weight: Font.DemiBold
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: "Primary lock failed — error logged to ~/.local/share/nova/logs/errors.jsonl"
                        color: "silver"
                        font.pixelSize: 12
                    }

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 280
                        height: 40
                        radius: 20
                        color: "dimgray"

                        TextInput {
                            id: pwdInput
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            verticalAlignment: TextInput.AlignVCenter
                            horizontalAlignment: TextInput.AlignHCenter
                            echoMode: TextInput.Password
                            color: "white"
                            font.pixelSize: 14
                            focus: true
                            enabled: !root.authenticating && !root.unlocking

                            onTextChanged: {
                                if (root.passwordText !== text) {
                                    root.passwordText = text;
                                }
                            }
                            Keys.onReturnPressed: root.submitPassword()
                            Keys.onEnterPressed: root.submitPassword()
                            Keys.onEscapePressed: {
                                text = "";
                                root.passwordText = "";
                                root.statusMessage = "";
                            }
                        }
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        height: 20
                        text: root.statusMessage
                        color: root.unlocking ? "mediumseagreen" : "firebrick"
                        font.pixelSize: 12
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "lock"

        function debug_state(): string {
            return JSON.stringify({
                mode: "fallback",
                locked: !!sessionLock.locked && !root.unlocking,
                unlocking: !!root.unlocking,
                secure: !!sessionLock.secure,
                authenticating: !!root.authenticating,
                failedAttempts: Number(root.failedAttempts || 0),
                currentUser: root.currentUser,
                hasStatusMessage: root.statusMessage.length > 0
            });
        }

        function test_type(text: string): string {
            if (!root.testMode) return "disabled";
            root.passwordText = String(text || "");
            return "ok";
        }

        function test_submit(): string {
            if (!root.testMode) return "disabled";
            root.submitPassword();
            return "ok";
        }

        function test_unlock(): string {
            if (!root.testMode) return "disabled";
            root.finishUnlock();
            return "ok";
        }
    }
}
