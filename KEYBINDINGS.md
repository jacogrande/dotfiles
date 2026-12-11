# macOS-style keybindings (Linux / Hyprland)

Cmd = the Super key (on a Mac keyboard it's already in the right place).
Three layers make this work:

1. **xremap** (`xremap/config.yml`) — translates Cmd+key → Ctrl+key for GUI
   apps so Vivaldi, Dolphin, etc. answer to Mac muscle memory. kitty is
   excluded (it maps cmd natively; Ctrl+C stays SIGINT).
2. **Hyprland** (`~/.config/hypr/config/binds.lua`) — keeps only the Cmd
   combos macOS itself owns; everything else moved to Cmd+Alt / Cmd+Ctrl.
3. **kitty + zsh** — cmd/option text navigation inside the terminal.

## Everyday (any app)

| Keys | Action |
|---|---|
| `Cmd+C / V / X / A / Z` | copy / paste / cut / select all / undo |
| `Cmd+T / W / N` | new tab / close / new window |
| `Cmd+F / L / R / S / O / P` | find / URL bar / reload / save / open / print (Vivaldi: see below) |
| `Cmd+1…9` | switch tabs |
| `Cmd+←/→`, `Cmd+↑/↓` | line start/end, document top/bottom |
| `Option+←/→` | jump by word |
| `Cmd+Backspace`, `Option+Backspace` | delete line / word |
| `Cmd+[ / ]` | back / forward |
| `Cmd+.` | cancel (Esc) |

## System (Hyprland)

| Keys | Action |
|---|---|
| `Cmd+Space` | launcher (Spotlight) |
| `Ctrl+Cmd+Space` | emoji picker |
| `Cmd+Shift+Space` | new Vivaldi window |
| `Cmd+Tab` / `Cmd+Shift+Tab` | app switcher (glasstab: one icon per app, release Cmd to commit) |
| `` Cmd+` `` | cycle windows of the active app |
| `` Cmd+` `` / `Alt+Tab` | cycle windows |
| `Cmd+Q` | close window |
| `Cmd+H` / `Cmd+Alt+H` | hide window / reveal hidden |
| `Cmd+,` | settings |
| `Ctrl+←/→` (or `Ctrl+Cmd+←/→`) | previous / next workspace (Spaces) |
| `Ctrl+↑` | window switcher (Mission Control) |
| `Ctrl+Cmd+↓` | next empty workspace |
| `Cmd+Shift+1…3` | workspace n (this monitor) |
| `Cmd+Alt+1…3` | workspace n (absolute) |
| `Cmd+Ctrl+3 / 4` | screenshot full / region |
| `Cmd+Shift+scroll` | page zoom in the focused app (sends Ctrl+= / Ctrl+-) |
| `Ctrl+Cmd+F` / `Ctrl+Cmd+M` | fullscreen / maximize |
| `Ctrl+Cmd+Q` | lock screen |
| `Cmd+Escape` | force-kill (click a window) |
| `Cmd+Alt+Space` | toggle floating |
| `Cmd+Alt+←→↑↓` | focus window in direction |
| `Cmd+Shift+]` / `Cmd+Shift+[` | next / previous window on this workspace (like kitty `Cmd+]`/`[` for panes) |
| `Cmd+Alt+Shift+←→↑↓` | move window in direction |
| `Ctrl+Cmd+Shift+←/→` | send window to prev/next workspace |
| `Ctrl+Cmd+Shift+1…3` | send window to workspace n (this monitor) |

## Launchers & panels (`Cmd+Alt+…`)

| Keys | Action |
|---|---|
| `Cmd+Shift+Return` | terminal (kitty) |
| `Cmd+Alt+B / E / T / C` | browser / files / editor / calculator |
| `Cmd+Alt+V` | clipboard history |
| `Cmd+Alt+A` | notifications |
| `Cmd+Alt+X` | control center |
| `Cmd+Alt+W` | wallpaper picker |
| `Cmd+Ctrl+T` | theme wheel — hold Cmd + point, release to commit; quick tap pins it open (click/Enter commits, Esc dismisses); tap T again while held to rotate |
| `Cmd+Alt+P` | color picker |
| `Cmd+Alt+Escape` | session panel (logout/reboot) |
| `Cmd+Alt++ / -` | screen zoom |

## Vivaldi

Applied by `vivaldi/set-shortcuts.py` (quit Vivaldi first; it rewrites
Preferences on exit). Keys go through xremap, so Cmd+S reaches Vivaldi as Ctrl+S.

| Keys | Action |
|---|---|
| `Cmd+S` | toggle sidebar (auto-hide tab bar; it peeks when you hover the edge, like Arc) |
| `Cmd+Shift+S` | save page as… |

Workspace bookmarks (`vivaldi/mods/workspace-bookmarks.js`, installed by
`vivaldi/install.sh`): a pinned section above the tabs showing the active
workspace's bookmarks (stored in Other bookmarks › Workspaces › <name>).
Drag a tab or link onto it to bookmark; click to focus/open, middle-click for
a background tab, double-click a title to rename, × to remove, drag to reorder.

## Terminal (kitty)

| Keys | Action |
|---|---|
| `Cmd+T` / `Cmd+W` | new tab / close |
| `Cmd+1…9` | go to tab |
| `Cmd+C / V` | copy / paste |
| `Cmd+←/→`, `Cmd+Backspace` | line start / end / kill line |
| `Option+←/→` | word jump |
| `Cmd+Enter` / `Ctrl+Shift+Enter` | new pane |
| `Cmd+] / [` | next / previous pane |
| `Cmd+R` | resize pane (arrows, then Esc) |

## Setup (new machine)

```bash
paru -S xremap-hypr-bin
sudo gpasswd -a $USER input
echo 'KERNEL=="uinput", GROUP="input", TAG+="uaccess"' | sudo tee /etc/udev/rules.d/99-xremap.rules
ln -s ~/.config/dotfiles/xremap ~/.config/xremap
# xremap starts from Hyprland's autostart.lua; re-login after the group change
```
