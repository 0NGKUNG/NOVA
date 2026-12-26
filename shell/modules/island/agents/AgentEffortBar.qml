import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Bespoke pure-QtQuick Hero Effort Stage Bar:
// Multi-stop horizontal energy gradient, ambient luminescence halo, animated shimmer sweep,
// graduated detent marks, glowing tip orb, and clickable stage columns (ZERO QtQuick.Effects).
Item {
    id: bar

    property var efforts: []
    property string currentEffort: "medium"
    property string keyHint: "← → stage"
    property bool activeVisible: true
    property bool ready: false
    property real pulseFactor: 1.0

    signal effortPicked(string effort)

    readonly property var effList: NovaDaemon.asList(bar.efforts)
    readonly property int stageIndex: {
        const cur = String(bar.currentEffort || "medium").toLowerCase();
        for (let i = 0; i < bar.effList.length; i++) {
            const item = String(bar.effList[i] || "").toLowerCase();
            if (item === cur || (cur === "med" && item === "medium")) return i;
        }
        return bar.effList.length > 1 ? 1 : 0;
    }
    readonly property int curLevel: bar.stageLevel(bar.currentEffort)
    readonly property real fillFraction: bar.effList.length > 0
        ? ((bar.stageIndex + 1) / bar.effList.length)
        : 0.5
    readonly property real baseHaloOpacity: {
        if (bar.curLevel === 1) return 0.08;
        if (bar.curLevel === 2) return 0.16;
        if (bar.curLevel === 3) return 0.24;
        return 0.34;
    }
    readonly property bool animatePulse: bar.activeVisible && bar.visible && bar.curLevel >= 3
    readonly property bool animateShimmer: bar.activeVisible && bar.visible && bar.curLevel >= 2

    implicitHeight: 84
    height: 84

    Component.onCompleted: Qt.callLater(() => { bar.ready = true; })

    function effortLabel(eff) { return U.effortLabel(eff); }
    function stageLevel(eff) { return U.effortLevel(eff); }
    function stageColor(eff) { return U.effortColor(eff); }

    function stageGlowColor(eff) {
        const lvl = bar.stageLevel(eff);
        if (lvl === 1) return "#9399b2";
        if (lvl === 2) return "#f9e2af";
        if (lvl === 3) return "#89b4fa";
        return "#cba6f7";
    }

    function stageGlyph(eff) {
        const lvl = bar.stageLevel(eff);
        if (lvl === 1) return "✦";
        if (lvl === 2) return "◈";
        if (lvl === 3) return "◆";
        return "❖";
    }

    function stageDesc(eff) {
        const lvl = bar.stageLevel(eff);
        if (lvl === 1) return "Fastest responses · minimal thinking";
        if (lvl === 2) return "Balanced speed & reasoning depth";
        if (lvl === 3) return "Deep multi-step reasoning · best for coding";
        return "Maximum thinking budget · hardest architecture & debug";
    }

    function stopColorAt(idx) {
        const lvl = bar.curLevel;
        if (lvl === 1) {
            if (idx === 0) return "#6c7086";
            if (idx === 1) return "#83889e";
            if (idx === 2) return "#9399b2";
            return "#a6adc8";
        }
        if (lvl === 2) {
            if (idx === 0) return "#d4b878";
            if (idx === 1) return "#f9e2af";
            if (idx === 2) return "#f5d08a";
            return "#fab387";
        }
        if (lvl === 3) {
            if (idx === 0) return "#74c7ec";
            if (idx === 1) return "#89b4fa";
            if (idx === 2) return "#89b4fa";
            return "#7287fd";
        }
        if (idx === 0) return "#89b4fa";
        if (idx === 1) return "#b4befe";
        if (idx === 2) return "#cba6f7";
        return "#f5c2e7";
    }

    // Breathing halo pulse for High & XHigh only (zero GPU cost when hidden or Low/Med)
    SequentialAnimation on pulseFactor {
        running: bar.animatePulse
        loops: Animation.Infinite
        onRunningChanged: if (!running) bar.pulseFactor = 1.0

        NumberAnimation {
            to: 1.18
            duration: bar.curLevel >= 4 ? 675 : 1100
            easing.type: Easing.InOutSine
        }
        NumberAnimation {
            to: 0.82
            duration: bar.curLevel >= 4 ? 675 : 1100
            easing.type: Easing.InOutSine
        }
    }

    ColumnLayout {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: 6
        anchors.rightMargin: 6
        spacing: 2

        // 1. Header Row (exact 20px)
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 20
            Layout.minimumHeight: 20
            Layout.maximumHeight: 20
            spacing: 8

            Text {
                Layout.alignment: Qt.AlignVCenter
                text: bar.stageGlyph(bar.currentEffort)
                color: bar.stageColor(bar.currentEffort)
                font.family: Theme.fontUI
                font.pixelSize: 11

                Behavior on color { ColorAnimation { duration: 220 } }
            }

            Text {
                Layout.alignment: Qt.AlignVCenter
                text: bar.effortLabel(bar.currentEffort)
                color: bar.stageColor(bar.currentEffort)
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
                text: bar.stageDesc(bar.currentEffort)
                color: Theme.textSecondary
                font.family: Theme.fontUI
                font.pixelSize: 11
                elide: Text.ElideRight
            }

            Text {
                visible: bar.keyHint.length > 0
                Layout.alignment: Qt.AlignVCenter
                text: bar.keyHint
                color: Theme.textDim
                font.family: Theme.fontIcon
                font.pixelSize: 10
            }
        }

        // 2. Hero Energy Gauge Rail (exact 28px)
        Item {
            id: trackArea
            Layout.fillWidth: true
            Layout.preferredHeight: 28
            Layout.minimumHeight: 28
            Layout.maximumHeight: 28

            readonly property real targetFillWidth: Math.max(14, trackArea.width * bar.fillFraction)

            // Ambient luminescence halo behind filled rail
            Rectangle {
                x: -4
                y: 4
                width: Math.min(trackArea.width + 8, fillBar.width + 8)
                height: 20
                radius: 10
                color: bar.stageGlowColor(bar.currentEffort)
                opacity: bar.baseHaloOpacity * (bar.animatePulse ? bar.pulseFactor : 1.0)

                Behavior on color { ColorAnimation { duration: 220 } }
                Behavior on opacity { enabled: !bar.animatePulse; NumberAnimation { duration: 220 } }
            }

            // Soft secondary outer bloom on High / XHigh
            Rectangle {
                visible: bar.curLevel >= 3
                x: -2
                y: 7
                width: Math.min(trackArea.width + 4, fillBar.width + 4)
                height: 14
                radius: 7
                color: bar.stageColor(bar.currentEffort)
                opacity: (bar.curLevel >= 4 ? 0.24 : 0.14) * (bar.animatePulse ? bar.pulseFactor : 1.0)

                Behavior on color { ColorAnimation { duration: 220 } }
            }

            // Recessed obsidian glass track
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: 8
                radius: 4
                color: "#5c06060c"
            }

            // Multi-stop horizontal gradient energy fill bar
            Rectangle {
                id: fillBar
                anchors.verticalCenter: parent.verticalCenter
                x: 0
                width: trackArea.targetFillWidth
                height: 8
                radius: 4
                clip: true

                Behavior on width {
                    enabled: bar.ready
                    NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                }

                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop {
                        position: 0.0
                        color: bar.stopColorAt(0)
                        Behavior on color { ColorAnimation { duration: 220 } }
                    }
                    GradientStop {
                        position: 0.42
                        color: bar.stopColorAt(1)
                        Behavior on color { ColorAnimation { duration: 220 } }
                    }
                    GradientStop {
                        position: 0.76
                        color: bar.stopColorAt(2)
                        Behavior on color { ColorAnimation { duration: 220 } }
                    }
                    GradientStop {
                        position: 1.0
                        color: bar.stopColorAt(3)
                        Behavior on color { ColorAnimation { duration: 220 } }
                    }
                }

                // Travelling energy shimmer sheen inside filled rail
                Rectangle {
                    id: shimmerRect
                    visible: bar.animateShimmer
                    y: 0
                    width: Math.max(44, fillBar.width * 0.42)
                    height: parent.height
                    x: -width
                    opacity: bar.curLevel >= 4 ? 0.48 : (bar.curLevel === 3 ? 0.34 : 0.20)

                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: "#00ffffff" }
                        GradientStop { position: 0.5; color: "#ffffffff" }
                        GradientStop { position: 1.0; color: "#00ffffff" }
                    }

                    SequentialAnimation on x {
                        running: bar.animateShimmer
                        loops: Animation.Infinite

                        PropertyAction { value: -shimmerRect.width }
                        NumberAnimation {
                            to: fillBar.width + 20
                            duration: bar.curLevel >= 4 ? 950 : (bar.curLevel === 3 ? 1500 : 2400)
                            easing.type: Easing.InOutQuad
                        }
                        PauseAnimation {
                            duration: bar.curLevel >= 4 ? 250 : (bar.curLevel === 3 ? 500 : 900)
                        }
                    }
                }
            }

            // Graduated stage detent hairlines
            Repeater {
                model: Math.max(0, bar.effList.length - 1)
                delegate: Rectangle {
                    required property int index
                    anchors.verticalCenter: parent.verticalCenter
                    x: trackArea.width * ((index + 1) / bar.effList.length) - 1
                    width: 2
                    height: 8
                    color: "#cc11111b"
                }
            }

            // Radiant glowing tip orb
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
                    color: bar.stageGlowColor(bar.currentEffort)
                    opacity: bar.curLevel >= 4 ? 0.60 : (bar.curLevel === 3 ? 0.45 : (bar.curLevel === 2 ? 0.35 : 0.25))

                    Behavior on color { ColorAnimation { duration: 220 } }
                }

                Rectangle {
                    anchors.centerIn: parent
                    width: 8
                    height: 8
                    radius: 4
                    color: bar.stageColor(bar.currentEffort)

                    Behavior on color { ColorAnimation { duration: 220 } }
                }

                Rectangle {
                    visible: bar.curLevel >= 3
                    anchors.centerIn: parent
                    width: 4
                    height: 4
                    radius: 2
                    color: "#ffffff"
                }
            }

        }

        // 3. Interactive Stage Columns & Labels Row (exact 24px, clickable across rail + label)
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
                    model: bar.effList
                    delegate: Item {
                        id: segCol
                        required property var modelData
                        required property int index
                        readonly property string effStr: String(segCol.modelData || "")
                        readonly property bool isCurrent: segCol.index === bar.stageIndex
                        readonly property bool isPassed: segCol.index < bar.stageIndex

                        width: bar.effList.length > 0 ? (labelsRow.width / bar.effList.length) : labelsRow.width
                        height: labelsRow.height

                        Row {
                            anchors.centerIn: parent
                            spacing: 5

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 5
                                height: 5
                                radius: 3
                                color: segCol.isCurrent
                                    ? bar.stageColor(segCol.effStr)
                                    : (segCol.isPassed ? bar.stageColor(segCol.effStr) : "#38cdd6f4")
                                opacity: segCol.isCurrent ? 1.0 : (segCol.isPassed ? 0.55 : (segMouse.containsMouse ? 0.7 : 0.45))

                                Behavior on color { ColorAnimation { duration: 180 } }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: bar.effortLabel(segCol.effStr)
                                color: segCol.isCurrent
                                    ? bar.stageColor(segCol.effStr)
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
                            onClicked: bar.effortPicked(segCol.effStr)
                        }
                    }
                }
            }
        }
    }
}
