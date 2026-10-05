#!/bin/bash
# Marks the kitty window this agent runs in with a state the sidebar
# (tab_bar.py) renders as a colored / animated pill. Called from Claude Code
# and Codex hooks; the tab title itself is never touched.
#
#   agent-tab-state.sh working   # agent is busy        -> spinner glyph
#   agent-tab-state.sh input     # agent needs the user -> pulsing attention pill
#   agent-tab-state.sh done      # turn finished        -> check glyph
#   agent-tab-state.sh clear     # session ended        -> plain tab
#
# Silently no-ops outside kitty. Hook stdin (JSON) is ignored.

set -u
state="${1:-}"
[ -n "${KITTY_LISTEN_ON:-}" ] && [ -n "${KITTY_WINDOW_ID:-}" ] || exit 0
command -v kitty >/dev/null 2>&1 || exit 0

case "$state" in
    working|input|done) var="agent_state=$state" ;;
    clear) var="agent_state" ;;   # bare name unsets it
    *) echo "usage: agent-tab-state.sh <working|input|done|clear>" >&2; exit 0 ;;
esac

kitty @ --to "$KITTY_LISTEN_ON" set-user-vars --match "id:$KITTY_WINDOW_ID" "$var" </dev/null >/dev/null 2>&1 || true
exit 0
