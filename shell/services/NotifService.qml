pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import "../config"

// Native Wayland Notification Server replacing swaync
// Emits non-focus-stealing live toasts for the folded NOVA Island pill.
Singleton {
    id: root

    property bool dnd: false
    property bool fullscreenSuppressed: false
    property var activeToast: null
    property bool toastHovered: false

    FileView {
        id: notifStateFile
        path: Config.dataDir + "/notif-state.json"
        preload: true
        atomicWrites: true
        printErrors: false
        onLoaded: {
            try {
                const parsed = JSON.parse(notifStateFile.text());
                if (parsed && typeof parsed.dnd === "boolean") {
                    root.dnd = parsed.dnd;
                }
            } catch (e) {
                // Ignore invalid JSON
            }
        }
    }

    function _saveNotifState() {
        notifStateFile.setText(JSON.stringify({ dnd: !!root.dnd }));
    }

    onFullscreenSuppressedChanged: {
        if (root.fullscreenSuppressed) {
            root.activeToast = null;
            toastTimer.stop();
        }
    }

    NotificationServer {
        id: server
        keepOnReload: true
        persistenceSupported: true
        bodySupported: true
        bodyMarkupSupported: false
        actionsSupported: true
        imageSupported: true

        onNotification: n => {
            if (!n) return;
            if (!n.transient) {
                n.tracked = true;
            }
            n.closed.connect(reason => {
                if (root.activeToast === n) {
                    root.activeToast = null;
                    toastTimer.stop();
                }
            });
            if (!root.dnd && !root.fullscreenSuppressed) {
                const keepCritical = root.activeToast
                    && root.activeToast.urgency === NotificationUrgency.Critical
                    && n.urgency !== NotificationUrgency.Critical;
                if (!keepCritical) {
                    root.activeToast = n;
                    toastTimer.interval = (n.urgency === NotificationUrgency.Critical) ? 8000 : 4500;
                    toastTimer.restart();
                }
            }
        }
    }

    readonly property var notifications: {
        const list = server.trackedNotifications.values;
        const out = [];
        for (let i = list.length - 1; i >= 0; i--) {
            if (list[i]) out.push(list[i]);
        }
        return out;
    }

    readonly property int count: notifications.length
    readonly property string notifIcon: dnd ? "󰂛" : (count > 0 ? "󰅸" : "󰂚")

    Timer {
        id: toastTimer
        interval: 4500
        onTriggered: {
            if (root.toastHovered) {
                toastTimer.restart();
            } else {
                root.activeToast = null;
            }
        }
    }

    function toggleDnd() {
        root.dnd = !root.dnd;
        root._saveNotifState();
        if (root.dnd) {
            root.activeToast = null;
            toastTimer.stop();
        }
    }

    function dismissToast() {
        root.activeToast = null;
        toastTimer.stop();
    }

    function dismiss(n) {
        if (!n) return;
        if (root.activeToast === n) {
            root.activeToast = null;
            toastTimer.stop();
        }
        n.dismiss();
    }

    function clearAll() {
        const copy = server.trackedNotifications.values.slice();
        root.activeToast = null;
        toastTimer.stop();
        for (let i = 0; i < copy.length; i++) {
            if (copy[i]) copy[i].dismiss();
        }
    }
}
