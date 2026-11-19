#!/usr/bin/env python3
"""Apply custom Vivaldi keyboard shortcuts to the profile's Preferences.

Vivaldi keeps its whole shortcut table in the `vivaldi.actions` pref (a
one-element list holding {COMMAND: {"shortcuts": [...]}}). We start from the
user's current table (or Vivaldi's Linux defaults), apply SHORTCUTS, and
strip each key combo from any other command so nothing double-fires.

Vivaldi rewrites Preferences on exit, so it must be closed while this runs.

Keys are written as Vivaldi sees them *after* xremap, i.e. Cmd+S arrives as
ctrl+s (see xremap/config.yml).
"""
import json
import os
import shutil
import sys

PROFILE = os.path.expanduser(os.environ.get("VIVALDI_PROFILE", "~/.config/vivaldi/Default"))
DEFS = "/opt/vivaldi/resources/vivaldi/prefs_definitions.json"

SHORTCUTS = {
    # Cmd+S: Arc-style sidebar toggle — tab bar hides and peeks on hover at the edge
    "COMMAND_TOGGLE_AUTO_HIDE_TAB_BAR": ["ctrl+s"],
    # Cmd+Shift+S: Save Page As (was ctrl+s; ctrl+shift+s was Status Bar)
    "COMMAND_SAVE_PAGE": ["ctrl+shift+s"],
}


def profile_in_use() -> bool:
    # SingletonLock -> "<host>-<pid>", present while a browser owns the profile
    lock = os.path.join(os.path.dirname(PROFILE), "SingletonLock")
    try:
        pid = int(os.readlink(lock).rsplit("-", 1)[1])
    except (OSError, ValueError, IndexError):
        return False
    return os.path.exists(f"/proc/{pid}")


def main() -> int:
    if profile_in_use():
        print("Vivaldi is running — quit it first (it rewrites Preferences on exit).", file=sys.stderr)
        return 1

    prefs_path = os.path.join(PROFILE, "Preferences")
    with open(prefs_path) as f:
        prefs = json.load(f)
    viv = prefs.setdefault("vivaldi", {})

    if viv.get("actions"):
        table = viv["actions"][0]
    else:
        with open(DEFS) as f:
            actions = json.load(f)["vivaldi"]["actions"]
        table = (actions.get("default_linux") or actions["default"])[0]
    table = json.loads(json.dumps(table))  # deep copy

    claimed = {k for keys in SHORTCUTS.values() for k in keys}
    for cmd, entry in table.items():
        if cmd in SHORTCUTS:
            continue
        old = entry.get("shortcuts", [])
        new = [k for k in old if k not in claimed]
        if new != old:
            print(f"  unbound {sorted(set(old) - set(new))} from {cmd}")
            entry["shortcuts"] = new
    for cmd, keys in SHORTCUTS.items():
        table.setdefault(cmd, {})["shortcuts"] = keys
        print(f"  {cmd} = {keys}")

    viv["actions"] = [table]
    shutil.copy2(prefs_path, prefs_path + ".bak-shortcuts")
    with open(prefs_path, "w") as f:
        json.dump(prefs, f, separators=(",", ":"))
    print(f"Wrote {prefs_path} (backup: Preferences.bak-shortcuts)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
