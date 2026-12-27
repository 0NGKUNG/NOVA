pragma Singleton

import QtQuick
import Quickshell

// Named Nerd Font glyph registry (single source of truth for shell icons)
Singleton {
    id: root

    readonly property string search:          "󰍉"
    readonly property string close:           "×"
    readonly property string check:           "✓"
    readonly property string plus:            "+"
    readonly property string trash:           "󰆴"
    readonly property string edit:            "󰏫"
    readonly property string copy:            "󰆏"
    readonly property string pin:             "󰐃"
    readonly property string refresh:         "󰑐"

    readonly property string chevronRight:    "›"
    readonly property string chevronDown:     "⌄"
    readonly property string chevronLeft:     "‹"

    readonly property string wifi:            "󰤨"
    readonly property string wifiOff:         "󰤭"
    readonly property string bluetooth:       "󰂯"
    readonly property string volumeHigh:      "󰕾"
    readonly property string volumeLow:       "󰕿"
    readonly property string volumeMuted:     "󰝟"
    readonly property string mic:             "󰍬"
    readonly property string micMuted:        "󰍭"
    readonly property string brightness:      "󰃠"
    readonly property string nightLight:      "󰖔"
    readonly property string awake:           "󰅶"
    readonly property string batteryFull:     "󰁹"
    readonly property string batteryCharging: "󰂄"
    readonly property string leaf:            ""
    readonly property string rotate:          "󰑧"
    readonly property string dnd:             "󰂛"
    readonly property string bell:            "󰂚"
    readonly property string display:         "󰍹"
    readonly property string power:           "⏻"

    readonly property string calendar:        "󰃭"
    readonly property string clock:           "󰥔"
    readonly property string repeat:          "󰑖"

    readonly property string play:            "󰐊"
    readonly property string pause:           "󰏤"
    readonly property string next:            "󰒭"
    readonly property string prev:            "󰒮"
    readonly property string music:           "󰎆"

    readonly property string spark:           "󱐋"
    readonly property string warning:         "󰀪"
    readonly property string question:        "󰘥"
    readonly property string agent:           "󰚩"
    readonly property string chat:            "󰭹"
    readonly property string folder:          "󰉋"
    readonly property string terminal:        "󰆍"
    readonly property string window:          ""
    readonly property string calc:            "󰃬"
    readonly property string clipboard:       "󰅍"
    readonly property string apps:            "󰣆"
}
