pragma Singleton

import QtQuick
import Quickshell

// Airy Borderless Catppuccin Mocha Frosted Glass tokens (single source of truth)
Singleton {
    id: root

    // Surfaces (paired with Hyprland layer blur + ignore_alpha = 0.2, zero borders)
    readonly property color glassBar:        "#b3181825" // Mocha Mantle rgba(24, 24, 37, 0.70)
    readonly property color glassPanel:      "#f50b0b12" // Unified NOVA Island — dark Crust rgba(11, 11, 18, 0.96)
    readonly property color wallpaperBlack:  "#000000"   // Pure black desktop wallpaper mode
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
    readonly property color selectionBg:     alpha(accent, 0.33)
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
    readonly property color railAccent:      alpha(accent, 0.22)
    readonly property color railThink:       "#30cba6f7"

    // Accents (Catppuccin Mocha + optional runtime wallpaper-derived override)
    property string accentOverrideMode: ""    // "" | "preset" | "auto"
    property string accentOverridePreset: ""
    property string dynamicAccentHex: ""
    readonly property var accentPresetNames: [
        "blue", "mauve", "lavender", "teal", "cyan",
        "green", "peach", "pink", "yellow", "red"
    ]
    readonly property color blue:            "#89b4fa"   // Blue
    readonly property color accent: {
        if (root.accentOverrideMode === "auto" && /^#[0-9a-fA-F]{6}$/.test(root.dynamicAccentHex)) {
            return root.dynamicAccentHex;
        }
        if (root.accentOverrideMode === "preset" && root.accentOverridePreset.length > 0) {
            return root.accentColorFor(root.accentOverridePreset);
        }
        return root.accentColorFor(Config.accentPreset);
    }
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

    // Extended feed, code-card, table, and effort surfaces
    readonly property color surfaceCodeCard:        "#4d0a0a14"
    readonly property color surfaceCodeHeader:      "#28141422"
    readonly property color surfaceCodeInlineBg:    "#1d2030"
    readonly property color surfaceTableHeader:     "#1b1d2b"
    readonly property color surfaceTableStripe:     "#151724"
    readonly property color surfaceHr:              "#262a3d"
    readonly property color surfaceSubtleCard:      "#38161624"
    readonly property color surfaceStepCmd:         "#3d0a0a14"
    readonly property color surfaceStepOut:         "#300a0a14"
    readonly property color surfaceEffortMiniTrack: "#2c313c"
    readonly property color surfaceEffortDarkTrack: "#5c06060c"
    readonly property color surfaceUserBubble:      alpha(accent, 0.16)
    readonly property color surfaceNoticeBg:        alpha(accent, 0.10)
    readonly property color surfaceErrorBg:         "#1ef38ba8"
    readonly property color surfacePanelHover:      "#2effffff"
    readonly property color surfaceMenu:            "#d1484850"
    readonly property color surfaceBorderSubtle:    "#16ffffff"

    // Extended feed & banner typography
    readonly property color textInlineCode:   "#9db4e6"
    readonly property color textReasoning:    "#868fac"
    readonly property color textReasonHdr:    "#8891b0"
    readonly property color textMetaBlue:     "#8faae0"
    readonly property color textMetaDim:      "#6a7390"
    readonly property color textMetaSubtle:   "#7d86a4"
    readonly property color textMetaBody:     "#8a93b2"
    readonly property color textMetaStrong:   "#b2bad4"
    readonly property color textNoticeTitle:  "#f2f5ff"
    readonly property color textNoticeBody:   "#dce3f5"
    readonly property color textErrorTitle:   "#f29cb4"
    readonly property color textErrorBody:    "#f0a4b9"
    readonly property color textErrorAction:  "#d694a8"
    readonly property color textWarmNote:     "#e6cd93"
    readonly property color textWhite:        "#ffffff"

    // Tool verb palette
    readonly property color verbRun:          "#e8ab82"
    readonly property color verbEdit:         "#9ad697"
    readonly property color verbRead:         "#89b4fa"
    readonly property color verbSearch:       "#bfa0eb"
    readonly property color verbDelete:       "#e68ba4"
    readonly property color verbDefault:      "#8ad1c6"

    // Effort gradient stops (Low / Med / High / XHigh)
    readonly property var _effortStops: [
        ["#6c7086", "#83889e", "#9399b2", "#a6adc8"],
        ["#d4b878", "#f9e2af", "#f5d08a", "#fab387"],
        ["#74c7ec", "#89b4fa", "#89b4fa", "#7287fd"],
        ["#89b4fa", "#b4befe", "#cba6f7", "#f5c2e7"]
    ]
    readonly property var _effortGlows: ["#9399b2", "#f9e2af", "#89b4fa", "#cba6f7"]

    // Semantic tints
    readonly property color accentTint:      alpha(accent, 0.15)
    readonly property color accentTintHover: alpha(accent, 0.24)
    readonly property color successTint:     "#24a6e3a1"
    readonly property color successTintHover:"#3ea6e3a1"
    readonly property color warnTint:        "#24f9e2af"
    readonly property color dangerTint:      "#24f38ba8"
    readonly property color dangerTintHover: "#3ef38ba8"
    readonly property color mauveTint:       "#24cba6f7"

    // Calendar color palette
    readonly property var calPalette:        [accent, mauve, peach, yellow, green, red, cyan]

    // Fonts (configurable via ~/.config/nova/shell.json)
    readonly property string fontUI:         Config.fontUI
    readonly property string fontMono:       Config.fontMono
    readonly property string fontIcon:       Config.fontMono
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
    function accentColorFor(preset) {
        const p = String(preset || "").trim().toLowerCase();
        if (p === "mauve") return root.mauve;
        if (p === "lavender") return root.lavender;
        if (p === "teal") return root.teal;
        if (p === "cyan") return root.cyan;
        if (p === "green") return root.green;
        if (p === "peach") return root.peach;
        if (p === "pink") return root.pink;
        if (p === "yellow") return root.yellow;
        if (p === "red") return root.red;
        return root.blue;
    }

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

    function effortColor(eff) {
        const e = String(eff || "").toLowerCase();
        if (e === "low") return root.textSubtext0;
        if (e === "medium" || e === "med") return root.yellow;
        if (e === "high") return root.accent;
        if (e === "xhigh" || e === "max") return root.mauve;
        return root.yellow;
    }

    function effortStopColor(lvl, idx) {
        const l = Math.max(0, Math.min(3, Math.floor(Number(lvl || 2)) - 1));
        const i = Math.max(0, Math.min(3, Math.floor(Number(idx || 0))));
        return root._effortStops[l][i];
    }

    function effortGlowColor(lvl) {
        const l = Math.max(0, Math.min(3, Math.floor(Number(lvl || 2)) - 1));
        return root._effortGlows[l];
    }

    function quotaColor(pct) {
        const p = Number(pct);
        if (isNaN(p) || p <= 0) return root.redSoft;
        if (p >= 50) return root.greenSoft;
        if (p >= 25) return root.yellowSoft;
        return root.redSoft;
    }

    function quotaGradStart(pct) {
        const p = Number(pct);
        if (isNaN(p) || p >= 50) return root.cyan;
        if (p >= 25) return root.peach;
        return root.maroon;
    }

    function quotaGradEnd(pct) {
        const p = Number(pct);
        if (isNaN(p) || p >= 50) return root.green;
        if (p >= 25) return root.yellow;
        return root.red;
    }

    function verbColor(verb) {
        const v = String(verb || "").toLowerCase();
        if (v === "run" || v === "ran" || v === "exec" || v === "shell" || v === "bash" || v === "cmd") return root.verbRun;
        if (v === "edit" || v === "edited" || v === "write" || v === "wrote" || v === "patch" || v === "patched" || v === "create" || v === "created") return root.verbEdit;
        if (v === "read" || v === "analyzed" || v === "view" || v === "viewed" || v === "open" || v === "opened") return root.verbRead;
        if (v === "search" || v === "searched" || v === "grep" || v === "grepped" || v === "find" || v === "found" || v === "list" || v === "listed" || v === "fetch" || v === "fetched") return root.verbSearch;
        if (v === "delete" || v === "deleted" || v === "remove" || v === "removed") return root.verbDelete;
        return root.verbDefault;
    }

    function mdHtmlColors(strongOverride, bodyOverride) {
        return {
            strongColor:     String(strongOverride || root.textStrong),
            bodyColor:       String(bodyOverride || root.textBody),
            linkColor:       String(root.link),
            inlineCodeColor: String(root.textInlineCode),
            inlineCodeBg:    String(root.surfaceCodeInlineBg),
            tableHeaderText: String(root.textSubtle),
            tableHeaderBg:   String(root.surfaceTableHeader),
            tableStripeBg:   String(root.surfaceTableStripe),
            hrBg:            String(root.surfaceHr),
            quoteColor:      String(root.textSubtle)
        };
    }
}
