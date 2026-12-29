import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// State 3: After-Capture / Recording preview card with hover-paused countdown bar.
// Zero hardcoded hex, zero Process calls.
Item {
    id: previewBar

    property bool showingPreview: false
    property real animSlowMo: 1.0
    property real progress: 1.0

    anchors.fill: parent
    opacity: 0.0
    scale: 0.94
    transformOrigin: Item.Top
    visible: opacity > 0.01
    enabled: previewBar.showingPreview

    ParallelAnimation {
        id: previewEnterAnim
        SequentialAnimation {
            PauseAnimation { duration: Math.round(15 * previewBar.animSlowMo) }
            NumberAnimation {
                target: previewBar
                property: "opacity"
                to: 1.0
                duration: Math.round(180 * previewBar.animSlowMo)
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.38, 0.0, 0.22, 1.0, 1.0, 1.0]
            }
        }
        NumberAnimation {
            target: previewBar
            property: "scale"
            to: 1.0
            duration: Math.round(200 * previewBar.animSlowMo)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.18, 0.96, 0.24, 1.0, 1.0, 1.0]
        }
    }
    ParallelAnimation {
        id: previewExitAnim
        NumberAnimation {
            target: previewBar
            property: "opacity"
            to: 0.0
            duration: Math.round(90 * previewBar.animSlowMo)
            easing.type: Easing.OutQuad
        }
        NumberAnimation {
            target: previewBar
            property: "scale"
            to: 0.94
            duration: Math.round(120 * previewBar.animSlowMo)
            easing.type: Easing.OutQuad
        }
    }

    function restartProgress() {
        progressAnim.stop();
        previewBar.progress = 1.0;
        if (previewBar.showingPreview && !CaptureService.previewHovered) {
            progressAnim.start();
        }
    }

    NumberAnimation {
        id: progressAnim
        target: previewBar
        property: "progress"
        from: 1.0
        to: 0.0
        duration: CaptureService.previewDismissMs || 3500
        easing.type: Easing.Linear
    }

    Connections {
        target: previewBar
        function onShowingPreviewChanged() {
            previewEnterAnim.stop();
            previewExitAnim.stop();
            if (previewBar.showingPreview) {
                previewEnterAnim.start();
                previewBar.restartProgress();
            } else {
                previewExitAnim.start();
                progressAnim.stop();
            }
        }
    }

    Connections {
        target: CaptureService
        function onPreviewSerialChanged() {
            if (previewBar.showingPreview) previewBar.restartProgress();
        }
        function onPreviewHoveredChanged() {
            if (!previewBar.showingPreview) return;
            if (CaptureService.previewHovered) {
                progressAnim.stop();
                previewBar.progress = 1.0;
            } else {
                previewBar.restartProgress();
            }
        }
    }

    Component.onCompleted: {
        previewBar.opacity = previewBar.showingPreview ? 1.0 : 0.0;
        previewBar.scale = previewBar.showingPreview ? 1.0 : 0.94;
        if (previewBar.showingPreview) previewBar.restartProgress();
    }

    HoverHandler {
        onHoveredChanged: {
            if (previewBar.showingPreview) CaptureService.previewHovered = hovered;
            else CaptureService.previewHovered = false;
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 14
        anchors.rightMargin: 14
        anchors.bottomMargin: 5
        spacing: 8

        // Clickable thumbnail tile with subtle hover zoom
        Rectangle {
            Layout.alignment: Qt.AlignVCenter
            Layout.preferredWidth: 56
            Layout.preferredHeight: 36
            radius: Theme.radiusSm
            color: Theme.surfaceCard
            clip: true

            Image {
                anchors.fill: parent
                visible: CaptureService.previewKind === "image" && CaptureService.previewPath.length > 0
                source: CaptureService.previewPath.length > 0
                    ? ("file://" + CaptureService.previewPath + "?v=" + CaptureService.previewSerial)
                    : ""
                fillMode: Image.PreserveAspectCrop
                cache: false
                asynchronous: true
                scale: thumbMa.containsMouse ? 1.04 : 1.0
                Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
            }

            Text {
                anchors.centerIn: parent
                visible: CaptureService.previewKind !== "image"
                text: "󰕧"
                color: Theme.textPrimary
                font.family: Theme.fontIcon
                font.pixelSize: 16
            }

            MouseArea {
                id: thumbMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: CaptureService.openPreviewFile()
            }
        }

        // Title & meta
        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: 1

            Text {
                Layout.fillWidth: true
                text: CaptureService.previewTitle
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 12
                font.weight: Font.DemiBold
                elide: Text.ElideRight
                maximumLineCount: 1
            }

            Text {
                Layout.fillWidth: true
                text: CaptureService.previewMeta
                color: Theme.textSecondary
                font.family: Theme.fontMono
                font.pixelSize: 10
                elide: Text.ElideRight
                maximumLineCount: 1
            }
        }

        // Edit (Annotate) button
        Rectangle {
            visible: CaptureService.previewKind === "image"
            Layout.alignment: Qt.AlignVCenter
            Layout.preferredHeight: 26
            Layout.preferredWidth: annRow.implicitWidth + 14
            radius: Theme.radiusSm
            color: annMa.containsMouse ? Theme.islandPill : Theme.surfaceCard
            scale: annMa.pressed ? 0.96 : 1.0
            Behavior on color { ColorAnimation { duration: 110 } }
            Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }

            Row {
                id: annRow
                anchors.centerIn: parent
                spacing: 4
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰏫"
                    color: Theme.textSecondary
                    font.family: Theme.fontIcon
                    font.pixelSize: 11
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Edit"
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }
            }
            MouseArea {
                id: annMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: CaptureService.annotatePreview()
            }
        }

        // Icon-only Folder button
        Rectangle {
            Layout.alignment: Qt.AlignVCenter
            Layout.preferredWidth: 26
            Layout.preferredHeight: 26
            radius: Theme.radiusSm
            color: dirMa.containsMouse ? Theme.islandPill : Theme.surfaceCard
            scale: dirMa.pressed ? 0.96 : 1.0
            Behavior on color { ColorAnimation { duration: 110 } }
            Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }

            Text {
                anchors.centerIn: parent
                text: "󰉋"
                color: dirMa.containsMouse ? Theme.textPrimary : Theme.textSecondary
                font.family: Theme.fontIcon
                font.pixelSize: 12
            }
            MouseArea {
                id: dirMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: CaptureService.openPreviewFolder()
            }
        }

        // Primary soft-white Ask button
        Rectangle {
            visible: CaptureService.previewKind === "image"
            Layout.alignment: Qt.AlignVCenter
            Layout.preferredHeight: 26
            Layout.preferredWidth: askRow.implicitWidth + 14
            radius: Theme.radiusSm
            color: askMa.containsMouse ? Theme.textPrimary : Theme.alpha(Theme.textPrimary, 0.90)
            scale: askMa.pressed ? 0.96 : 1.0
            Behavior on color { ColorAnimation { duration: 110 } }
            Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }

            Row {
                id: askRow
                anchors.centerIn: parent
                spacing: 4
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰭹"
                    color: Theme.textOnAccent
                    font.family: Theme.fontIcon
                    font.pixelSize: 11
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Ask"
                    color: Theme.textOnAccent
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
            }
            MouseArea {
                id: askMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: CaptureService.askNovaPreview()
            }
        }

        // Dismiss button
        Rectangle {
            Layout.alignment: Qt.AlignVCenter
            Layout.preferredWidth: 24
            Layout.preferredHeight: 24
            radius: Theme.radiusSm
            color: dismissMa.containsMouse ? Theme.glassPillHover : "transparent"
            Behavior on color { ColorAnimation { duration: 110 } }

            Text {
                anchors.centerIn: parent
                text: "×"
                color: dismissMa.containsMouse ? Theme.textPrimary : Theme.textSecondary
                font.family: Theme.fontUI
                font.pixelSize: 14
            }
            MouseArea {
                id: dismissMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: CaptureService.dismissPreview()
            }
        }
    }

    // Inset rounded countdown track aligned strictly inside the flat bottom edge (> 18px curve radius)
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 22
        anchors.rightMargin: 22
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 5
        height: 2
        radius: 1
        color: Theme.alpha(Theme.textPrimary, 0.10)

        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            radius: 1
            width: Math.max(0, parent.width * previewBar.progress)
            color: Theme.alpha(Theme.textPrimary, 0.42)
        }
    }
}
