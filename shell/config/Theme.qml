pragma Singleton

import QtQuick
import Quickshell

// Airy Borderless Catppuccin Mocha Frosted Glass tokens (inspired by macOS + Zen)
Singleton {
    id: root

    // Surfaces (paired with Hyprland layer blur + ignore_alpha = 0.2, zero borders)
    readonly property color glassBar:        "#b3181825" // Mocha Mantle rgba(24, 24, 37, 0.70) — matches Kitty 70%
    readonly property color glassPanel:      "#f50b0b12" // Unified NOVA Island — dark Crust rgba(11, 11, 18, 0.96)
    readonly property color islandPill:      "#24ffffff" // rgba(255, 255, 255, 0.14) — exact left active pill frosted glass
    readonly property color islandPillHover: "#36ffffff" // rgba(255, 255, 255, 0.21) — crisp lifted hover
    readonly property color surfaceCard:     "#14ffffff" // rgba(255, 255, 255, 0.08) — inner cards/inputs
    readonly property color glassPillHover:  "#1cffffff" // rgba(255, 255, 255, 0.11) — subtle hover on bar chips
    readonly property color glassDivider:    "#14ffffff"
    readonly property color powerHoverBg:    "#2ef38ba8"

    // Typography (Catppuccin Mocha Text with clean opacity hierarchy)
    readonly property color textPrimary:     "#faf4f6ff" // Crisp near-white Catppuccin tint
    readonly property color textSecondary:   "#e6cdd6f4" // 90% Mocha Text (crisp date over bright wallpaper hotspots)
    readonly property color textSubtext0:    "#a6adc8"   // Mocha Subtext0
    readonly property color textMuted:       "#66cdd6f4" // 40% Mocha Text
    readonly property color textDim:         "#40cdd6f4" // 25% Mocha Text

    // Accents (Catppuccin Mocha — reserved strictly for semantic status/alerts)
    readonly property color accent:          "#89b4fa"   // Mocha Blue
    readonly property color accentSoft:      "#24ffffff" // Frosted white glass active workspace pill
    readonly property color cyan:            "#89dceb"   // Mocha Sky
    readonly property color green:           "#a6e3a1"   // Mocha Green
    readonly property color yellow:          "#f9e2af"   // Mocha Yellow
    readonly property color red:             "#f38ba8"   // Mocha Red

    // Fonts (Adwaita Sans for crisp UI text, JetBrainsMono Nerd Font for icon glyphs)
    readonly property string fontUI:         "Adwaita Sans"
    readonly property string fontIcon:       "JetBrainsMono Nerd Font"
    readonly property int fontSizeBar:       12
    readonly property int fontSizeSmall:     11
    readonly property int fontSizeIcon:      13

    // Motion
    readonly property int animFast:          150
    readonly property int animNormal:        200
}
