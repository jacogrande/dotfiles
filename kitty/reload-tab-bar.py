# no_ui kitten: hot-reload tab_bar.py without restarting kitty.
#   kitty @ kitten reload-tab-bar.py
# kitty imports the custom tab bar module once per process (run_once), so a
# plain config reload (SIGUSR1) never picks up edits to tab_bar.py.

def main(args):
    pass


def handle_result(args, answer, target_window_id, boss):
    from kitty import tab_bar as tb
    # The module being replaced keeps its repeating timers (clock refresh, agent
    # animation) unless they are removed here: each reload used to leave another
    # pair firing forever, and after a handful kitty spent a whole core redrawing.
    import gc, types
    from kitty.fast_data_types import remove_timer
    seen = set()
    for o in gc.get_objects():
        if isinstance(o, types.FunctionType) and o.__name__ == '_agent_tick_cb' and id(o.__globals__) not in seen:
            g = o.__globals__
            seen.add(id(g))
            for name in ('_agent_timer', 'timer_id'):
                if g.get(name) is not None:
                    remove_timer(g[name])
                    g[name] = None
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
