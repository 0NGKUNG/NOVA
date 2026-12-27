pragma Singleton

import QtQuick
import Quickshell
import "../config"
import "."

// Daemon-backed calendar & daily tasks store with _loaded guard to avoid clobbering server data.
Singleton {
    id: root

    property var calendarItems: []
    property bool _loaded: false

    Component.onCompleted: {
        if (DaemonClient.tokenReady) root.refreshCalendar();
    }

    Connections {
        target: DaemonClient
        function onConnectionReady() {
            root.refreshCalendar();
        }
    }

    function todayDateString() {
        return Qt.formatDate(new Date(), "yyyy-MM-dd");
    }

    function refreshCalendar() {
        DaemonClient.apiRequest("GET", "/api/calendar", null, res => {
            if (res && Array.isArray(res.items)) {
                root.calendarItems = res.items;
                root._loaded = true;
            }
        }, null);
    }

    function saveCalendar(items) {
        root.calendarItems = items;
        if (!root._loaded) return;
        DaemonClient.apiRequest("POST", "/api/calendar", { items: items }, null, null);
    }

    function upsertCalendarItem(itemObj) {
        if (!itemObj || !itemObj.id) return;
        const next = [];
        let found = false;
        for (let i = 0; i < calendarItems.length; i++) {
            const it = calendarItems[i];
            if (!it) continue;
            if (it.id === itemObj.id) {
                next.push(itemObj);
                found = true;
            } else {
                next.push(it);
            }
        }
        if (!found) next.push(itemObj);
        saveCalendar(next);
    }

    function toggleCalendarDoneKey(id, doneKey) {
        if (!id || !doneKey) return;
        const next = [];
        for (let i = 0; i < calendarItems.length; i++) {
            const it = calendarItems[i];
            if (!it) continue;
            if (it.id === id) {
                const copy = Object.assign({}, it);
                const done = Object.assign({}, it.doneDates || {});
                if (done[doneKey]) {
                    delete done[doneKey];
                } else {
                    done[doneKey] = true;
                }
                copy.doneDates = done;
                next.push(copy);
            } else {
                next.push(it);
            }
        }
        saveCalendar(next);
    }

    function addCalendarItem(title, startTime, tag) {
        const clean = (title || "").trim();
        if (!clean) return;
        const item = {
            id: "cal-" + Date.now() + "-" + Math.floor(Math.random() * 1000),
            title: clean,
            color: String(Theme.accent),
            gcal: false,
            date: todayDateString(),
            start: startTime || "",
            end: "",
            note: "",
            tag: tag || "Personal",
            slots: [],
            doneDates: ({})
        };
        const next = [item].concat(root.calendarItems);
        saveCalendar(next);
    }

    function toggleCalendarDone(id) {
        toggleCalendarDoneKey(id, todayDateString());
    }

    function deleteCalendarItem(id) {
        const next = [];
        for (let i = 0; i < calendarItems.length; i++) {
            if (calendarItems[i] && calendarItems[i].id !== id) next.push(calendarItems[i]);
        }
        saveCalendar(next);
    }
}
