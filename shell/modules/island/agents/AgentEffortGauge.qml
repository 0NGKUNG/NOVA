import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Unified effort gauge supporting three visual variants:
//   - "hero" : bespoke multi-stop gradient energy gauge with glow, shimmer, detents, and clickable stage columns
//   - "pill" : compact stage label + segmented clickable bar (used in AgentModelDrawer)
//   - "mini" : tiny 36x6 solid segmented bar (used in AgentOrchRoleTrough & AgentComposerDock)
Item {
    id: gauge

    property string variant: "hero" // "hero" | "pill" | "mini"
    property var efforts: []
    property string currentEffort: "medium"
    property string effort: currentEffort // convenience alias for mini callers
    property string keyHint: "← → stage"
    property bool activeVisible: true
    property int segments: 4
    property int barWidth: 36
    property int barHeight: 6
    property bool ready: false
    property real pulseFactor: 1.0

    signal effortPicked(string effort)

    readonly property var effList: AgentService.asList(gauge.efforts)
    readonly property string activeEffort: gauge.variant === "mini" ? gauge.effort : gauge.currentEffort
    readonly property int stageIndex: {
        const cur = String(gauge.activeEffort || "medium").toLowerCase();
        for (let i = 0; i < gauge.effList.length; i++) {
            const item = String(gauge.effList[i] || "").toLowerCase();
            if (item === cur || (cur === "med" && item === "medium")) return i;
        }
        return gauge.effList.length > 1 ? 1 : 0;
    }
    readonly property int curLevel: U.effortLevel(gauge.activeEffort)
    readonly property int segCount: Math.max(2, gauge.segments)
    readonly property real fillFraction: gauge.variant === "mini"
        ? U.effortFillFraction(gauge.activeEffort, gauge.segCount)
        : (gauge.effList.length > 0 ? ((gauge.stageIndex + 1) / gauge.effList.length) : 0.5)
    readonly property int pillBarWidth: Math.max(84, gauge.effList.length * 28)
    readonly property real baseHaloOpacity: {
        if (gauge.curLevel === 1) return 0.08;
        if (gauge.curLevel === 2) return 0.16;
        if (gauge.curLevel === 3) return 0.24;
        return 0.34;
    }
    readonly property bool animatePulse: gauge.variant === "hero" && gauge.activeVisible && gauge.visible && gauge.curLevel >= 3
    readonly property bool animateShimmer: gauge.variant === "hero" && gauge.activeVisible && gauge.visible && gauge.curLevel >= 2

    function stageGlyph(eff) {
        const lvl = U.effortLevel(eff);
        if (lvl === 1) return "✦";
        if (lvl === 2) return "◈";
        if (lvl === 3) return "◆";
        return "❖";
    }

    function stageDesc(eff) {
        const lvl = U.effortLevel(eff);
        if (lvl === 1) return "Fastest responses · minimal thinking";
        if (lvl === 2) return "Balanced speed & reasoning depth";
        if (lvl === 3) return "Deep multi-step reasoning · best for coding";
        return "Maximum thinking budget · hardest architecture & debug";
    }

    implicitWidth: gauge.variant === "mini"
        ? gauge.barWidth
        : (gauge.variant === "pill" ? pillRow.implicitWidth : 0)
    implicitHeight: gauge.variant === "mini"
        ? gauge.barHeight
        : (gauge.variant === "pill" ? 24 : 84)
    width: gauge.variant === "mini" ? gauge.barWidth : (gauge.variant === "pill" ? pillRow.implicitWidth : implicitWidth)
    height: implicitHeight

    Component.onCompleted: Qt.callLater(() => { gauge.ready = true; })

    SequentialAnimation on pulseFactor {
        running: gauge.animatePulse
        loops: Animation.Infinite
        onRunningChanged: if (!running) gauge.pulseFactor = 1.0
        NumberAnimation { to: 1.18; duration: gauge.curLevel >= 4 ? 675 : 1100; easing.type: Easing.InOutSine }
        NumberAnimation { to: 0.82; duration: gauge.curLevel >= 4 ? 675 : 1100; easing.type: Easing.InOutSine }
    }

    // ── VARIANT: MINI ──
    Rectangle {
        visible: gauge.variant === "mini"
        anchors.fill: parent
        radius: Math.max(2, Math.floor(gauge.barHeight / 2))
        color: Theme.surfaceEffortMiniTrack
        clip: true

        Rectangle {
            width: Math.max(gauge.barHeight, Math.round(parent.width * gauge.fillFraction))
            height: parent.height
            radius: Math.max(2, Math.floor(gauge.barHeight / 2))
            color: Theme.effortColor(gauge.activeEffort)

            Behavior on width { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
            Behavior on color { ColorAnimation { duration: 150 } }
        }

        Repeater {
            model: gauge.variant === "mini" ? (gauge.segCount - 1) : 0
            delegate: Rectangle {
                required property int index
                x: Math.round((parent.width * (index + 1)) / gauge.segCount)
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: Math.max(4, gauge.barHeight)
                color: Theme.surfaceScrim
            }
        }
    }

    // ── VARIANT: PILL ──
    RowLayout {
        id: pillRow
        visible: gauge.variant === "pill"
        anchors.verticalCenter: parent.verticalCenter
        spacing: 8

        Text {
            Layout.preferredWidth: 36
            horizontalAlignment: Text.AlignRight
            Layout.alignment: Qt.AlignVCenter
            text: U.effortLabel(gauge.activeEffort)
            color: Theme.effortColor(gauge.activeEffort)
            font.family: Theme.fontUI
            font.pixelSize: 11
            font.weight: Font.DemiBold

            Behavior on color { ColorAnimation { duration: 150 } }
        }

        Item {
            id: pillBarWrap
            Layout.preferredWidth: gauge.pillBarWidth
            Layout.preferredHeight: 16
            Layout.alignment: Qt.AlignVCenter

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: 8
                radius: 4
                color: Theme.effortTrack
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                x: 0
                width: Math.max(8, pillBarWrap.width * gauge.fillFraction)
                height: 8
                radius: 4
                color: Theme.effortColor(gauge.activeEffort)

                Behavior on width {
                    enabled: gauge.ready
                    NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                }
                Behavior on color { ColorAnimation { duration: 160 } }
            }

            Repeater {
                model: gauge.variant === "pill" ? Math.max(0, gauge.effList.length - 1) : 0
                delegate: Rectangle {
                    required property int index
                    anchors.verticalCenter: parent.verticalCenter
                    x: Math.round(pillBarWrap.width * ((index + 1) / gauge.effList.length)) - 1
                    width: 2
                    height: 10
                    radius: 1
                    color: Theme.effortDivider
                }
            }

            MouseArea {
                anchors.fill: parent
                anchors.topMargin: -4
                anchors.bottomMargin: -4
                cursorShape: Qt.PointingHandCursor
                onClicked: mouse => {
                    const n = gauge.effList.length;
                    if (n <= 0 || width <= 0) return;
                    const idx = Math.max(0, Math.min(n - 1, Math.floor((mouse.x / width) * n)));
                    gauge.effortPicked(String(gauge.effList[idx]));
                }
            }
        }
    }

    // ── VARIANT: HERO ──
    ColumnLayout {
        visible: gauge.variant === "hero"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: 6
        anchors.rightMargin: 6
        spacing: 2

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 20
            Layout.minimumHeight: 20
            Layout.maximumHeight: 20
            spacing: 8

            Text {
                Layout.alignment: Qt.AlignVCenter
                text: gauge.stageGlyph(gauge.activeEffort)
                color: Theme.effortColor(gauge.activeEffort)
                font.family: Theme.fontUI
                font.pixelSize: 11
                Behavior on color { ColorAnimation { duration: 220 } }
            }

            Text {
                Layout.alignment: Qt.AlignVCenter
                text: U.effortLabel(gauge.activeEffort)
                color: Theme.effortColor(gauge.activeEffort)
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.DemiBold
                Behavior on color { ColorAnimation { duration: 220 } }
            }

            Text {
                Layout.alignment: Qt.AlignVCenter
                text: "·"
                color: Theme.textDim
                font.family: Theme.fontUI
                font.pixelSize: 11
            }

            Text {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                text: gauge.stageDesc(gauge.activeEffort)
                color: Theme.textSecondary
                font.family: Theme.fontUI
                font.pixelSize: 11
                elide: Text.ElideRight
            }

            Text {
                visible: gauge.keyHint.length > 0
                Layout.alignment: Qt.AlignVCenter
                text: gauge.keyHint
                color: Theme.textDim
                font.family: Theme.fontIcon
                font.pixelSize: 10
            }
        }

        Item {
            id: trackArea
            Layout.fillWidth: true
            Layout.preferredHeight: 28
            Layout.minimumHeight: 28
            Layout.maximumHeight: 28

            readonly property real targetFillWidth: Math.max(14, trackArea.width * gauge.fillFraction)

            Rectangle {
                x: -4
                y: 4
                width: Math.min(trackArea.width + 8, fillBar.width + 8)
                height: 20
                radius: 10
                color: Theme.effortGlowColor(gauge.curLevel)
                opacity: gauge.baseHaloOpacity * (gauge.animatePulse ? gauge.pulseFactor : 1.0)
                Behavior on color { ColorAnimation { duration: 220 } }
                Behavior on opacity { enabled: !gauge.animatePulse; NumberAnimation { duration: 220 } }
            }

            Rectangle {
                visible: gauge.curLevel >= 3
                x: -2
                y: 7
                width: Math.min(trackArea.width + 4, fillBar.width + 4)
                height: 14
                radius: 7
                color: Theme.effortColor(gauge.activeEffort)
                opacity: (gauge.curLevel >= 4 ? 0.24 : 0.14) * (gauge.animatePulse ? gauge.pulseFactor : 1.0)
                Behavior on color { ColorAnimation { duration: 220 } }
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: 8
                radius: 4
                color: Theme.surfaceEffortDarkTrack
            }

            Rectangle {
                id: fillBar
                anchors.verticalCenter: parent.verticalCenter
                x: 0
                width: trackArea.targetFillWidth
                height: 8
                radius: 4
                clip: true

                Behavior on width {
                    enabled: gauge.ready
                    NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                }

                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Theme.effortStopColor(gauge.curLevel, 0); Behavior on color { ColorAnimation { duration: 220 } } }
                    GradientStop { position: 0.42; color: Theme.effortStopColor(gauge.curLevel, 1); Behavior on color { ColorAnimation { duration: 220 } } }
                    GradientStop { position: 0.76; color: Theme.effortStopColor(gauge.curLevel, 2); Behavior on color { ColorAnimation { duration: 220 } } }
                    GradientStop { position: 1.0; color: Theme.effortStopColor(gauge.curLevel, 3); Behavior on color { ColorAnimation { duration: 220 } } }
                }

                Rectangle {
                    id: shimmerRect
                    visible: gauge.animateShimmer
                    y: 0
                    width: Math.max(44, fillBar.width * 0.42)
                    height: parent.height
                    x: -width
                    opacity: gauge.curLevel >= 4 ? 0.48 : (gauge.curLevel === 3 ? 0.34 : 0.20)

                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: Theme.alpha(Theme.textWhite, 0.0) }
                        GradientStop { position: 0.5; color: Theme.textWhite }
                        GradientStop { position: 1.0; color: Theme.alpha(Theme.textWhite, 0.0) }
                    }

                    SequentialAnimation on x {
                        running: gauge.animateShimmer
                        loops: Animation.Infinite
                        PropertyAction { value: -shimmerRect.width }
                        NumberAnimation {
                            to: fillBar.width + 20
                            duration: gauge.curLevel >= 4 ? 950 : (gauge.curLevel === 3 ? 1500 : 2400)
                            easing.type: Easing.InOutQuad
                        }
                        PauseAnimation { duration: gauge.curLevel >= 4 ? 250 : (gauge.curLevel === 3 ? 500 : 900) }
                    }
                }
            }

            Repeater {
                model: gauge.variant === "hero" ? Math.max(0, gauge.effList.length - 1) : 0
                delegate: Rectangle {
                    required property int index
                    anchors.verticalCenter: parent.verticalCenter
                    x: trackArea.width * ((index + 1) / gauge.effList.length) - 1
                    width: 2
                    height: 8
                    color: Theme.effortDivider
                }
            }

            Item {
                id: tipOrb
                anchors.verticalCenter: parent.verticalCenter
                x: Math.max(0, Math.min(trackArea.width - 14, fillBar.width - 7))
                width: 14
                height: 14

                Rectangle {
                    anchors.centerIn: parent
                    width: 14
                    height: 14
                    radius: 7
                    color: Theme.effortGlowColor(gauge.curLevel)
                    opacity: gauge.curLevel >= 4 ? 0.60 : (gauge.curLevel === 3 ? 0.45 : (gauge.curLevel === 2 ? 0.35 : 0.25))
                    Behavior on color { ColorAnimation { duration: 220 } }
                }

                Rectangle {
                    anchors.centerIn: parent
                    width: 8
                    height: 8
                    radius: 4
                    color: Theme.effortColor(gauge.activeEffort)
                    Behavior on color { ColorAnimation { duration: 220 } }
                }

                Rectangle {
                    visible: gauge.curLevel >= 3
                    anchors.centerIn: parent
                    width: 4
                    height: 4
                    radius: 2
                    color: Theme.textWhite
                }
            }
        }

        Item {
            id: labelsArea
            Layout.fillWidth: true
            Layout.preferredHeight: 24
            Layout.minimumHeight: 24
            Layout.maximumHeight: 24

            Row {
                id: labelsRow
                anchors.fill: parent

                Repeater {
                    model: gauge.variant === "hero" ? gauge.effList : []
                    delegate: Item {
                        id: segCol
                        required property var modelData
                        required property int index
                        readonly property string effStr: String(segCol.modelData || "")
                        readonly property bool isCurrent: segCol.index === gauge.stageIndex
                        readonly property bool isPassed: segCol.index < gauge.stageIndex

                        width: gauge.effList.length > 0 ? (labelsRow.width / gauge.effList.length) : labelsRow.width
                        height: labelsRow.height

                        Row {
                            anchors.centerIn: parent
                            spacing: 5

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 5
                                height: 5
                                radius: 3
                                color: (segCol.isCurrent || segCol.isPassed)
                                    ? Theme.effortColor(segCol.effStr)
                                    : Theme.alpha(Theme.textSecondary, 0.24)
                                opacity: segCol.isCurrent ? 1.0 : (segCol.isPassed ? 0.55 : (segMouse.containsMouse ? 0.7 : 0.45))
                                Behavior on color { ColorAnimation { duration: 180 } }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: U.effortLabel(segCol.effStr)
                                color: segCol.isCurrent
                                    ? Theme.effortColor(segCol.effStr)
                                    : (segMouse.containsMouse
                                        ? Theme.textPrimary
                                        : (segCol.isPassed ? Theme.textSecondary : Theme.textMuted))
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: segCol.isCurrent ? Font.DemiBold : Font.Normal
                                Behavior on color { ColorAnimation { duration: 180 } }
                            }
                        }

                        MouseArea {
                            id: segMouse
                            anchors.fill: parent
                            anchors.topMargin: -30
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: gauge.effortPicked(segCol.effStr)
                        }
                    }
                }
            }
        }
    }
}
