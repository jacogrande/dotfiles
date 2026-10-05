# no_ui kitten: hot-reload tab_bar.py without restarting kitty.
#   kitty @ kitten reload-tab-bar.py
# kitty imports the custom tab bar module once per process (run_once), so a
# plain config reload (SIGUSR1) never picks up edits to tab_bar.py.

def main(args):
    pass


def handle_result(args, answer, target_window_id, boss):
    from kitty import tab_bar as tb
    tb.load_custom_draw_tab_module.clear_cached()
    tb.load_custom_draw_tab.clear_cached()
    func = tb.load_custom_draw_tab()
    n = 0
    for tm in boss.os_window_map.values():
        tm.tab_bar.draw_func = func
        tm.mark_tab_bar_dirty()
        n += 1
    return f"reloaded tab_bar.py in {n} os windows"


handle_result.no_ui = True
