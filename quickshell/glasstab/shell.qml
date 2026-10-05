// glasstab — a macOS-style Cmd+Tab app switcher for Hyprland, in Quickshell.
//
// One icon per APPLICATION (windows grouped by class, most-recently-used
// order). Hold Cmd: Hyprland's Super+Tab bind calls `ipc call switcher next`
// to open/advance; releasing Cmd is detected here (exclusive keyboard) and
// commits focus to the selected app's most recent window.
//
// Companion pieces:
//   binds.lua      : Super+Tab / Super+Shift+Tab -> qs ipc calls
//   windowrules.lua: layerrule blur + ignore_alpha on the "glasstab" namespace
//   Cmd+`          : NOT here — xremap + cycle-same-app.sh cycles in-app windows
//
// Design language: white glass slab over compositor blur, rounded pockets,
// sliding selection square — matches the kitty/hyprshell/noctalia glass look.

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

ShellRoot {
    id: root

    // ---- model -------------------------------------------------------------
    property var apps: []          // [{ cls, icon, address }] in MRU order
    property int selected: 0
    property bool active: false
    property int pendingSteps: 0   // steps requested while clients query runs
    property bool pendingOpen: false

    readonly property int iconSize: 72
    readonly property int pocketPad: 15
    readonly property int cell: iconSize + pocketPad * 2
    readonly property int gap: 12
    readonly property int slabPadH: 26
    readonly property int slabPadV: 20

    // look tokens from the active theme profile; published by `theme set`,
    // watched live. Defaults keep the original pure-glass look.
    readonly property color pocketAccent: glasstabTheme.accent
    readonly property bool  flat: glasstabTheme.flat
    readonly property real  slabRadius: glasstabTheme.radius >= 0 ? glasstabTheme.radius : 28
    readonly property real  pocketRadius: glasstabTheme.radius >= 0 ? glasstabTheme.radius : 22
    FileView {
        path: Quickshell.env("HOME") + "/.config/themes/state/look.json"
        watchChanges: true
        onFileChanged: reload()
        adapter: JsonAdapter {
            id: glasstabTheme
            property string accent: "#ffffff"
            property string surface: "#fbfcfe"
            property bool   flat: false
            property real   radius: -1
            property real   borderWidth: 1
            property string borderColor: ""
            property real   shadowX: 0
            property real   shadowY: 3
            property real   shadowBlur: 14
            property string shadowColor: "#472b2e3b"
        }
    }

    function iconFor(cls) {
        // Steam games: class is steam_app_<appid>, icon is steam_icon_<appid>
        // in hicolor (installed by Steam), but no desktop entry carries the
        // class as its id, so heuristicLookup can't bridge the two.
        const steam = /^steam_app_(\d+)$/.exec(cls);
        if (steam) {
            const sp = Quickshell.iconPath("steam_icon_" + steam[1], true);
            if (sp !== "") return sp;
        }
        let entry = DesktopEntries.heuristicLookup(cls);
        // reverse-DNS classes (md.obsidian.Obsidian, org.foo.Bar): the desktop
        // entry is usually named after one trailing segment, so retry with each
        if (!entry && cls.indexOf(".") !== -1) {
            const parts = cls.split(".");
            for (let i = parts.length - 1; i >= 0 && !entry; i--)
                entry = DesktopEntries.heuristicLookup(parts[i]);
        }
        // no desktop entry: many apps ship a theme icon named after their
        // class (teams-for-linux, spotify, ...) — try that before giving up
        if (!entry) {
            const direct = Quickshell.iconPath(cls, true) || Quickshell.iconPath(cls.toLowerCase(), true);
            if (direct !== "") return direct;
        }
        const name = (entry && entry.icon) ? entry.icon : "application-x-executable";
        const p = Quickshell.iconPath(name, true);
        return p !== "" ? p : Quickshell.iconPath("application-x-executable");
    }

    function loadClients(json) {
        let clients;
        try { clients = JSON.parse(json); } catch (e) { return; }
        const usable = clients
            .filter(c => c.mapped && !String(c.workspace.name).startsWith("special"))
            .sort((a, b) => a.focusHistoryID - b.focusHistoryID);
        const seen = {};
        const grouped = [];
        for (const c of usable) {
            if (seen[c.class]) continue;
            seen[c.class] = true;
            grouped.push({ cls: c.class, icon: iconFor(c.class), address: c.address });
        }
        if (grouped.length === 0) { apps = []; active = false; commitOnLoad = false; return; }

        // stable row: running apps keep their slot, new apps append at the end
        // (grouped is MRU-sorted, so grouped[0] = current app, [1] = previous)
        let order = knownOrder.filter(c => grouped.some(g => g.cls === c));
        for (const g of grouped)
            if (order.indexOf(g.cls) === -1) order.push(g.cls);
        knownOrder = order;
        apps = order.map(c => grouped.find(g => g.cls === c));

        // highlight starts on the PREVIOUS app (macOS quick-swap), at its slot;
        // backward opens start one left of the current app instead
        let start;
        if (pendingBack) {
            start = apps.findIndex(a => a.cls === grouped[0].cls) - 1;
        } else {
            const prev = grouped.length > 1 ? grouped[1].cls : grouped[0].cls;
            start = apps.findIndex(a => a.cls === prev);
        }
        start = (((start + pendingSteps) % apps.length) + apps.length) % apps.length;
        selected = start;
        pendingSteps = 0;
        pendingBack = false;
        if (commitOnLoad) {
            // Cmd was released before we even mapped: quick-tap — swap apps
            // instantly without flashing the UI, like a fast macOS Cmd+Tab
            commitOnLoad = false;
            focusSelected();
            dismiss();
            return;
        }
        active = true;
    }

    property bool commitOnLoad: false

    function focusSelected() {
        if (apps.length > 0) {
            Quickshell.execDetached(["hyprctl", "dispatch",
                `hl.dsp.focus({ window = "address:${apps[selected].address}" })`]);
        }
    }

    function refresh() { clientsProc.running = true; }

    // session-stable slot order (classes); survives open/close, resets with daemon
    property var knownOrder: []
    property bool pendingBack: false

    function step(dir) {
        if (!active) {
            if (pendingOpen) { pendingSteps += dir; return; }
            pendingOpen = true;
            pendingBack = dir < 0;
            pendingSteps = 0;
            refresh();
        } else if (apps.length > 0) {
            selected = (((selected + dir) % apps.length) + apps.length) % apps.length;
        }
    }

    // ---- keyboard stream: the single ordered source of truth ---------------
    // A persistent libinput subscription delivers every key event in kernel
    // order. Hold-state is tracked directly instead of inferred from racing
    // one-shot IPC processes — this is what makes release detection reliable.
    property bool metaDown: false
    property bool shiftDown: false

    function handleKey(line) {
        if (line.indexOf("KEYBOARD_KEY") === -1) return;
        const pressed = line.indexOf(" pressed") !== -1;
        if (line.indexOf("KEY_LEFTMETA") !== -1 || line.indexOf("KEY_RIGHTMETA") !== -1) {
            metaDown = pressed;
            if (!pressed) commit();       // Cmd up = commit, whatever else is held
        } else if (line.indexOf("KEY_LEFTSHIFT") !== -1 || line.indexOf("KEY_RIGHTSHIFT") !== -1) {
            shiftDown = pressed;
        } else if (line.indexOf("KEY_TAB") !== -1 && pressed && metaDown) {
            step(shiftDown ? -1 : 1);
        } else if (line.indexOf("KEY_ESC") !== -1 && pressed && active) {
            dismiss();
        }
    }

    Process {
        id: keyStream
        command: ["libinput", "debug-events", "--show-keycodes"]
        running: true
        stdout: SplitParser {
            onRead: (line) => root.handleKey(line)
        }
        onExited: streamRespawn.restart()
    }
    Timer {
        id: streamRespawn
        interval: 3000
        onTriggered: keyStream.running = true
    }

    function commit() {
        if (active) {
            focusSelected();
            dismiss();
        } else if (pendingOpen) {
            // release arrived while the clients query was still in flight
            commitOnLoad = true;
        } else {
            dismiss();  // Cmd release with nothing open: no-op reset
        }
    }

    function dismiss() {
        active = false;
        pendingOpen = false;
        pendingSteps = 0;
        pendingBack = false;
    }

    // backdrop only appears after a short hold (quick taps never trigger the
    // dim/blur), and stays mapped a beat past dismissal so its fade-out shows
    property bool backdropMapped: false
    onActiveChanged: {
        if (active) {
            backdropDelay.restart();
        } else {
            backdropDelay.stop();
            backdropUnmap.restart();
        }
    }
    Timer {
        id: backdropDelay
        interval: 180
        onTriggered: if (root.active) root.backdropMapped = true
    }
    Timer {
        id: backdropUnmap
        interval: 240
        onTriggered: if (!root.active) root.backdropMapped = false
    }

    Process {
        id: clientsProc
        command: ["hyprctl", "-j", "clients"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.pendingOpen = false;
                root.loadClients(text);
            }
        }
    }

    // ---- control surface ---------------------------------------------------
    IpcHandler {
        target: "switcher"
        function next(): void { root.step(1); }
        function prev(): void { root.step(-1); }
        function cancel(): void { root.dismiss(); }
        function commit(): void { root.commit(); }
    }

    // ---- UI ----------------------------------------------------------------

    // barely-there dimming sheet behind the slab; blur comes from its
    // layerrule. Declared before the slab window so it stacks underneath.
    PanelWindow {
        id: backdrop
        visible: root.backdropMapped
        color: "transparent"
        anchors { top: true; bottom: true; left: true; right: true }
        exclusionMode: ExclusionMode.Ignore
        // Top layer: always stacks beneath the Overlay-layer slab, no matter
        // that the delayed backdrop maps later
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "glasstab-backdrop"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        mask: Region {}   // empty input region: clicks pass straight through

        Rectangle {
            anchors.fill: parent
            color: "black"
            // keyed to backdropMapped (not active) so the fade-in starts at
            // map time — otherwise the delayed map would appear fully dimmed
            opacity: root.backdropMapped && root.active ? 0.10 : 0
            Behavior on opacity {
                NumberAnimation { duration: 190; easing.type: Easing.OutCubic }
            }
        }
    }

    PanelWindow {
        id: panel
        visible: root.active
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "glasstab"
        WlrLayershell.keyboardFocus: root.active
            ? WlrKeyboardFocus.Exclusive
            : WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore
        // unanchored layer surface -> compositor centers it
        implicitWidth: slab.width
        implicitHeight: slab.height

        Item {
            id: keyCatcher
            anchors.fill: parent
            focus: true

            // re-assert focus on every show — visibility cycles can drop it,
            // which would silently kill the in-window release detection
            Connections {
                target: panel
                function onVisibleChanged() {
                    if (panel.visible) keyCatcher.forceActiveFocus();
                }
            }

            Keys.onPressed: (event) => {
                switch (event.key) {
                case Qt.Key_Escape:
                    root.dismiss(); event.accepted = true; break;
                // fallbacks — normally the compositor binds feed us via IPC
                case Qt.Key_Tab:
                    root.step(1); event.accepted = true; break;
                case Qt.Key_Backtab:
                case Qt.Key_QuoteLeft:
                    root.step(-1); event.accepted = true; break;
                }
            }
            Keys.onReleased: (event) => {
                if (event.key === Qt.Key_Super_L
                        || event.key === Qt.Key_Super_R
                        || event.key === Qt.Key_Meta) {
                    root.commit();
                    event.accepted = true;
                } else if (event.key === Qt.Key_Tab
                        && !(event.modifiers & Qt.MetaModifier)) {
                    // rolling release: Cmd already up, Tab released last
                    root.commit();
                    event.accepted = true;
                }
            }

            Rectangle {
                id: slab
                anchors.centerIn: parent
                width: root.apps.length * root.cell
                       + Math.max(0, root.apps.length - 1) * root.gap
                       + root.slabPadH * 2
                height: root.cell + root.slabPadV * 2
                radius: root.slabRadius
                color: root.flat ? glasstabTheme.surface : Qt.rgba(1, 1, 1, 0.13)
                border.width: glasstabTheme.borderWidth
                border.color: root.flat && glasstabTheme.borderColor !== ""
                    ? glasstabTheme.borderColor : Qt.rgba(1, 1, 1, 0.18)

                // hard offset shadow, only in flat (brutalist) looks
                Rectangle {
                    visible: root.flat
                    z: -1
                    x: glasstabTheme.shadowX
                    y: glasstabTheme.shadowY
                    width: parent.width
                    height: parent.height
                    radius: parent.radius
                    color: glasstabTheme.shadowColor
                }

                // gentle settle-in on top of the compositor's popin
                opacity: root.active ? 1 : 0
                scale: root.active ? 1 : 0.94
                Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                Behavior on scale   { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }

                // sliding selection pocket, macOS style
                Rectangle {
                    id: highlight
                    width: root.cell
                    height: root.cell
                    radius: root.pocketRadius
                    x: root.slabPadH + root.selected * (root.cell + root.gap)
                    anchors.verticalCenter: parent.verticalCenter
                    color: Qt.alpha(Qt.lighter(root.pocketAccent, 1.35), 0.30)
                    border.width: 1
                    border.color: Qt.alpha(root.pocketAccent, 0.50)
                    visible: root.apps.length > 0
                    Behavior on x {
                        NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                    }
                }

                Row {
                    x: root.slabPadH
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: root.gap
                    Repeater {
                        model: root.apps
                        delegate: Item {
                            required property var modelData
                            required property int index
                            width: root.cell
                            height: root.cell
                            Image {
                                anchors.centerIn: parent
                                width: root.iconSize
                                height: root.iconSize
                                sourceSize.width: root.iconSize * 2
                                sourceSize.height: root.iconSize * 2
                                source: modelData.icon
                                asynchronous: true
                            }
                            // macOS-style pointer support: hovering slides the
                            // selection pocket here, clicking commits to it
                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: root.selected = index
                                onClicked: { root.selected = index; root.commit(); }
                            }
                        }
                    }
                }
            }
        }
    }
}
