# pyright: reportMissingImports=false
import os
import re
from datetime import datetime
from kitty.boss import get_boss
from kitty.fast_data_types import Screen, add_timer, get_options
from kitty.utils import color_as_int
from kitty.tab_bar import (
    DrawData,
    ExtraData,
    Formatter,
    TabBarData,
    apply_title_template,
    as_rgb,
    draw_attributed_string,
    powerline_symbols,
    draw_title,
)

opts = get_options()


def _color(c, fallback):
    # color16+ have no kitty defaults: at boot, before the noctalia theme
    # template lands, they are None and would crash the whole module (kitty
    # then silently falls back to its default tab bar).
    return as_rgb(color_as_int(c if c is not None else fallback))


icon_fg = _color(opts.color16, opts.foreground)
icon_bg = _color(opts.color8, opts.background)
bat_text_color = _color(opts.color15, opts.foreground)
clock_color = _color(opts.color15, opts.foreground)
date_color = _color(opts.color8, opts.background)
SEPARATOR_SYMBOL, SOFT_SEPARATOR_SYMBOL = ("", "")
RIGHT_MARGIN = 1
REFRESH_TIME = 1
ICON = "  "
UNPLUGGED_ICONS = {
    10: "",
    20: "",
    30: "",
    40: "",
    50: "",
    60: "",
    70: "",
    80: "",
    90: "",
    100: "",
}
PLUGGED_ICONS = {
    1: "",
}
UNPLUGGED_COLORS = {
    15: as_rgb(color_as_int(opts.color1)),
    16: as_rgb(color_as_int(opts.color15)),
}
PLUGGED_COLORS = {
    15: as_rgb(color_as_int(opts.color1)),
    16: as_rgb(color_as_int(opts.color6)),
    99: as_rgb(color_as_int(opts.color6)),
    100: as_rgb(color_as_int(opts.color2)),
}


def _draw_icon(screen: Screen, index: int) -> int:
    if index != 1:
        return 0
    fg, bg = screen.cursor.fg, screen.cursor.bg
    screen.cursor.fg = icon_fg
    screen.cursor.bg = icon_bg
    screen.draw(ICON)
    screen.cursor.fg, screen.cursor.bg = fg, bg
    screen.cursor.x = len(ICON)
    return screen.cursor.x


def _draw_left_status(
    draw_data: DrawData,
    screen: Screen,
    tab: TabBarData,
    before: int,
    max_title_length: int,
    index: int,
    is_last: bool,
    extra_data: ExtraData,
) -> int:
    if screen.cursor.x >= screen.columns - right_status_length:
        return screen.cursor.x
    tab_bg = screen.cursor.bg
    tab_fg = screen.cursor.fg
    default_bg = as_rgb(int(draw_data.default_bg))
    if extra_data.next_tab:
        next_tab_bg = as_rgb(draw_data.tab_bg(extra_data.next_tab))
        needs_soft_separator = next_tab_bg == tab_bg
    else:
        next_tab_bg = default_bg
        needs_soft_separator = False
    if screen.cursor.x <= len(ICON):
        screen.cursor.x = len(ICON)
    screen.draw(" ")
    screen.cursor.bg = tab_bg
    draw_title(draw_data, screen, tab, index)
    if not needs_soft_separator:
        screen.draw(" ")
        screen.cursor.fg = tab_bg
        screen.cursor.bg = next_tab_bg
        screen.draw(SEPARATOR_SYMBOL)
    else:
        prev_fg = screen.cursor.fg
        if tab_bg == tab_fg:
            screen.cursor.fg = default_bg
        elif tab_bg != default_bg:
            c1 = draw_data.inactive_bg.contrast(draw_data.default_bg)
            c2 = draw_data.inactive_bg.contrast(draw_data.inactive_fg)
            if c1 < c2:
                screen.cursor.fg = default_bg
        screen.draw(" " + SOFT_SEPARATOR_SYMBOL)
        screen.cursor.fg = prev_fg
    end = screen.cursor.x
    return end


def _draw_right_status(screen: Screen, is_last: bool, cells: list) -> int:
    if not is_last:
        return 0
    draw_attributed_string(Formatter.reset, screen)
    screen.cursor.x = screen.columns - right_status_length
    screen.cursor.fg = 0
    for color, status in cells:
        screen.cursor.fg = color
        screen.draw(status)
    screen.cursor.bg = 0
    return screen.cursor.x


