pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "../config"
import "../utils/ThaiHolidays.js" as ThaiHolidays

// Thai & Global holiday cache backed by sync-th-holidays.py with offline fallback.
Singleton {
    id: root

    property var holidayCache: ({})
    property string _buf: ""

    function getHoliday(dateKey) {
        const k = String(dateKey || "");
        if (!k) return null;
        if (root.holidayCache && root.holidayCache[k]) return root.holidayCache[k];
        return ThaiHolidays.getHoliday(k);
    }

    function refresh() {
        if (syncProc.running) return;
        root._buf = "";
        syncProc.running = true;
    }

    Process {
        id: syncProc
        command: ["python3", Config.scriptPath("sync-th-holidays.py")]
        running: true

        stdout: SplitParser {
            onRead: data => {
                root._buf += String(data || "");
            }
        }

        onExited: (code, status) => {
            if (code === 0 && root._buf.trim().length > 0) {
                try {
                    const parsed = JSON.parse(root._buf.trim());
                    if (parsed && typeof parsed === "object") {
                        root.holidayCache = parsed;
                    }
                } catch (e) {
                    console.warn("HolidayService: invalid holiday JSON", e);
                }
            }
            root._buf = "";
        }
    }

    // Refresh weekly for long-lived sessions
    Timer {
        interval: 24 * 60 * 60 * 1000
        repeat: true
        running: true
        onTriggered: root.refresh()
    }
}
