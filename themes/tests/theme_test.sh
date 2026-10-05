#!/usr/bin/env bash
# Unit tests for bin/theme. No side effects outside a temp sandbox:
# THEME_ROOT points at a scratch tree, THEME_NOCTALIA at a stub that logs.
# Run: bash tests/theme_test.sh
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
THEME_BIN="$HERE/../bin/theme"

PASS=0 FAIL=0
check() {  # <description> <expected> <actual>
    if [ "$2" = "$3" ]; then
        PASS=$((PASS+1)); printf 'ok   %s\n' "$1"
    else
        FAIL=$((FAIL+1)); printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3"
    fi
}

sandbox=$(mktemp -d)
trap 'rm -rf "$sandbox"' EXIT
export THEME_ROOT="$sandbox/themes"
export THEME_NOCTALIA="$sandbox/noctalia-stub"
export THEME_HYPRCTL="$sandbox/hyprctl-stub"
STUB_LOG="$sandbox/stub.log"
HYPR_LOG="$sandbox/hyprctl.log"

cat > "$THEME_NOCTALIA" <<EOF
#!/bin/sh
echo "\$@" >> "$STUB_LOG"
EOF
cat > "$THEME_HYPRCTL" <<EOF
#!/bin/sh
echo "\$@" >> "$HYPR_LOG"
EOF
chmod +x "$THEME_NOCTALIA" "$THEME_HYPRCTL"

export THEME_MAGICK="$sandbox/magick-stub"
cat > "$THEME_MAGICK" <<'EOF'
#!/bin/sh
# last arg is png:<out>; first is <src> — fake a conversion with a copy
src=$1
for out; do :; done
cp "$src" "${out#png:}"
EOF
chmod +x "$THEME_MAGICK"

export THEME_KITTY_LOOK="$sandbox/kitty-themes/look.conf"
export THEME_PKILL="true"   # `true -USR1 -x kitty` — no real signals from tests
mkdir -p "$sandbox/kitty-themes"

export THEME_CHADRC="$sandbox/chadrc.lua"
export THEME_NVIM_SOCKET_DIRS="$sandbox/no-sockets"
printf "M.ui = {theme = 'github_light'}\n" > "$THEME_CHADRC"
mkdir -p "$sandbox/no-sockets"

mkdir -p "$THEME_ROOT/profiles/alpha" "$THEME_ROOT/profiles/beta" "$THEME_ROOT/profiles/not-a-profile"
touch "$sandbox/wall-alpha.png"
printf '{"label":"Alpha","mode":"dark","wallpaper":"%s","nvim_theme":"everforest"}\n' "$sandbox/wall-alpha.png" \
    > "$THEME_ROOT/profiles/alpha/profile.json"
printf '{"accent":"#112233"}\n' > "$THEME_ROOT/profiles/alpha/look.json"
printf 'background_opacity 1.0\n' > "$THEME_ROOT/profiles/alpha/kitty-look.conf"
printf '{"label":"Beta","mode":"light","wallpaper":"%s/missing.png"}\n' "$sandbox" \
    > "$THEME_ROOT/profiles/beta/profile.json"
# not-a-profile has no profile.json and must be ignored

# --- list: only real profiles, none current ---------------------------------
check "list shows only dirs with profile.json" \
    "  alpha
  beta" \
    "$("$THEME_BIN" list)"

# --- get: nothing current yet ------------------------------------------------
"$THEME_BIN" get >/dev/null 2>&1
check "get exits 1 with no current profile" "1" "$?"

# --- set unknown profile -----------------------------------------------------
"$THEME_BIN" set nope >/dev/null 2>&1
check "set unknown profile fails" "1" "$?"
check "failed set leaves no current link" "absent" \
    "$([ -L "$THEME_ROOT/current" ] && echo present || echo absent)"

# --- set alpha ---------------------------------------------------------------
: > "$STUB_LOG"
out=$("$THEME_BIN" set alpha)
check "set alpha reports switch" "theme: switched to alpha" "$out"
check "current resolves to alpha" "alpha" "$("$THEME_BIN" get)"
check "symlink is relative" "profiles/alpha" "$(readlink "$THEME_ROOT/current")"
check "noctalia called in order: mode, wallpaper, templates" \
    "msg theme-mode-set dark
msg wallpaper-set $sandbox/wall-alpha.png
msg templates-apply" \
    "$(cat "$STUB_LOG")"

# --- set alpha again (idempotent re-apply) -----------------------------------
: > "$STUB_LOG"
out=$("$THEME_BIN" set alpha)
check "re-set reports re-apply" "theme: alpha already current, re-applying" "$out"
check "re-set still applies to noctalia" "3" "$(wc -l < "$STUB_LOG" | tr -d ' ')"
check "current still alpha" "alpha" "$("$THEME_BIN" get)"

