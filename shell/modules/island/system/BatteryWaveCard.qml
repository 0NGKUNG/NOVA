import QtQuick
import QtQuick.Layouts
import Quickshell.Services.UPower
import Quickshell.Widgets
import "../../../config"
import "../../../services"

// Framed 75x88 liquid-wave battery card with split-color typography.
// Animates continuously only while charging and visible; paints statically on battery (0 idle FPS burn).
Rectangle {
    id: batWaveCard

    readonly property int batPct: PowerDisplayService.batteryPercent
    readonly property real frac: Math.max(0.0, Math.min(1.0, batPct / 100.0))
    readonly property bool charging: PowerDisplayService.batteryCharging
    readonly property color batAccent: PowerDisplayService.batteryCritical
        ? Theme.red
        : (PowerDisplayService.batteryWarning ? Theme.yellow : Theme.green)
    readonly property real wattsVal: TaskMonitor.batWatts > 0.2
        ? TaskMonitor.batWatts
        : ((PowerDisplayService.battery && PowerDisplayService.battery.changeRate > 0.2) ? PowerDisplayService.battery.changeRate : 0)
    readonly property bool isCappedIdle: PowerDisplayService.chargeLimitEnabled
        && !PowerDisplayService.batteryCharging
        && batWaveCard.batPct >= 75 && batWaveCard.batPct <= 82
        && (PowerDisplayService.batteryFull || (PowerDisplayService.battery && PowerDisplayService.battery.state === UPowerDeviceState.PendingCharge))
    readonly property string subLabel: {
        if (!PowerDisplayService.hasBattery) return "AC";
        if (batWaveCard.wattsVal >= 0.4) {
            return (PowerDisplayService.batteryCharging ? "+" : "-") + batWaveCard.wattsVal.toFixed(1) + "W";
        }
        if (batWaveCard.isCappedIdle || PowerDisplayService.batteryFull) return "Plugged";
        const secs = PowerDisplayService.battery
            ? Math.round(PowerDisplayService.batteryCharging ? PowerDisplayService.battery.timeToFull : PowerDisplayService.battery.timeToEmpty)
            : 0;
        if (secs > 60) {
            const h = Math.floor(secs / 3600);
            const m = Math.floor((secs % 3600) / 60);
            return h > 0 ? (h + "h " + m + "m") : (m + "m");
        }
        if (PowerDisplayService.batteryCharging) return "Charging";
        return "";
    }
    property real wavePhase: 0.0

    Layout.minimumWidth: 75
    Layout.preferredWidth: 75
    Layout.maximumWidth: 75
    Layout.fillHeight: true
    radius: 13
    color: Theme.surfaceCard

    ClippingRectangle {
        anchors.fill: parent
        anchors.margins: 4
        radius: Theme.radiusLg
        color: Theme.alpha(Theme.textOnAccent, 0.22)

        Timer {
            interval: 100
            repeat: true
            running: batWaveCard.charging && IslandState.open && IslandState.activeTab === "system" && !DesktopService.fullscreenActive
            onTriggered: {
                batWaveCard.wavePhase = (batWaveCard.wavePhase + 0.30) % (Math.PI * 200);
                batWaveCanvas.requestPaint();
            }
        }

        Canvas {
            id: batWaveCanvas
            anchors.fill: parent
            antialiasing: true

            property real frac: batWaveCard.frac
            property color accent: batWaveCard.batAccent
            property string pctText: PowerDisplayService.hasBattery ? String(batWaveCard.batPct) : "AC"
            property string unitText: PowerDisplayService.hasBattery ? "%" : ""
            property string subText: batWaveCard.subLabel
            property bool isCharging: batWaveCard.charging

            Behavior on frac {
                NumberAnimation { duration: 280; easing.type: Easing.OutCubic }
            }

            Component.onCompleted: requestPaint()
            onFracChanged: requestPaint()
            onAccentChanged: requestPaint()
            onPctTextChanged: requestPaint()
            onSubTextChanged: requestPaint()
            onIsChargingChanged: requestPaint()
            onVisibleChanged: if (visible) requestPaint()

            onPaint: {
                const ctx = getContext("2d");
                ctx.clearRect(0, 0, width, height);

                const f = Math.max(0.08, Math.min(0.94, frac));
                const baseY = height * (1.0 - f);
                const phase = batWaveCard.wavePhase;
                const ampScale = isCharging ? 1.15 : 0.9;
                const uiFont = "\"" + Theme.fontUI + "\"";

                const buildWavePath = (yOffset, amp, freq, phaseVal) => {
                    ctx.beginPath();
                    ctx.moveTo(0, height);
                    for (let x = 0; x <= width; x += 2) {
                        const y = baseY + yOffset + Math.sin(x * freq + phaseVal) * (amp * ampScale);
                        ctx.lineTo(x, y);
                    }
                    ctx.lineTo(width, height);
                    ctx.closePath();
                };

                const drawBolt = (bx, by, col) => {
                    ctx.save();
                    ctx.beginPath();
                    ctx.moveTo(bx + 4.5, by);
                    ctx.lineTo(bx + 0.5, by + 5.8);
                    ctx.lineTo(bx + 3.4, by + 5.8);
                    ctx.lineTo(bx + 2.2, by + 10.5);
                    ctx.lineTo(bx + 6.5, by + 4.6);
                    ctx.lineTo(bx + 3.6, by + 4.6);
                    ctx.closePath();
                    ctx.fillStyle = col;
                    ctx.fill();
                    ctx.restore();
                };

                const drawBatteryText = (mainCol, softCol, boltCol) => {
                    const cx = width * 0.5;
                    const hasSub = subText.length > 0;
                    const baselineY = hasSub ? (height * 0.5 + 3) : (height * 0.5 + 8);

                    ctx.textBaseline = "alphabetic";
                    ctx.textAlign = "left";

                    ctx.font = "bold 22px " + uiFont;
                    const numW = ctx.measureText(pctText).width;

                    let unitW = 0;
                    if (unitText.length > 0) {
                        ctx.font = "bold 10px " + uiFont;
                        unitW = ctx.measureText(unitText).width;
                    }

                    const boltW = isCharging ? 8 : 0;
                    const boltGap = isCharging ? 2 : 0;
                    const unitGap = unitText.length > 0 ? 1.5 : 0;
                    const totalW = boltW + boltGap + numW + unitGap + unitW;
                    let x = cx - totalW * 0.5;

                    if (isCharging) {
                        drawBolt(x, baselineY - 12, boltCol);
                        x += boltW + boltGap;
                    }

                    ctx.font = "bold 22px " + uiFont;
                    ctx.fillStyle = mainCol;
                    ctx.fillText(pctText, x, baselineY);
                    x += numW + unitGap;

                    if (unitText.length > 0) {
                        ctx.font = "bold 10px " + uiFont;
                        ctx.fillStyle = softCol;
                        ctx.fillText(unitText, x, baselineY);
                    }

                    if (hasSub) {
                        ctx.font = "600 8px " + uiFont;
                        ctx.textAlign = "center";
                        ctx.fillStyle = softCol;
                        ctx.fillText(subText, cx, baselineY + 12);
                    }
                };

                // 1. Dry light text layer (visible above the waves)
                drawBatteryText(
                    Theme.toCanvasRgba(Theme.textSecondary, 0.90),
                    Theme.toCanvasRgba(Theme.textSecondary, 0.80),
                    Theme.toCanvasRgba(accent, 0.95)
                );

                // 2. Back translucent wave
                buildWavePath(-3, 3.6, 0.068, -phase * 0.8 + 2.2);
                ctx.fillStyle = Theme.toCanvasRgba(accent, 0.35);
                ctx.fill();

                // 3. Front wave + dark text strictly clipped inside the wave curve
                ctx.save();
                buildWavePath(1, 3.0, 0.062, phase * 1.0);
                ctx.fillStyle = Theme.toCanvasRgba(accent, 0.82);
                ctx.fill();
                ctx.clip();

                drawBatteryText(
                    Theme.toCanvasRgba(Theme.textOnAccent, 0.92),
                    Theme.toCanvasRgba(Theme.textOnAccent, 0.78),
                    Theme.toCanvasRgba(Theme.textOnAccent, 0.90)
                );
                ctx.restore();
            }
        }
    }
}
