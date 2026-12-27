import QtQuick

// Reusable sticky-scroll state helper for streaming Chat & Agent feeds.
QtObject {
    id: ctrl

    property var flickable: null
    property bool pinnedToBottom: true
    property int threshold: 36
    property bool _jumping: false

    function maxContentY() {
        if (!ctrl.flickable) return 0;
        return Math.max(0, ctrl.flickable.contentHeight - ctrl.flickable.height);
    }

    function isNearBottom() {
        if (!ctrl.flickable) return true;
        return (ctrl.maxContentY() - ctrl.flickable.contentY) <= ctrl.threshold;
    }

    function updatePinnedFromScroll() {
        ctrl.pinnedToBottom = ctrl.isNearBottom();
    }

    function jumpToBottom() {
        if (!ctrl.flickable || ctrl._jumping) return;
        if (ctrl.flickable.width <= 0 || ctrl.flickable.height <= 0) return;
        ctrl._jumping = true;
        try {
            ctrl.pinnedToBottom = true;
            if (typeof ctrl.flickable.positionViewAtEnd === "function" && Number(ctrl.flickable.count || 0) > 0) {
                ctrl.flickable.positionViewAtEnd();
                const maxY = ctrl.maxContentY();
                if (ctrl.flickable.contentY < maxY) {
                    ctrl.flickable.contentY = maxY;
                }
            } else {
                ctrl.flickable.contentY = ctrl.maxContentY();
            }
        } finally {
            ctrl._jumping = false;
        }
    }

    function followIfPinned() {
        if (ctrl.pinnedToBottom) ctrl.jumpToBottom();
    }

    function scrollBy(dy) {
        if (!ctrl.flickable) return;
        const next = Math.max(0, Math.min(ctrl.maxContentY(), ctrl.flickable.contentY + dy));
        ctrl.flickable.contentY = next;
        ctrl.updatePinnedFromScroll();
    }

    function scrollPage(dir) {
        if (!ctrl.flickable) return;
        ctrl.scrollBy(dir * Math.max(80, ctrl.flickable.height * 0.85));
    }

    function scrollToTop() {
        if (!ctrl.flickable) return;
        ctrl.flickable.contentY = 0;
        ctrl.pinnedToBottom = false;
    }
}