# --- set beta: missing wallpaper is a warning, not a failure -----------------
: > "$STUB_LOG"
"$THEME_BIN" set beta >/dev/null 2>"$sandbox/err"
check "set with missing wallpaper succeeds" "0" "$?"
check "missing wallpaper warned" "1" \
    "$(grep -c 'wallpaper not found' "$sandbox/err")"
check "wallpaper-set skipped when file missing" "0" \
    "$(grep -c 'wallpaper-set' "$STUB_LOG")"
check "mode still applied for beta" "1" \
    "$(grep -c 'theme-mode-set light' "$STUB_LOG")"
check "list marks beta current" \
    "  alpha
* beta" \
    "$("$THEME_BIN" list)"

# --- nvim sync ----------------------------------------------------------------
# alpha set nvim_theme=everforest; beta (no nvim_theme) must leave it alone.
check "chadrc rewritten by alpha, untouched by beta" \
    "M.ui = {theme = 'everforest'}" "$(cat "$THEME_CHADRC")"

# --- manifest ------------------------------------------------------------------
check "manifest emits valid JSON with accent joined in" \
    "alpha|Alpha|dark|#112233" \
    "$("$THEME_BIN" manifest | jq -r '.[0] | [.name,.label,.mode,.accent] | join("|")')"
check "manifest covers every profile" "2" "$("$THEME_BIN" manifest | jq length)"
check "manifest default accent is white" "#ffffff" \
    "$("$THEME_BIN" manifest | jq -r '.[1].accent')"

# --- hyprctl reload fired on every set ---------------------------------------
check "hyprctl reload called on each set" "reload" "$(sort -u "$HYPR_LOG")"

# --- thumbnails ----------------------------------------------------------------
check "thumb generated for profile with wallpaper" "1" \
    "$([ -f "$THEME_ROOT/state/thumbs/alpha.png" ] && echo 1 || echo 0)"
check "no thumb for profile with missing wallpaper" "0" \
    "$([ -f "$THEME_ROOT/state/thumbs/beta.png" ] && echo 1 || echo 0)"
check "manifest carries the thumb path" "$THEME_ROOT/state/thumbs/alpha.png" \
    "$("$THEME_BIN" manifest | jq -r '.[0].thumb')"
check "manifest thumb empty when absent" "" \
    "$("$THEME_BIN" manifest | jq -r '.[1].thumb')"
thumb_mtime_1=$(stat -c %Y "$THEME_ROOT/state/thumbs/alpha.png")
"$THEME_BIN" thumbs
check "thumbs are cached (no regeneration when fresh)" "$thumb_mtime_1" \
    "$(stat -c %Y "$THEME_ROOT/state/thumbs/alpha.png")"

# --- kitty look ----------------------------------------------------------------
# beta was set last and has no kitty-look.conf: baseline must be restored
check "kitty look resets to baseline for plain profiles" "1" \
    "$(grep -c 'background_opacity 0.96' "$THEME_KITTY_LOOK")"
"$THEME_BIN" set alpha >/dev/null 2>&1
check "kitty look publishes profile fragment" "background_opacity 1.0" \
    "$(cat "$THEME_KITTY_LOOK")"
"$THEME_BIN" set beta >/dev/null 2>&1   # restore beta as current for later checks

# --- look state publishing ---------------------------------------------------
# Published state is always defaults ⊕ profile overrides, so keys can never
# leak from one profile into the next (JsonAdapter keeps stale keys otherwise).
printf '{"accent":"#5f97dd","flat":false,"bar":"badges"}\n' > "$THEME_ROOT/look-defaults.json"
"$THEME_BIN" set alpha >/dev/null 2>&1
check "look state merges profile over defaults" "#112233|false|badges" \
    "$(jq -r '[.accent, (.flat|tostring), .bar] | join("|")' "$THEME_ROOT/state/look.json")"
"$THEME_BIN" set beta >/dev/null 2>&1
check "profile without look.json resets state to defaults" "#5f97dd" \
    "$(jq -r '.accent' "$THEME_ROOT/state/look.json")"
check "no temp files left behind" "0" \
    "$(find "$THEME_ROOT/state" -name '.look.tmp.*' | wc -l | tr -d ' ')"

# --- atomicity: current is never dangling mid-swap (spot check) --------------
check "current link target exists after swaps" "1" \
    "$([ -f "$THEME_ROOT/current/profile.json" ] && echo 1 || echo 0)"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