def _redraw_tab_bar(_):
    tm = get_boss().active_tab_manager
    if tm is not None:
        tm.mark_tab_bar_dirty()


def get_battery_cells() -> list:
    try:
        with open("/sys/class/power_supply/BAT0/status", "r") as f:
            status = f.read()
        with open("/sys/class/power_supply/BAT0/capacity", "r") as f:
            percent = int(f.read())
        if status == "Discharging\n":
            # TODO: declare the lambda once and don't repeat the code
            icon_color = UNPLUGGED_COLORS[
                min(UNPLUGGED_COLORS.keys(), key=lambda x: abs(x - percent))
            ]
            icon = UNPLUGGED_ICONS[
                min(UNPLUGGED_ICONS.keys(), key=lambda x: abs(x - percent))
            ]
        elif status == "Not charging\n":
            icon_color = UNPLUGGED_COLORS[
                min(UNPLUGGED_COLORS.keys(), key=lambda x: abs(x - percent))
            ]
            icon = PLUGGED_ICONS[
                min(PLUGGED_ICONS.keys(), key=lambda x: abs(x - percent))
            ]
        else:
            icon_color = PLUGGED_COLORS[
                min(PLUGGED_COLORS.keys(), key=lambda x: abs(x - percent))
            ]
            icon = PLUGGED_ICONS[
                min(PLUGGED_ICONS.keys(), key=lambda x: abs(x - percent))
            ]
        percent_cell = (bat_text_color, str(percent) + "% ")
        icon_cell = (icon_color, icon)
        return [percent_cell, icon_cell]
    except FileNotFoundError:
        return []


timer_id = None
right_status_length = -1

def draw_tab_horizontal(
    draw_data: DrawData,
    screen: Screen,
    tab: TabBarData,
    before: int,
    max_title_length: int,
    index: int,
    is_last: bool,
    extra_data: ExtraData,
) -> int:
    global timer_id
    global right_status_length
    if timer_id is None:
        timer_id = add_timer(_redraw_tab_bar, REFRESH_TIME, True)
    clock = datetime.now().strftime(" %H:%M")
    date = datetime.now().strftime(" %d.%m.%Y")
    cells = get_battery_cells()
    cells.append((clock_color, clock))
    cells.append((date_color, date))
    right_status_length = RIGHT_MARGIN
    for cell in cells:
        right_status_length += len(str(cell[1]))

    _draw_icon(screen, index)
    _draw_left_status(
        draw_data,
        screen,
        tab,
        before,
        max_title_length,
        index,
        is_last,
        extra_data,
    )
    _draw_right_status(
        screen,
        is_last,
        cells,
    )
    return screen.cursor.x


# ---- agent state (set by agent-tab-state.sh via kitty user var `agent_state`) ----
# A tab shows the strongest state among its windows: input > working > done.
AGENT_STATE_RANK = {"input": 3, "working": 2, "done": 1}
AGENT_SPINNER = "◐◓◑◒"
AGENT_INPUT_GLYPH = "●"
AGENT_DONE_GLYPH = "✓"
AGENT_ANIM_INTERVAL = 0.35  # seconds; spinner step and attention pulse
# Claude Code writes its own status glyph into the window title; drop it when
# we have our own state so the two never stack.
AGENT_TITLE_GLYPH_RE = re.compile(r"^[✳◐◓◑◒●✓] ")

agent_attention_bg = _color(opts.color1, opts.foreground)
agent_attention_fg = _color(opts.background, opts.background)
agent_done_fg = _color(opts.color2, opts.foreground)

_agent_tick = 0
_agent_timer = None

# ---- tab label: basename of the active window's cwd, never the process title ----
# Shells, vim and agents all rewrite the window title; we ignore it. A manual
# rename (set_tab_title / cmd+shift+t) still wins. Home shows as "~".
HOME = os.path.expanduser("~")
_last_labels: dict[int, str] = {}


def _tab_label(tab_obj, fallback: str) -> str:
    if tab_obj is None:
        return fallback
    if tab_obj.name:
        return tab_obj.name
    wd = (tab_obj.get_cwd_of_active_window() or "").rstrip("/")
    if not wd:
        return fallback
    if wd == HOME:
        return "~"
    return wd.rsplit("/", 1)[-1]


