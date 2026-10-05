-- Merry Mariners — neobrutalist: thick near-black outlines, chunky corners,
-- fully opaque windows, no blur. The wallpaper's ink-lined paper look.
return {
    active_border    = { "rgba(1a1712ff)" },
    inactive_border  = "rgba(1a1712bb)",
    border_size      = 3,
    gaps_out         = 24,   -- generous breathing room against the paper
    gaps_in          = 16,   -- roomy enough for the shadow between windows
    rounding         = 0,    -- square, per the ink-lined card look
    active_opacity   = 1.0,
    inactive_opacity = 1.0,
    blur             = { enabled = false },
    -- hard offset shadow: sharp (unblurred) dark slab down-right, so windows
    -- read as thicker on the bottom/right edges — the "shaded" card look
    -- shadow footprint (offset + range = 14px) sits inside gaps_in 16, so the
    -- slab always fits between tiled windows and inside the 24px screen edge
    -- (Hyprland shadow offset is global pixels; it cannot scale per-window)
    shadow = {
        enabled = true,
        sharp = true,
        range = 4,
        render_power = 4,
        offset = { 10, 10 },
        color = "rgba(1a1712ff)",
    },
}
