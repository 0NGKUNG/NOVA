pragma Singleton

import QtQuick
import Quickshell

// Airy Borderless Catppuccin Mocha Frosted Glass tokens (single source of truth)
Singleton {
    id: root

    // Surfaces (paired with Hyprland layer blur + ignore_alpha = 0.2, zero borders)
    readonly property color glassBar:        "#b3181825" // Mocha Mantle rgba(24, 24, 37, 0.70)
    readonly property color glassPanel:      "#f50b0b12" // Unified NOVA Island — dark Crust rgba(11, 11, 18, 0.96)
    readonly property color islandPill:      "#24ffffff" // rgba(255, 255, 255, 0.14)
    readonly property color islandPillHover: "#36ffffff" // rgba(255, 255, 255, 0.21)
    readonly property color surfaceCard:     "#14ffffff" // rgba(255, 255, 255, 0.08)
    readonly property color glassPillHover:  "#1cffffff" // rgba(255, 255, 255, 0.11)
    readonly property color glassDivider:    "#14ffffff"
    readonly property color powerHoverBg:    "#2ef38ba8"

    // Extended surfaces (drawers, inputs, scrims, effort bars)
    readonly property color surfaceRecessed: "#4d080810"
    readonly property color surfaceInset:    "#44090910"
    readonly property color surfaceOverlay:  "#ea0b0b12"
    readonly property color surfaceScrim:    "#cc11111b"
    readonly property color surfaceChip:     "#18ffffff"
    readonly property color surfaceDivider:  "#18cdd6f4"
    readonly property color hairline:        "#14ffffff"
    readonly property color trackBg:         "#24ffffff"
    readonly property color selectionBg:     "#5589b4fa"
    readonly property color effortTrack:     "#5206060c"
    readonly property color effortDivider:   "#cc11111b"

    // Typography (Catppuccin Mocha Text with clean opacity hierarchy)
    readonly property color textPrimary:     "#faf4f6ff"
    readonly property color textSecondary:   "#e6cdd6f4"
    readonly property color textSubtext0:    "#a6adc8"
    readonly property color textMuted:       "#66cdd6f4"
    readonly property color textDim:         "#40cdd6f4"

    // Calm feed typography (unified from AgentThemeUtils U.C)
    readonly property color textBody:        "#a8b0cb"
    readonly property color textStrong:      "#bcc4de"
    readonly property color textSubtle:      "#8e96b3"
    readonly property color textFeedMuted:   "#78809e"
    readonly property color textFaint:       "#5d6582"
    readonly property color textOnAccent:    "#11111b"
    readonly property color link:            "#7da8f0"
    readonly property color rail:            "#24cdd6f4"
    readonly property color railAccent:      "#3889b4fa"
    readonly property color railThink:       "#30cba6f7"

    // Accents (Catppuccin Mocha)
    readonly property color accent:          "#89b4fa"   // Blue
    readonly property color accentSoft:      "#24ffffff" // Frosted white glass active workspace pill
    readonly property color cyan:            "#89dceb"   // Sky
    readonly property color green:           "#a6e3a1"   // Green
    readonly property color yellow:          "#f9e2af"   // Yellow
    readonly property color red:             "#f38ba8"   // Red
    readonly property color mauve:           "#cba6f7"   // Mauve
    readonly property color pink:            "#f5c2e7"   // Pink
    readonly property color lavender:        "#b4befe"   // Lavender
    readonly property color peach:           "#fab387"   // Peach
    readonly property color teal:            "#94e2d5"   // Teal
    readonly property color maroon:          "#eba0ac"   // Maroon
    readonly property color greenSoft:       "#9ad697"
    readonly property color yellowSoft:      "#f0d494"
    readonly property color redSoft:         "#e68ba4"

    // Semantic tints
    readonly property color accentTint:      "#2689b4fa"
    readonly property color accentTintHover: "#3d89b4fa"
    readonly property color successTint:     "#24a6e3a1"
    readonly property color successTintHover:"#3ea6e3a1"
    readonly property color warnTint:        "#24f9e2af"
    readonly property color dangerTint:      "#24f38ba8"
    readonly property color dangerTintHover: "#3ef38ba8"
    readonly property color mauveTint:       "#24cba6f7"

    // Calendar color palette
    readonly property var calPalette:        [accent, mauve, peach, yellow, green, red, cyan]

    // Fonts
    readonly property string fontUI:         "Adwaita Sans"
    readonly property string fontMono:       "JetBrainsMono Nerd Font"
    readonly property string fontIcon:       "JetBrainsMono Nerd Font"
    readonly property int fontSizeBar:       12
    readonly property int fontSizeSmall:     11
    readonly property int fontSizeIcon:      13

    // Radii scale
    readonly property int radiusXs:          4
    readonly property int radiusSm:          6
    readonly property int radiusMd:          8
    readonly property int radiusLg:          10
    readonly property int radiusXl:          14
    readonly property int radiusPill:        999

    // Spacing scale
    readonly property int spaceXs:           4
    readonly property int spaceSm:           6
    readonly property int spaceMd:           10
    readonly property int spaceLg:           14

    // Motion
    readonly property int animFast:          150
    readonly property int animNormal:        200
    readonly property int animSlow:          300

    // Helpers
    function alpha(c, a) {
        const clamped = Math.max(0.0, Math.min(1.0, Number(a)));
        const col = Qt.tint(c, "transparent");
        return Qt.rgba(col.r, col.g, col.b, clamped);
    }

    function toCanvasRgba(c, overrideAlpha) {
        const col = Qt.tint(c, "transparent");
        const a = (overrideAlpha === undefined || overrideAlpha === null)
            ? col.a
            : Math.max(0.0, Math.min(1.0, Number(overrideAlpha)));
        return "rgba("
            + Math.round(col.r * 255) + ","
            + Math.round(col.g * 255) + ","
            + Math.round(col.b * 255) + ","
            + a.toFixed(3) + ")";
    }
}