def _agent_state_for_tab(tab_id: int):
    tab = get_boss().tab_for_id(tab_id)
    if tab is None:
        return None
    best = None
    for w in tab:
        st = w.user_vars.get("agent_state")
        if st in AGENT_STATE_RANK and (best is None or AGENT_STATE_RANK[st] > AGENT_STATE_RANK[best]):
            best = st
    return best


def _agent_tick_cb(_):
    """Repaint a tab bar when something is animated or a tab's cwd label changed."""
    global _agent_tick
    _agent_tick += 1
    for tm in get_boss().os_window_map.values():
        dirty = False
        for tab in tm:
            if any(w.user_vars.get("agent_state") in ("working", "input") for w in tab):
                dirty = True
            label = _tab_label(tab, "")
            if _last_labels.get(tab.id) != label:
                _last_labels[tab.id] = label
                dirty = True
        if dirty:
            tm.mark_tab_bar_dirty()


def draw_tab_vertical(
    draw_data: DrawData,
    screen: Screen,
    tab: TabBarData,
    before: int,
    max_title_length: int,
    index: int,
    is_last: bool,
    extra_data: ExtraData,
) -> int:
    """One full-width powerline pill per row: ' ' + [state glyph] + title padded to fill + ' ' + round cap.

    kitty's built-in powerline drawer caps the title at tab_title_max_length while
    sizing the sidebar at tab_title_max_length + 8, so it can never fill the bar.
    This drawer ignores the cap and pads/truncates to the sidebar width instead.
    """
    global _agent_timer
    if _agent_timer is None:
        _agent_timer = add_timer(_agent_tick_cb, AGENT_ANIM_INTERVAL, True)

    tab_obj = get_boss().tab_for_id(tab.tab_id)
    state = _agent_state_for_tab(tab.tab_id)
    tab_bg = screen.cursor.bg
    tab_fg = screen.cursor.fg
    glyph_fg = tab_fg
    glyph = ""
    title = _tab_label(tab_obj, AGENT_TITLE_GLYPH_RE.sub("", apply_title_template(draw_data, tab, index, 0), count=1))
    if state == "input":
        glyph = AGENT_INPUT_GLYPH
        if _agent_tick % 2 == 0:  # pulse between attention color and the tab's own color
            tab_bg, tab_fg = agent_attention_bg, agent_attention_fg
        glyph_fg = tab_fg
    elif state == "working":
        glyph = AGENT_SPINNER[_agent_tick % len(AGENT_SPINNER)]
    elif state == "done":
        glyph = AGENT_DONE_GLYPH
        glyph_fg = agent_done_fg

    default_bg = as_rgb(int(draw_data.default_bg))
    width = screen.columns
    text_end = width - 2  # leave room for trailing ' ' + separator
    screen.cursor.x = 0
    screen.cursor.bg = tab_bg
    screen.cursor.fg = tab_fg
    screen.draw(" ")
    if glyph:
        screen.cursor.fg = glyph_fg
        screen.draw(glyph + " ")
        screen.cursor.fg = tab_fg
    draw_attributed_string(title, screen)
    screen.cursor.bg = tab_bg
    screen.cursor.fg = tab_fg
    if screen.cursor.x > text_end:
        screen.cursor.x = text_end - 1
        screen.draw("…")
    if screen.cursor.x < text_end:
        screen.draw(" " * (text_end - screen.cursor.x))
    screen.draw(" ")
    screen.cursor.fg = tab_bg
    screen.cursor.bg = default_bg
    screen.draw(powerline_symbols.get(draw_data.powerline_style, (SEPARATOR_SYMBOL, ""))[0])
    return screen.cursor.x


def draw_tab(
    draw_data: DrawData,
    screen: Screen,
    tab: TabBarData,
    before: int,
    max_title_length: int,
    index: int,
    is_last: bool,
    extra_data: ExtraData,
) -> int:
    if draw_data.tab_bar_edge in ("left", "right"):
        return draw_tab_vertical(draw_data, screen, tab, before, max_title_length, index, is_last, extra_data)
    return draw_tab_horizontal(draw_data, screen, tab, before, max_title_length, index, is_last, extra_data)
