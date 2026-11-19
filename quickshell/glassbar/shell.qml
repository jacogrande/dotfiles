// glassbar — an elevated macOS-style menu bar for Hyprland, in Quickshell.
//
// Not one solid strip: a row of floating CLAY badges (see AESTHETIC_GUIDE.md
// §2 — affordances are clay: opaque, strongly colored, puffy; only the
// dropdown menu is glass, on its own blurred layer).
//   left   : home (opens noctalia launcher) · active app + app-options menu
//   center : workspace switcher (pill dots, like the old noctalia widget)
//   right  : clock+date+weather (Oakland) · diagnostics · tray ·
//            network/bluetooth/alerts/volume · power
//
// Companion pieces:
//   windowrules.lua : layerrule blur + ignore_alpha on the "glassbar" namespace
//   autostart.lua   : `qs -c glassbar`; noctalia keeps running for panels
//   diag.sh         : temps + ram probe (sensors -j | jq)
// Noctalia's own bar is hidden at runtime (bar-hide, re-asserted on a timer);
// its launcher / control-center / session panels are opened from our badges.

import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.Pipewire
import Quickshell.Services.SystemTray
import Quickshell.Services.Mpris

ShellRoot {
    id: root

    // ---- design tokens -----------------------------------------------------
    // Defaults below are the Seaglass palette (AESTHETIC_GUIDE.md §4); the
    // active theme profile overrides them via `theme set`, which publishes
    // ~/.config/themes/state/glass-colors.json — watched live by the FileView,
    // so the bar recolors in place with no restart.
    // pastel tones fill the clay badges; deep tones are marks on top of them
    readonly property color ink:      glassTheme.ink
    readonly property color inkMuted: glassTheme.inkMuted
    readonly property color surface:  glassTheme.surface
    readonly property color cream:    glassTheme.cream       // surface-alt
    readonly property color blueP:    glassTheme.blueP
    readonly property color pinkP:    glassTheme.pinkP
    readonly property color lavenderP:glassTheme.lavenderP
    readonly property color mintP:    glassTheme.mintP
    readonly property color dangerP:  glassTheme.dangerP
    readonly property color blue:     glassTheme.blue
    readonly property color pink:     glassTheme.pink
    readonly property color lavender: glassTheme.lavender
    readonly property color mint:     glassTheme.mint
    readonly property color warn:     glassTheme.warn
    readonly property color danger:   glassTheme.danger
    readonly property color tempCritical: glassTheme.tempCritical

    FileView {
        path: Quickshell.env("HOME") + "/.config/themes/state/look.json"
        watchChanges: true
        onFileChanged: reload()
        adapter: JsonAdapter {
            id: glassTheme
            property string ink:      "#2b2d3a"
            property string inkMuted: "#5d6175"   // ink-muted pulled darker a step for small text
            property string surface:  "#fbfcfe"
            property string cream:    "#f3ebdf"
            property string blueP:    "#89b8f0"
            property string pinkP:    "#f5b8ce"
            property string lavenderP:"#c3b8f0"
            property string mintP:    "#a8dec9"
            property string dangerP:  "#f0afaf"
            property string blue:     "#5f97dd"
            property string pink:     "#e087ab"
            property string lavender: "#8f7fd4"
            property string mint:     "#4da583"
            property string warn:     "#d98d4f"
            property string danger:   "#d97878"
            property string tempCritical: "#b83a3a"
            property string accent:   "#5f97dd"
            // structural look tokens (Phase 8 "aesthetic packs"); defaults
            // reproduce the Seaglass clay/glass exactly
            property string font: "Adwaita Sans"
            property string mono: "JetBrainsMono Nerd Font Propo"
            property string bar:  "badges"      // "badges" | "menubar"
            property bool   flat: false          // solid faces, no gradient puff
            property real   radius: -1           // badge corner radius; -1 = pill
            property real   borderWidth: 1
            property string borderColor: ""      // "" = component default
            property real   shadowX: 0
            property real   shadowY: 3
            property real   shadowBlur: 14
            property string shadowColor: "#472b2e3b"
            property real   barMargin: 8   // menubar frame inset from screen edges
        }
    }

    readonly property color accentC: glassTheme.accent
    readonly property bool  flat:    glassTheme.flat
    readonly property bool  menubar: glassTheme.bar === "menubar"
    readonly property real  lookRadius: glassTheme.radius
    readonly property real  lookBorderW: glassTheme.borderWidth
    readonly property string lookBorderC: glassTheme.borderColor
    readonly property real  shX: glassTheme.shadowX
    readonly property real  shY: glassTheme.shadowY
    readonly property real  shBlur: glassTheme.shadowBlur
    readonly property color shColor: glassTheme.shadowColor

    readonly property string sans:  glassTheme.font
    readonly property string glyph: glassTheme.mono

    readonly property int  badgeH:  36
    readonly property int  reserve: 52          // 8 top + 36 badge + 8 breath

    // ---- clock -------------------------------------------------------------
    property var now: new Date()
    Timer {
        interval: 10000; running: true; repeat: true; triggeredOnStart: true
        onTriggered: root.now = new Date()
    }

    // ---- weather: Oakland, CA (open-meteo, 15 min poll) --------------------
    property string wxTemp: ""
    property string wxIcon: "󰖙"
    function wmoIcon(code) {
        if (code === 0) return "󰖙";
        if (code <= 2)  return "󰖕";
        if (code === 3) return "󰖐";
        if (code <= 48) return "󰖑";
        if (code <= 67) return "󰖗";
        if (code <= 77) return "󰖘";
        if (code <= 82) return "󰖖";
        if (code <= 86) return "󰖘";
        return "󰖓";
    }
    Timer {
        interval: 900000; running: true; repeat: true; triggeredOnStart: true
        onTriggered: wxProc.running = true
    }
    Process {
        id: wxProc
        command: ["curl", "-sf", "--max-time", "10",
            "https://api.open-meteo.com/v1/forecast?latitude=37.8044&longitude=-122.2712&current=temperature_2m,weather_code&temperature_unit=fahrenheit"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const c = JSON.parse(text).current;
                    root.wxTemp = Math.round(c.temperature_2m) + "°";
                    root.wxIcon = root.wmoIcon(c.weather_code);
                } catch (e) { /* offline: keep last reading */ }
            }
        }
    }

    // ---- diagnostics (cpu/gpu temp, ram, disk) -----------------------------
    property int cpuTemp: 0
    property int gpuTemp: 0
    property string ramUsed: "…"
    property string diskFree: "…"
    Timer {
        interval: 4000; running: true; repeat: true; triggeredOnStart: true
        onTriggered: diagProc.running = true
    }
    Process {
        id: diagProc
        command: [Quickshell.env("HOME") + "/.config/quickshell/glassbar/diag.sh"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const d = JSON.parse(text);
                    root.cpuTemp = d.cpu; root.gpuTemp = d.gpu; root.ramUsed = d.ram;
                    root.diskFree = d.disk;
                } catch (e) {}
            }
        }
    }

    // ---- network + bluetooth + dnd (light polling) -------------------------
    property string netKind: "off"    // "wifi" | "ethernet" | "off"
    property string netName: ""
    property bool btOn: false
    property int  btConnected: 0
    property bool dnd: false
    // nordvpn: "none" = not installed (badge hidden) | "off" | "busy" | "on"
    property string vpnState: "none"
    property string vpnWhere: ""
    Timer {
        interval: 6000; running: true; repeat: true; triggeredOnStart: true
        onTriggered: {
            netProc.running = true; btProc.running = true; dndProc.running = true;
            if (!vpnToggleProc.running) vpnProc.running = true;
        }
    }
    Process {
        id: vpnProc
        command: ["sh", "-c", "command -v nordvpn >/dev/null || { echo NONE; exit; }; nordvpn status 2>/dev/null"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (vpnToggleProc.running) return;
                if (text.indexOf("NONE") === 0) { root.vpnState = "none"; return; }
                const st = (text.match(/Status:\s*(\w+)/) || [])[1] || "";
                const city = (text.match(/City:\s*(.+)/) || [])[1] || "";
                const ctry = (text.match(/Country:\s*(.+)/) || [])[1] || "";
                root.vpnState = st === "Connected" ? "on" : st === "Connecting" ? "busy" : "off";
                root.vpnWhere = root.vpnState === "on" ? (city || ctry).trim() : "";
            }
        }
    }
    Process {
        id: vpnToggleProc
        onExited: { vpnProc.running = true; }
    }
    function vpnToggle() {
        if (vpnToggleProc.running || root.vpnState === "none") return;
        vpnToggleProc.command = ["nordvpn", root.vpnState === "on" ? "disconnect" : "connect"];
        root.vpnState = "busy";
        vpnToggleProc.running = true;
    }
    Process {
        id: netProc
        command: ["nmcli", "-t", "-f", "TYPE,STATE,CONNECTION", "device", "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                let kind = "off", name = "";
                for (const line of text.split("\n")) {
                    const f = line.split(":");
                    if (f[1] !== "connected") continue;
                    if (f[0] === "ethernet" && kind !== "wifi") { kind = "ethernet"; name = f[2] || ""; }
                    if (f[0] === "wifi") { kind = "wifi"; name = f[2] || ""; }
                }
                root.netKind = kind; root.netName = name;
            }
        }
    }
    Process {
        id: btProc
        command: ["sh", "-c",
            "bluetoothctl show 2>/dev/null | grep -cm1 'Powered: yes'; bluetoothctl devices Connected 2>/dev/null | grep -c '^Device' || true"]
        stdout: StdioCollector {
            onStreamFinished: {
                const l = text.trim().split("\n");
                root.btOn = l[0] === "1";
                root.btConnected = parseInt(l[1] || "0") || 0;
            }
        }
    }
    Process {
        id: dndProc
        command: ["noctalia", "msg", "notification-dnd-status"]
        stdout: StdioCollector {
            onStreamFinished: root.dnd = text.indexOf("on") !== -1
        }
    }

    // ---- volume (live via pipewire; changes routed through noctalia OSD) ---
    readonly property var sink: Pipewire.defaultAudioSink
    PwObjectTracker { objects: [ root.sink ] }
    readonly property real vol: (sink && sink.audio) ? sink.audio.volume : 0
    readonly property bool muted: (sink && sink.audio) ? sink.audio.muted : false

    // ---- active app --------------------------------------------------------
    readonly property var activeTop: ToplevelManager.activeToplevel
    readonly property var appEntry: (activeTop && activeTop.appId)
        ? DesktopEntries.heuristicLookup(activeTop.appId) : null
    readonly property string appName: appEntry && appEntry.name ? appEntry.name
        : (activeTop && activeTop.appId ? activeTop.appId : "Desktop")
    readonly property string appIcon: {
        const name = (appEntry && appEntry.icon) ? appEntry.icon : "";
        const p = name !== "" ? Quickshell.iconPath(name, true) : "";
        return p !== "" ? p : Quickshell.iconPath("application-x-executable", true);
    }
    property bool menuOpen: false

    // tray: which SystemTrayItem's context menu is open (null = none), plus
    // the screen-x of its icon so the dropdown hangs beneath it
    property var trayMenuTarget: null
    property real trayMenuX: 0

    // ---- media (MPRIS): prefer spotify, else whoever is playing ------------
    readonly property var mediaPlayer: {
        const list = Mpris.players.values;
        if (list.length === 0) return null;
        for (const p of list) {
            const id = ((p.identity || "") + (p.desktopEntry || "")).toLowerCase();
            if (id.indexOf("spotify") !== -1) return p;
        }
        for (const p of list)
            if (p.playbackState === MprisPlaybackState.Playing) return p;
        return list[0];
    }
    readonly property bool mediaPlaying: mediaPlayer !== null
        && mediaPlayer.playbackState === MprisPlaybackState.Playing
    readonly property bool mediaPaused: mediaPlayer !== null
        && mediaPlayer.playbackState === MprisPlaybackState.Paused

    // equalizer animation levels (decorative; swap for cava later if wanted)
    property var vizLevels: [0.4, 0.7, 0.3, 0.8, 0.5]
    Timer {
        interval: 170; running: root.mediaPlaying; repeat: true
        onTriggered: {
            const next = [];
            for (let i = 0; i < 5; i++)
                next.push(0.15 + Math.random() * 0.85);
            root.vizLevels = next;
        }
    }

    // ---- helpers -----------------------------------------------------------
    function nmsg(args) { Quickshell.execDetached(["noctalia", "msg"].concat(args)); }
    function dsp(lua)   { Hyprland.dispatch(lua); }

    // temps ramp toward red as they get hot (guide §4: warn = hot, danger = critical)
    function tempColor(t, base) {
        if (t >= 90) return root.tempCritical;
        if (t >= 80) return root.danger;
        if (t >= 70) return root.warn;
        return base;
    }

    // keep noctalia's own bar out of the way; ours replaces it. Fast (1s)
    // until a hide is confirmed — on boot noctalia's IPC comes up after us,
    // and a missed first attempt would leave its bar on screen for the whole
    // slow-tick gap — then 30s re-asserts so a noctalia restart or
    // config-reload can't resurrect it.
    Timer {
        id: barHideTimer
        interval: 1000; running: true; repeat: true; triggeredOnStart: true
        onTriggered: if (!barHideProc.running) barHideProc.running = true
    }
    Process {
        id: barHideProc
        command: ["sh", "-c",
            "noctalia msg status 2>/dev/null | jq -e .barVisible >/dev/null && noctalia msg bar-hide; " +
            "noctalia msg status 2>/dev/null | jq -e '.barVisible | not' >/dev/null"]
        onExited: (exitCode, exitStatus) =>
            barHideTimer.interval = exitCode === 0 ? 30000 : 1000
    }

    // ---- reusable pieces ---------------------------------------------------

    // clay pill container (AESTHETIC_GUIDE "clay" recipe — opaque, strongly
    // colored, puffy: gradient = inflated top, RectangularShadow = soft lift)
    component Badge: Rectangle {
        id: badge
        property color clay: root.surface
        property bool hovered: false
        readonly property color face: hovered ? Qt.lighter(clay, 1.06) : clay
        // menubar mode: badges go "naked" — content only, the shared frame
        // below carries the surface/border/shadow instead
        readonly property bool naked: root.menubar
        height: root.badgeH
        radius: root.lookRadius >= 0 ? Math.min(root.lookRadius, height / 2) : height / 2
        // naked badges paint the frame's surface (not "transparent": a fully
        // transparent quad here gets opaque-batched and depth-culls the frame,
        // punching a wallpaper hole). Same flat look, no renderer bug.
        color: naked ? (hovered ? Qt.darker(root.surface, 1.05) : root.surface)
                     : (root.flat ? face : "transparent")
        gradient: (naked || root.flat) ? null : puff
        Gradient {
            id: puff
            GradientStop { position: 0.0;  color: Qt.lighter(badge.face, 1.08) }
            GradientStop { position: 0.45; color: badge.face }
            GradientStop { position: 1.0;  color: Qt.darker(badge.face, 1.06) }
        }
        border.width: naked ? 0 : root.lookBorderW
        border.color: root.lookBorderC !== "" ? root.lookBorderC
                                              : Qt.lighter(badge.face, 1.10)
        Loader {
            // RectangularShadow inside an inline component punches alpha holes
            // through siblings even when invisible (scene-graph batching bug);
            // only instantiate it when a shadow should actually render
            active: !badge.naked
            z: -1
            anchors.fill: parent
            sourceComponent: RectangularShadow {
                radius: badge.radius
                blur: root.shBlur
                spread: 0
                offset: Qt.vector2d(root.shX, root.shY)
                color: root.shColor
            }
        }
    }

    // nerd-glyph icon with its own hover pocket + click handling
    component IconButton: Rectangle {
        id: ib
        property string icon: ""
        property color tint: root.ink
        property string label: ""
        signal leftClick()
        signal rightClick()
        signal wheel(int dir)
        width: row.implicitWidth + 16
        height: root.badgeH - 8
        anchors.verticalCenter: parent.verticalCenter
        radius: root.lookRadius >= 0 ? Math.min(root.lookRadius, height / 2) : height / 2
        color: ma.containsMouse
            ? (root.flat || root.menubar
                ? Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.10)
                : Qt.rgba(1, 1, 1, 0.55))
            : "transparent"
        Behavior on color { ColorAnimation { duration: 120 } }
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 5
            Text {
                anchors.verticalCenter: parent.verticalCenter
                font.family: root.glyph; font.pixelSize: 15
                color: ib.tint; text: ib.icon
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: ib.label !== ""
                font.family: root.sans; font.pixelSize: 12; font.weight: Font.Medium
                color: root.inkMuted; text: ib.label
            }
        }
        MouseArea {
            id: ma
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: (m) => m.button === Qt.RightButton ? ib.rightClick() : ib.leftClick()
            onWheel: (w) => ib.wheel(w.angleDelta.y > 0 ? 1 : -1)
        }
    }

    // marquee text: scrolls in place only when it overflows, Spotify-style
    // (pause → glide to the end → pause → snap home, forever)
    component Marquee: Item {
        id: mq
        property string text: ""
        property color tint: root.ink
        property real size: 12
        property int weight: Font.Medium
        property real maxWidth: 170
        width: Math.min(mt.implicitWidth, maxWidth)
        height: mt.implicitHeight
        clip: true
        readonly property bool overflow: mt.implicitWidth > maxWidth
        onTextChanged: { mt.x = 0; if (overflow) glide.restart(); }
        Text {
            id: mt
            text: mq.text
            color: mq.tint
            font.family: root.sans
            font.pixelSize: mq.size
            font.weight: mq.weight
        }
        SequentialAnimation {
            id: glide
            running: mq.overflow
            loops: Animation.Infinite
            PauseAnimation { duration: 2600 }
            NumberAnimation {
                target: mt; property: "x"
                to: -(mt.implicitWidth - mq.width)
                duration: Math.max(1200, (mt.implicitWidth - mq.width) * 30)
            }
            PauseAnimation { duration: 1800 }
            NumberAnimation { target: mt; property: "x"; to: 0; duration: 450; easing.type: Easing.OutCubic }
        }
    }

    // little accent equalizer; dances while media plays
    component EqBars: Row {
        id: eq
        property bool live: false
        spacing: 2
        Repeater {
            model: 5
            Rectangle {
                required property int index
                anchors.verticalCenter: parent.verticalCenter
                width: 3
                radius: root.lookRadius >= 0 ? Math.min(root.lookRadius, 1.5) : 1.5
                color: root.accentC
                height: 4 + (eq.live ? root.vizLevels[index] * 16 : 2)
                Behavior on height { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
            }
        }
    }

    // ---- the bar -----------------------------------------------------------
    PanelWindow {
        id: bar
        anchors { top: true; left: true; right: true }
        implicitHeight: root.reserve
        exclusiveZone: root.reserve
        color: "transparent"
        WlrLayershell.namespace: "glassbar"

        // menubar mode: one full-width framed slab; badges render naked on it
        Rectangle {
            id: menubarFrame
            visible: root.menubar
            anchors { left: parent.left; right: parent.right; top: parent.top }
            anchors.leftMargin: glassTheme.barMargin
            anchors.rightMargin: glassTheme.barMargin
            anchors.topMargin: 6
            height: root.badgeH + 8
            radius: root.lookRadius >= 0 ? root.lookRadius : 10
            color: root.surface
            border.width: root.lookBorderW
            border.color: root.lookBorderC !== "" ? root.lookBorderC : root.ink
            RectangularShadow {
                z: -1
                anchors.fill: parent
                radius: menubarFrame.radius
                blur: root.shBlur
                spread: 0
                offset: Qt.vector2d(root.shX, root.shY)
                color: root.shColor
            }
        }

        Item {
            id: content
            anchors.fill: parent
            // in menubar mode the contents live inside the frame, so they
            // track its inset plus inner padding
            anchors.leftMargin: root.menubar ? glassTheme.barMargin + 10 : 14
            anchors.rightMargin: root.menubar ? glassTheme.barMargin + 10 : 14
            anchors.topMargin: 8

            // ============ LEFT: home + active app =========================
            Row {
                id: leftRow
                spacing: 10
                anchors.top: parent.top

                // home — the "menubar menu" (noctalia launcher)
                Badge {
                    id: homeBadge
                    width: root.badgeH
                    hovered: homeMa.containsMouse
                    scale: homeMa.pressed ? 0.94 : 1
                    Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutBack } }
                    Text {
                        anchors.centerIn: parent
                        font.family: root.glyph; font.pixelSize: 17
                        color: root.ink; text: "󰌽"
                    }
                    MouseArea {
                        id: homeMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.nmsg(["panel-toggle", "launcher"])
                    }
                }

                // active app: icon + name; click = app-options dropdown
                Badge {
                    id: appBadge
                    width: appRow.implicitWidth + 28
                    hovered: appMa.containsMouse || root.menuOpen
                    scale: appMa.pressed ? 0.97 : 1
                    Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutBack } }
                    Row {
                        id: appRow
                        anchors.centerIn: parent
                        spacing: 8
                        Image {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 18; height: 18
                            sourceSize.width: 36; sourceSize.height: 36
                            source: root.appIcon
                            asynchronous: true
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            font.family: root.sans; font.pixelSize: 13; font.weight: Font.DemiBold
                            color: root.ink
                            text: root.appName
                            elide: Text.ElideRight
                            width: Math.min(implicitWidth, 220)
                        }
                    }
                    MouseArea {
                        id: appMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { root.trayMenuTarget = null; root.menuOpen = !root.menuOpen; }
                    }
                }

                // now playing: art · equalizer · title/artist/album marquees.
                // click = play/pause, right-click = next track
                Badge {
                    id: mediaBadge
                    // playing or paused (paused swaps the eq for a pause mark);
                    // a stopped player hides it
                    visible: (root.mediaPlaying || root.mediaPaused)
                        && (root.mediaPlayer.trackTitle || "") !== ""
                    width: mediaRow.implicitWidth + 24
                    hovered: mediaMa.containsMouse
                    Row {
                        id: mediaRow
                        anchors.centerIn: parent
                        spacing: 8

                        Rectangle {   // album art in a thin ink frame
                            anchors.verticalCenter: parent.verticalCenter
                            width: 26; height: 26
                            radius: root.lookRadius >= 0 ? Math.min(root.lookRadius, 4) : 6
                            color: root.cream
                            border.width: 1
                            border.color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.30)
                            Image {
                                anchors.fill: parent
                                anchors.margins: 1
                                source: root.mediaPlayer ? (root.mediaPlayer.trackArtUrl || "") : ""
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                            }
                        }

                        Item {   // eq while playing, cross-fades to a pause mark
                            height: parent.height
                            width: eqBars.implicitWidth
                            EqBars {
                                id: eqBars
                                height: parent.height
                                live: root.mediaPlaying
                                opacity: root.mediaPaused ? 0 : 1
                                Behavior on opacity { NumberAnimation { duration: 160 } }
                            }
                            Row {
                                anchors.centerIn: parent
                                spacing: 4
                                opacity: root.mediaPaused ? 1 : 0
                                Behavior on opacity { NumberAnimation { duration: 160 } }
                                Repeater {
                                    model: 2
                                    Rectangle {
                                        width: 4; height: 13
                                        radius: root.lookRadius >= 0 ? Math.min(root.lookRadius, 1.5) : 1.5
                                        color: root.accentC
                                    }
                                }
                            }
                        }

                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 1
                            Marquee {
                                text: root.mediaPlayer ? (root.mediaPlayer.trackTitle || "") : ""
                                size: 12; weight: Font.DemiBold; tint: root.ink
                            }
                            Marquee {
                                text: {
                                    if (!root.mediaPlayer) return "";
                                    const artist = root.mediaPlayer.trackArtist || "";
                                    const album = root.mediaPlayer.trackAlbum || "";
                                    return album !== "" && album !== artist
                                        ? artist + " — " + album : artist;
                                }
                                size: 10.5; weight: Font.Medium; tint: root.inkMuted
                            }
                        }
                    }
                    MouseArea {
                        id: mediaMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: (m) => {
                            if (!root.mediaPlayer) return;
                            if (m.button === Qt.RightButton) root.mediaPlayer.next();
                            else root.mediaPlayer.togglePlaying();
                        }
                    }
                }
            }

            // ============ CENTER: workspace switcher ======================
            Badge {
                id: wsBadge
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                width: wsRow.implicitWidth + 28
                Row {
                    id: wsRow
                    anchors.centerIn: parent
                    spacing: 9
                    Repeater {
                        model: Hyprland.workspaces
                        delegate: Rectangle {
                            required property var modelData
                            visible: modelData.id > 0
                            readonly property bool current: Hyprland.focusedWorkspace
                                && Hyprland.focusedWorkspace.id === modelData.id
                            anchors.verticalCenter: parent.verticalCenter
                            width: current ? 22 : 9
                            height: 9
                            radius: 4.5
                            color: current ? root.accentC
                                 : (wsMa.containsMouse ? Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.50)
                                                       : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.28))
                            Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            Behavior on color { ColorAnimation { duration: 150 } }
                            MouseArea {
                                id: wsMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.dsp(`hl.dsp.focus({ workspace = "m~${modelData.id}" })`)
                            }
                        }
                    }
                }
            }

            // ============ RIGHT: clock · diag · tray · conn · power =======
            Row {
                spacing: 10
                anchors.right: parent.right
                anchors.top: parent.top

                // clock + date + Oakland weather
                Badge {
                    width: clockRow.implicitWidth + 28
                    Row {
                        id: clockRow
                        anchors.centerIn: parent
                        spacing: 8
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            font.family: root.sans; font.pixelSize: 13; font.weight: Font.DemiBold
                            color: root.ink
                            text: Qt.formatDateTime(root.now, "h:mm AP")
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            font.family: root.sans; font.pixelSize: 13; font.weight: Font.Medium
                            color: root.inkMuted
                            text: Qt.formatDateTime(root.now, "ddd MMM d")
                        }
                        Row {
                            visible: root.wxTemp !== ""
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                font.family: root.glyph; font.pixelSize: 14
                                color: root.blue; text: root.wxIcon
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                font.family: root.sans; font.pixelSize: 13; font.weight: Font.Medium
                                color: root.ink; text: root.wxTemp
                            }
                        }
                    }
                }

                // diagnostics: cpu° gpu° ram — click opens noctalia system view, right-click btop
                Badge {
                    width: diagRow.implicitWidth + 28
                    hovered: diagMa.containsMouse
                    Row {
                        id: diagRow
                        anchors.centerIn: parent
                        spacing: 10
                        Row {
                            spacing: 4
                            anchors.verticalCenter: parent.verticalCenter
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                font.family: root.glyph; font.pixelSize: 14
                                color: root.tempColor(root.cpuTemp, root.warn); text: "󰈸"
                                Behavior on color { ColorAnimation { duration: 400 } }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                font.family: root.sans; font.pixelSize: 12; font.weight: Font.DemiBold
                                color: root.cpuTemp >= 80 ? root.tempColor(root.cpuTemp, root.ink) : root.ink
                                text: root.cpuTemp + "°"
                                Behavior on color { ColorAnimation { duration: 400 } }
                            }
                        }
                        Row {
                            spacing: 4
                            anchors.verticalCenter: parent.verticalCenter
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                font.family: root.glyph; font.pixelSize: 14
                                color: root.tempColor(root.gpuTemp, root.lavender); text: "󰢮"
                                Behavior on color { ColorAnimation { duration: 400 } }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                font.family: root.sans; font.pixelSize: 12; font.weight: Font.DemiBold
                                color: root.gpuTemp >= 80 ? root.tempColor(root.gpuTemp, root.ink) : root.ink
                                text: root.gpuTemp + "°"
                                Behavior on color { ColorAnimation { duration: 400 } }
                            }
                        }
                        Row {
                            spacing: 4
                            anchors.verticalCenter: parent.verticalCenter
                            Text { anchors.verticalCenter: parent.verticalCenter; font.family: root.glyph; font.pixelSize: 14; color: root.mint; text: "󰍛" }
                            Text { anchors.verticalCenter: parent.verticalCenter; font.family: root.sans; font.pixelSize: 12; font.weight: Font.DemiBold; color: root.ink; text: root.ramUsed }
                        }
                        Row {
                            spacing: 4
                            anchors.verticalCenter: parent.verticalCenter
                            Text { anchors.verticalCenter: parent.verticalCenter; font.family: root.glyph; font.pixelSize: 14; color: root.blue; text: "󰋊" }
                            Text { anchors.verticalCenter: parent.verticalCenter; font.family: root.sans; font.pixelSize: 12; font.weight: Font.DemiBold; color: root.ink; text: root.diskFree }
                        }
                    }
                    MouseArea {
                        id: diagMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: (mouse) => {
                            if (mouse.button === Qt.RightButton)
                                Quickshell.execDetached(["uwsm", "app", "--", "kitty", "-e", "btop"])
                            else
                                root.nmsg(["panel-toggle", "control-center", "system"])
                        }
                    }
                }

                // system tray (only appears when apps register icons)
                Badge {
                    visible: SystemTray.items.values.length > 0
                    width: trayRow.implicitWidth + 24
                    Row {
                        id: trayRow
                        anchors.centerIn: parent
                        spacing: 6
                        Repeater {
                            model: SystemTray.items
                            delegate: Image {
                                id: trayIcon
                                required property var modelData
                                anchors.verticalCenter: parent.verticalCenter
                                width: 17; height: 17
                                sourceSize.width: 34; sourceSize.height: 34
                                source: modelData.icon
                                asynchronous: true
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                                    onClicked: (m) => {
                                        const item = trayIcon.modelData;
                                        if (m.button === Qt.MiddleButton) { item.secondaryActivate(); return; }
                                        // menu-only apps (Discord) offer no activate();
                                        // their left-click falls through to the menu too
                                        if (m.button === Qt.RightButton || item.onlyMenu) {
                                            if (!item.hasMenu) return;
                                            if (root.trayMenuTarget === item) { root.trayMenuTarget = null; return; }
                                            root.menuOpen = false;
                                            root.trayMenuX = mapToItem(null, width / 2, 0).x;
                                            root.trayMenuTarget = item;
                                        } else {
                                            item.activate();
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // connectivity: network · bluetooth · alerts · volume
                Badge {
                    width: connRow.implicitWidth + 16
                    Row {
                        id: connRow
                        anchors.verticalCenter: parent.verticalCenter
                        x: 8
                        spacing: 2

                        IconButton {   // network
                            icon: root.netKind === "wifi" ? "󰖩"
                                : root.netKind === "ethernet" ? "󰈀" : "󰖪"
                            tint: root.netKind === "off" ? root.inkMuted : root.ink
                            onLeftClick: root.nmsg(["panel-toggle", "control-center", "network"])
                        }
                        IconButton {   // nordvpn (click = connect/disconnect)
                            visible: root.vpnState !== "none"
                            icon: root.vpnState === "on" ? "󰦝" : root.vpnState === "busy" ? "󰒙" : "󰦞"
                            tint: root.vpnState === "on" ? root.mint
                                : root.vpnState === "busy" ? root.warn : root.inkMuted
                            label: root.vpnState === "busy" ? "…" : root.vpnWhere
                            onLeftClick: root.vpnToggle()
                            onRightClick: Quickshell.execDetached(["kitty", "--hold", "nordvpn", "status"])
                        }
                        IconButton {   // bluetooth
                            icon: !root.btOn ? "󰂲" : (root.btConnected > 0 ? "󰂱" : "󰂯")
                            tint: root.btOn ? root.ink : root.inkMuted
                            label: root.btConnected > 0 ? String(root.btConnected) : ""
                            onLeftClick: root.nmsg(["panel-toggle", "control-center", "bluetooth"])
                            onRightClick: root.nmsg(["bluetooth-toggle"])
                        }
                        IconButton {   // alerts (right-click = do-not-disturb)
                            icon: root.dnd ? "󰂛" : "󰂚"
                            tint: root.dnd ? root.inkMuted : root.ink
                            onLeftClick: root.nmsg(["panel-toggle", "control-center"])
                            onRightClick: { root.nmsg(["notification-dnd-toggle"]); dndProc.running = true; }
                        }
                        IconButton {   // volume (scroll to adjust)
                            icon: root.muted ? "󰖁"
                                : root.vol < 0.01 ? "󰕿" : root.vol < 0.5 ? "󰖀" : "󰕾"
                            tint: root.muted ? root.inkMuted : root.ink
                            label: Math.round(root.vol * 100) + "%"
                            onLeftClick: root.nmsg(["volume-mute"])
                            onRightClick: root.nmsg(["panel-toggle", "control-center", "audio"])
                            onWheel: (dir) => root.nmsg([dir > 0 ? "volume-up" : "volume-down", "2"])
                        }
                    }
                }

                // power
                Badge {
                    width: root.badgeH
                    hovered: powerMa.containsMouse
                    scale: powerMa.pressed ? 0.94 : 1
                    Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutBack } }
                    Text {
                        anchors.centerIn: parent
                        font.family: root.glyph; font.pixelSize: 15
                        color: root.danger; text: "󰐥"
                    }
                    MouseArea {
                        id: powerMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.nmsg(["panel-toggle", "session"])
                    }
                }
            }
        }
    }

    // ---- app-options dropdown (glass popover, per AESTHETIC_GUIDE §2) ------
    // its own layer surface (not an xdg popup) so the compositor-blur
    // layerrule on ^glassbar-menu$ can frost it
    PanelWindow {
        id: menuWin
        visible: root.menuOpen
        color: "transparent"
        WlrLayershell.namespace: "glassbar-menu"
        WlrLayershell.layer: WlrLayer.Overlay
        exclusionMode: ExclusionMode.Ignore
        anchors { top: true; left: true }
        margins { left: 14 + root.badgeH + 10; top: root.reserve - 2 }
        implicitWidth: 210
        implicitHeight: menuCard.height + 24

        Rectangle {
            id: menuCard
            width: parent.width
            height: menuCol.implicitHeight + 12
            radius: root.lookRadius >= 0 ? root.lookRadius : 16
            color: root.flat ? root.surface : Qt.rgba(1, 1, 1, 0.42)
            border.width: root.flat ? root.lookBorderW : 1
            border.color: root.flat && root.lookBorderC !== ""
                ? root.lookBorderC : Qt.rgba(1, 1, 1, 0.55)

            RectangularShadow {
                z: -1
                anchors.fill: parent
                radius: menuCard.radius
                blur: root.flat ? root.shBlur : 22
                spread: 0
                offset: root.flat ? Qt.vector2d(root.shX, root.shY) : Qt.vector2d(0, 6)
                color: root.flat ? root.shColor : Qt.rgba(0.17, 0.18, 0.23, 0.20)
            }

            opacity: root.menuOpen ? 1 : 0
            scale: root.menuOpen ? 1 : 0.96
            Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
            Behavior on scale   { NumberAnimation { duration: 160; easing.type: Easing.OutBack } }

            component MenuItem: Rectangle {
                id: mi
                property string label: ""
                property string hint: ""
                property bool destructive: false
                signal picked()
                width: menuCol.width
                height: 30
                radius: 10
                color: miMa.containsMouse
                    ? (destructive ? Qt.rgba(root.danger.r, root.danger.g, root.danger.b, 0.18)
                                   : Qt.rgba(root.blue.r, root.blue.g, root.blue.b, 0.20))
                    : "transparent"
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left; anchors.leftMargin: 10
                    font.family: root.sans; font.pixelSize: 13; font.weight: Font.Medium
                    color: mi.destructive ? root.danger : root.ink
                    text: mi.label
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: parent.right; anchors.rightMargin: 10
                    font.family: root.sans; font.pixelSize: 11
                    color: root.inkMuted
                    text: mi.hint
                }
                MouseArea {
                    id: miMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { root.menuOpen = false; mi.picked(); }
                }
            }
            component MenuRule: Rectangle {
                width: menuCol.width - 12; height: 1
                anchors.horizontalCenter: parent.horizontalCenter
                color: Qt.rgba(0.17, 0.18, 0.23, 0.08)
            }

            Column {
                id: menuCol
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top; anchors.topMargin: 6
                width: parent.width - 12
                spacing: 2

                MenuItem {
                    label: "New Window"
                    visible: root.appEntry !== null
                    onPicked: root.appEntry.execute()
                }
                MenuRule { visible: root.appEntry !== null }
                MenuItem { label: "Toggle Float";  hint: "⌥⌘Space"; onPicked: root.dsp('hl.dsp.window.float({ action = "toggle" })') }
                MenuItem { label: "Fullscreen";    hint: "⌃⌘F";     onPicked: root.dsp("hl.dsp.window.fullscreen()") }
                MenuItem { label: "Maximize";      hint: "⌃⌘M";     onPicked: root.dsp("hl.dsp.window.fullscreen({ mode = 1 })") }
                MenuItem { label: "Hide";          hint: "⌘H";      onPicked: root.dsp('hl.dsp.window.move({ workspace = "special" })') }
                MenuRule {}
                MenuItem { label: "Close Window";  hint: "⌘Q"; destructive: true; onPicked: root.dsp("hl.dsp.window.close()") }
            }
        }
    }

    HyprlandFocusGrab {
        active: root.menuOpen
        windows: [ menuWin ]
        onCleared: root.menuOpen = false
    }

    // ---- tray context menu (same glass recipe as the app-options menu) -----
    // hangs under whichever tray icon was right-clicked; entries stream live
    // from the app's own DBus menu, so Discord's "Quit Discord", Spotify's
    // "Quit", Steam's "Exit" etc. all show up as the apps define them
    PanelWindow {
        id: trayMenuWin
        visible: root.trayMenuTarget !== null
        color: "transparent"
        WlrLayershell.namespace: "glassbar-menu"
        WlrLayershell.layer: WlrLayer.Overlay
        exclusionMode: ExclusionMode.Ignore
        anchors { top: true; left: true }
        margins {
            left: Math.round(Math.min(
                Math.max(8, root.trayMenuX - trayMenuWin.implicitWidth / 2),
                (trayMenuWin.screen ? trayMenuWin.screen.width : root.trayMenuX)
                    - trayMenuWin.implicitWidth - 8))
            top: root.reserve - 2
        }
        implicitWidth: 240
        implicitHeight: trayCard.height + 24

        QsMenuOpener {
            id: trayMenu
            menu: root.trayMenuTarget ? root.trayMenuTarget.menu : null
        }

        Rectangle {
            id: trayCard
            width: parent.width
            height: trayCol.implicitHeight + 12
            radius: root.lookRadius >= 0 ? root.lookRadius : 16
            color: root.flat ? root.surface : Qt.rgba(1, 1, 1, 0.42)
            border.width: root.flat ? root.lookBorderW : 1
            border.color: root.flat && root.lookBorderC !== ""
                ? root.lookBorderC : Qt.rgba(1, 1, 1, 0.55)

            RectangularShadow {
                z: -1
                anchors.fill: parent
                radius: trayCard.radius
                blur: root.flat ? root.shBlur : 22
                spread: 0
                offset: root.flat ? Qt.vector2d(root.shX, root.shY) : Qt.vector2d(0, 6)
                color: root.flat ? root.shColor : Qt.rgba(0.17, 0.18, 0.23, 0.20)
            }

            opacity: root.trayMenuTarget !== null ? 1 : 0
            scale: root.trayMenuTarget !== null ? 1 : 0.96
            Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
            Behavior on scale   { NumberAnimation { duration: 160; easing.type: Easing.OutBack } }

            // one row of the app's dbus menu; reused for submenu children
            component TrayEntry: Rectangle {
                id: te
                property var entry: null
                property bool submenu: false
                property bool expanded: false
                signal picked()
                readonly property bool interactive: entry !== null && entry.enabled
                width: trayCol.width
                height: 30
                radius: 10
                color: teMa.containsMouse && te.interactive
                    ? Qt.rgba(root.blue.r, root.blue.g, root.blue.b, 0.20)
                    : "transparent"
                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: te.submenu ? 24 : 10
                    spacing: 6
                    Text {   // checkbox / radio state, when the entry has one
                        visible: te.entry !== null
                            && te.entry.buttonType !== QsMenuButtonType.None
                        anchors.verticalCenter: parent.verticalCenter
                        font.family: root.glyph; font.pixelSize: 12
                        color: te.entry !== null && te.entry.checkState === Qt.Checked
                            ? root.accentC : root.inkMuted
                        text: {
                            if (te.entry === null) return "";
                            const on = te.entry.checkState === Qt.Checked;
                            return te.entry.buttonType === QsMenuButtonType.RadioButton
                                ? (on ? "󰄳" : "󰄰") : (on ? "󰄲" : "󰄱");
                        }
                    }
                    Image {
                        visible: te.entry !== null && (te.entry.icon || "") !== ""
                        anchors.verticalCenter: parent.verticalCenter
                        width: 14; height: 14
                        sourceSize.width: 28; sourceSize.height: 28
                        source: te.entry !== null ? (te.entry.icon || "") : ""
                        asynchronous: true
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        font.family: root.sans; font.pixelSize: 13; font.weight: Font.Medium
                        color: te.interactive ? root.ink : root.inkMuted
                        text: te.entry !== null ? (te.entry.text || "") : ""
                        elide: Text.ElideRight
                        width: Math.min(implicitWidth,
                            te.width - (te.submenu ? 24 : 10) - 28)
                    }
                }
                Text {   // submenu chevron
                    visible: te.entry !== null && te.entry.hasChildren
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: parent.right; anchors.rightMargin: 10
                    font.family: root.glyph; font.pixelSize: 12
                    color: root.inkMuted
                    text: te.expanded ? "󰅀" : "󰅂"
                }
                MouseArea {
                    id: teMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: te.interactive ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: if (te.interactive) te.picked()
                }
            }

            Column {
                id: trayCol
                x: 6
                anchors.top: parent.top; anchors.topMargin: 6
                width: parent.width - 12
                spacing: 2

                Text {   // dbus menus arrive async; brief placeholder over nothing
                    visible: trayMenu.children.values.length === 0
                    height: 30
                    verticalAlignment: Text.AlignVCenter
                    leftPadding: 10
                    font.family: root.sans; font.pixelSize: 13; font.weight: Font.Medium
                    color: root.inkMuted
                    text: "Loading…"
                }

                Repeater {
                    model: trayMenu.children
                    delegate: Column {
                        id: trayRowCol
                        required property var modelData
                        property bool expanded: false
                        width: trayCol.width
                        spacing: 2
                        Rectangle {   // separator
                            visible: trayRowCol.modelData.isSeparator
                            x: 6; width: trayCol.width - 12; height: 1
                            color: Qt.rgba(0.17, 0.18, 0.23, 0.08)
                        }
                        TrayEntry {
                            visible: !trayRowCol.modelData.isSeparator
                            entry: trayRowCol.modelData
                            expanded: trayRowCol.expanded
                            onPicked: {
                                if (entry.hasChildren) {
                                    trayRowCol.expanded = !trayRowCol.expanded;
                                } else {
                                    // trigger before closing: closing releases
                                    // the dbus menu and its entry objects
                                    entry.triggered();
                                    root.trayMenuTarget = null;
                                }
                            }
                        }
                        Loader {   // one submenu level, expanded inline
                            active: trayRowCol.expanded
                            visible: active
                            width: trayCol.width
                            sourceComponent: Column {
                                spacing: 2
                                QsMenuOpener { id: subMenu; menu: trayRowCol.modelData }
                                Repeater {
                                    model: subMenu.children
                                    delegate: TrayEntry {
                                        required property var modelData
                                        visible: !modelData.isSeparator
                                        submenu: true
                                        entry: modelData
                                        onPicked: {
                                            entry.triggered();
                                            root.trayMenuTarget = null;
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    HyprlandFocusGrab {
        active: root.trayMenuTarget !== null
        windows: [ trayMenuWin ]
        onCleared: root.trayMenuTarget = null
    }
}
