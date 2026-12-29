import QtQuick
import "../../../services"

// Notch-native Screen Capture & Recording orchestrator matching NOVA's rounded-square control style:
//   - Picking state (40px bar): CapturePickerBar
//   - Preview state (58px card): CapturePreviewCard
// Strictly content-hugging width (zero dead space in Screenshot mode), zero hardcoded hex, zero Process calls.
Item {
    id: cap

    property bool showingPicker: false
    property bool showingPreview: false
    property real animSlowMo: 1.0

    readonly property bool isRecord: CaptureService.mode === "record"
    readonly property int pickerWidth: pickerBar.contentWidth
    readonly property int pickerHeight: 40
    readonly property int previewWidth: 444
    readonly property int previewHeight: 58

    anchors.top: parent.top
    anchors.horizontalCenter: parent.horizontalCenter
    width: parent.width
    height: parent.height
    clip: true
    visible: showingPicker || showingPreview || pickerBar.opacity > 0.01 || previewBar.opacity > 0.01

    CapturePickerBar {
        id: pickerBar
        showingPicker: cap.showingPicker
        animSlowMo: cap.animSlowMo
    }

    CapturePreviewCard {
        id: previewBar
        showingPreview: cap.showingPreview
        animSlowMo: cap.animSlowMo
    }
}
