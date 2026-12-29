import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../config"
import "../../services"

// Lazy-loaded Wayland ext-session-lock-v1 host managing multi-monitor LockScreenSurface instances.
Item {
    id: host

    WlSessionLock {
        id: sessionLock
        locked: LockService.locked
        onSecureStateChanged: LockService.secure = sessionLock.secure

        WlSessionLockSurface {
            id: lockSurface
            color: Theme.wallpaperBlack

            LockScreenSurface {
                anchors.fill: parent
                surfaceScreen: lockSurface.screen
            }
        }
    }

    Connections {
        target: LockService
        function onLockedChanged() {
            if (LockService.locked) {
                sessionLock.locked = true;
            } else {
                sessionLock.unlock();
            }
        }
    }
}
