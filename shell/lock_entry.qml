//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "./services"
import "./modules/lock"

// Isolated standalone NOVA Lock Screen entry point (supervised by scripts/nova-lock).
// Runs in its own Quickshell process so a crash in the main shell can never drop
// ext-session-lock-v1, and a crash here triggers instant lock_fallback.qml takeover.
ShellRoot {
    id: root

    readonly property bool testMode: Quickshell.env("NOVA_LOCK_TEST_MODE") === "1"
    readonly property bool standbyMode: Quickshell.env("NOVA_LOCK_STANDBY") === "1"
    property bool _readyLogged: false

    // Pre-decodes active wallpaper at shared 480x270 sourceSize into QQuickPixmapCache for instant Frame-0 lock
    property Image wallpaperPreloader: Image {
        source: WallpaperService.effectiveUrl
        sourceSize: Qt.size(480, 270)
        asynchronous: true
        cache: true
    }

    Timer {
        id: forceFaultTimer
        interval: 20
        repeat: false
        onTriggered: {
            console.warn("[NOVA-LOCK] Injected fault for fallback test");
            Qt.exit(42);
        }
    }

    Timer {
        id: exitFlushTimer
        interval: 60
        repeat: false
        onTriggered: Qt.exit(0)
    }

    LockScreenHost {
        id: lockHost
        onUnlockedCleanly: {
            console.log("[NOVA-LOCK] UNLOCKED_CLEANLY");
            root._readyLogged = false;
            if (!root.standbyMode) {
                exitFlushTimer.restart();
            }
        }
    }

    Connections {
        target: LockService
        function onSecureChanged() {
            if (LockService.secure && !root._readyLogged) {
                root._readyLogged = true;
                console.log("[NOVA-LOCK] READY");
            }
        }
    }

    Component.onCompleted: {
        if (Quickshell.env("NOVA_LOCK_FORCE_HANG") === "1") {
            return;
        }
        if (Quickshell.env("NOVA_LOCK_FORCE_FAULT") === "1") {
            forceFaultTimer.start();
            return;
        }
        if (root.standbyMode) {
            console.log("[NOVA-LOCK] STANDBY_READY");
            return;
        }
        LockService.lock();
    }

    IpcHandler {
        target: "lock"

        function ping(): string {
            return "pong";
        }

        function trigger(wallPath: string, fitMode: string, solidBlack: string): string {
            const sb = String(solidBlack || "").trim();
            const wp = String(wallPath || "").trim();
            const fm = String(fitMode || "").trim();
            if (sb === "1") {
                WallpaperService.solidBlack = true;
            } else if (wp.length > 0) {
                WallpaperService.solidBlack = false;
                WallpaperService.wallpaperPath = wp;
            }
            if (fm === "cover" || fm === "contain" || fm === "fill") {
                WallpaperService.fitMode = fm;
            }
            LockService.lock();
            return "locked";
        }

        function focus(): string {
            LockService.focusPasswordRequested();
            return "focused";
        }

        function debug_state(): string {
            return JSON.stringify(LockService.debugState());
        }

        function test_type(text: string): string {
            if (!root.testMode) return "disabled";
            LockService.passwordText = String(text || "");
            return "ok";
        }

        function test_submit(): string {
            if (!root.testMode) return "disabled";
            LockService.submitPassword();
            return "ok";
        }

        function test_clear(): string {
            if (!root.testMode) return "disabled";
            LockService.clearInput();
            return "ok";
        }

        function test_unlock(): string {
            if (!root.testMode) return "disabled";
            LockService.testTriggerUnlock();
            return "ok";
        }

        function test_auth_fail(): string {
            if (!root.testMode) return "disabled";
            LockService.testSimulateAuthFail();
            return "ok";
        }
    }
}
