# Theme Wheel — Build Plan

Feature-by-feature plan for the Seaglass theme-profile system and the
Rockstar-style radial picker. Each slice is independently shippable, leaves the
system fully working, and has a concrete manual test. Build → manually test →
refine → move on.

Reference: research report "Seaglass Theme Wheel"
(https://claude.ai/code/artifact/620bc564-e9c2-49ce-ac13-09e2a244a58b)

---

## 1. Foundation cleanup

No visible feature — kills the config fights so later slices stick.

- [x] Fix kitty include order (`themes/noctalia.conf` must win) and stop
      `startup.conf` from running the random theme-switcher on every launch
- [x] Point noctalia's wallpaper scanner at `~/Pictures/wallpapers` (lowercase)
- [x] Re-sync stale theme state (`mode` split-brain, `templates-apply`)

**Test:** open a new kitty — palette stays consistent (no random themes);
`Cmd+Alt+W` shows the six wallpapers; picking one recolors kitty/GTK live.

## 2. Profile store + `theme` CLI

The spine everything else calls.

- [x] `~/.config/themes/` tree (in dotfiles, symlinked): `profiles/<name>/`,
      `current` symlink as the only state
- [x] Four starter profiles: `seaglass`, `seaglass-dusk`, `mononoke`, `verdant`
- [x] `theme set|get|list` — atomic symlink swap (`ln` + `mv -T`), `flock`,
      no-op when already current
- [x] At this stage `theme set` drives only what noctalia already reaches:
      wallpaper, palette, dark/light mode
- [x] Unit tests (sandboxed via env-var root override, stubbed externals)

**Test:** `theme set mononoke` → wallpaper + terminal + GTK flip together;
`theme get` reports it; test suite passes.

## 3. Hyprland styling per profile

- [x] Per-profile `hypr-style.lua`: border colors, rounding, blur, opacity —
      styling knobs only, never binds
- [x] Loader in `decorations.lua` with safe fallback to current constants
- [x] `theme set` gains `hyprctl reload`

**Test:** switch profiles → borders/rounding change; every keybind still works.

## 4. Glass surfaces follow the theme

- [x] glassbar: hardcoded hexes → live bindings to a watched
      `glass-colors.json` (FileView + JsonAdapter, defaults preserved)
- [x] glasstab: selection pocket gets an accent tint from the same file
- [x] `theme set` publishes the state file atomically

**Test:** switch profiles → the bar recolors in place, no restart.

## 5. Nvim sync (small)

- [x] Per-profile NvChad theme name
- [x] `theme set` pushes to live instances via the existing socat mechanism

**Test:** open nvim, switch profiles, watch it recolor.

## 6. Wheel MVP

- [x] New `glasswheel` Quickshell config + hotkey
- [x] Opens centered on the cursor (`hyprctl cursorpos`), four segments
- [x] Hover highlights; click commits (`theme set`); Esc / click-outside cancels
- [x] Toggle-open only — no hold-release yet, no thumbnails

**Test:** press the hotkey anywhere, click a segment, environment switches.

## 7. Wheel polish (the Rockstar feel)


- [x] Hold-to-open, release-to-commit (glasstab's proven libinput pattern)
- [x] Wallpaper thumbnails in segments
- [x] Backdrop dim + open/rotate animations

**Test:** hold, drag, release — feels like the weapon wheel.

---

**Ordering rationale:** 1 must precede everything (otherwise kitty fights every
switch); 2 is the spine the wheel eventually calls; 3–5 widen coverage and are
independently reorderable; 6–7 are pure UI on top of a `theme set` that already
works from the terminal.

---

# Phase 8 — Aesthetic packs

Profiles stop being color-only: they select *structure* (bar layout, border
language, shadows, fonts, flatness). Reference: neobrutalist Merry Mariners —
cream paper, thick black outlines, hard offset shadows, mono type, full
menubar-style top bar instead of clay badges.

## 8.1 Look tokens

- [x] `glass-colors.json` grows into `look.json`: colors + `font`, `mono`,
      `borderWidth`, `borderColor`, `radius`, `shadowX/Y/Color`, `flat`
- [x] glasstab, glasswheel, glassbar read the shared tokens (defaults preserve
      today's Seaglass glass look exactly)
- [x] Mariners look.json: flat cream surfaces, 2px black borders, hard shadows

**Test:** switch to mariners → every Quickshell surface goes black-bordered
and flat; switch back → glass returns.

## 8.2 Brutalist window language

- [x] `decorations.lua` learns `blur.enabled`
- [x] Mariners `hypr-style.lua`: 3px solid near-black borders, rounding 6,
      no blur, full opacity

**Test:** mariners windows read as thick-outlined cards; other themes keep glass.

## 8.3 Bar swap (the structural piece)

- [x] glassbar becomes a systemd user service (same pattern as glasstab/wheel)
- [x] `profile.json` gains `"shell": "glassbar" | "brutalbar"`; `theme set`
      starts the selected bar service and stops the others
- [x] `brutalbar`: new Quickshell config — full-width menubar (glyph +
      workspaces left, window title center, full date/time right), cream
      ground, black frame, hard shadow, mono type

**Test:** mariners boots the menubar; any other profile brings the badges back.

## 8.4 Kitty structure

- [x] `kitty.conf` includes a published `themes/look.conf`
- [x] Per-profile `kitty-look.conf` (opacity, padding); mariners goes fully
      opaque with wider padding

**Test:** mariners kitty is opaque with chunky padding; others unchanged.

## 8.5 Noctalia panels (deferred)

- [ ] Per-profile launcher/control-center styling (radius, transparency_mode)
      — needs investigation of noctalia's state-dir settings override layer
