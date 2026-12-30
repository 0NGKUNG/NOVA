-- Minimal throwaway Hyprland Lua config for isolated lock-screen stress tests.
hl.monitor({
    output   = "",
    mode     = "1280x720@60",
    position = "0x0",
    scale    = 1,
})

hl.config({
    misc = {
        disable_hyprland_logo      = true,
        disable_splash_rendering   = true,
        -- Intentionally false to prove nova-lock dynamically enables restore before locking!
        allow_session_lock_restore = false,
    },
    input = {
        kb_layout = "us",
    },
})

hl.bind("SUPER + M", hl.dsp.exit())
