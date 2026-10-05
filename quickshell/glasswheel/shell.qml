// glasswheel — a Rockstar-style radial theme picker for Hyprland, in Quickshell.
//
// Gesture model (GTA weapon wheel):
//   HOLD Cmd+Ctrl+T : wheel appears at the cursor; keep Cmd held, point at a
//                     segment (or tap T again to rotate), RELEASE Cmd to commit.
//   quick tap       : releasing Cmd within the grace window pins the wheel
//                     open in browse mode — click / Enter commits, Esc or a
//                     click outside dismisses.
// Release detection follows glasstab's proven pattern: a persistent libinput
// key stream, so Cmd-up is caught in kernel order, not inferred.
//
// Data comes from `theme manifest` (name/label/accent/thumb); segments render
// their profile's wallpaper thumbnail clipped into the arc, GTA-style.
//
// Companion pieces:
//   binds.lua      : Cmd+Ctrl+T -> `qs -c glasswheel ipc call wheel press`
//   windowrules.lua: layerrule blur on the "glasswheel" namespace (the dim
//                    sheet pushes the whole surface past ignore_alpha, so the
//                    screen softens behind the wheel while it is up)
//   themes/bin/theme: manifest/thumbs (data) and set (commit)
// NOTE: quickshell 0.3.0 hot-reload breaks Process spawning — restart
// glasswheel.service after editing this file instead of trusting the reload.

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

ShellRoot {
    id: root

    // ---- model -------------------------------------------------------------
    property var profiles: []      // [{name, label, mode, accent, wallpaper, thumb}]
    property int selected: -1
    property bool active: false
    property real wheelX: 0
    property real wheelY: 0

    // hold-gesture state
    property bool holdMode: false  // true: Cmd release commits; false: browse
    property double openedAt: 0
    readonly property int tapGraceMs: 350
    property bool metaDown: false

    readonly property real outerR: 175
    readonly property real innerR: 58
    readonly property real edgePad: 24
    readonly property string themeBin:
        Quickshell.env("HOME") + "/.config/themes/bin/theme"

    // look tokens (Phase 8): flat/brutalist themes restyle the hub, strokes,
    // and label face; defaults keep the glass look
    FileView {
        path: Quickshell.env("HOME") + "/.config/themes/state/look.json"
        watchChanges: true
        onFileChanged: reload()
        adapter: JsonAdapter {
            id: wheelLook
            property string font: "Adwaita Sans"
            property string ink: "#2b2d3a"
            property string surface: "#fbfcfe"
            property bool   flat: false
            property real   borderWidth: 1
            property string borderColor: ""
            property real   shadowX: 0
            property real   shadowY: 3
            property string shadowColor: "#472b2e3b"
        }
    }

    readonly property real segStep: profiles.length > 0 ? 360 / profiles.length : 360

    // Clamped wheel center. wheelX/Y hold the raw cursor position; the clamp
    // is a binding on panel dimensions because the panel reports 0x0 until it
    // maps — clamping eagerly at open time would pin the wheel off-screen.
    readonly property real edgeMargin: outerR + edgePad
    readonly property real cx:
        Math.min(Math.max(wheelX, edgeMargin), Math.max(panel.width - edgeMargin, edgeMargin))
    readonly property real cy:
        Math.min(Math.max(wheelY, edgeMargin), Math.max(panel.height - edgeMargin, edgeMargin))

    // ---- control -----------------------------------------------------------
    // The bind fires this: opens the wheel, or rotates if it's already up
    // (holding Cmd+Ctrl and tapping T steps through segments).
    function press() { active ? rotate(1) : open(); }

    function toggle() { active ? dismiss() : open(); }

    function open() {
        holdMode = true;
        openedAt = Date.now();
        manifestProc.running = true;  // refresh list (profiles rarely change)
        cursorProc.running = true;    // position, then activate on result
    }

    function dismiss() {
        active = false;
        holdMode = false;
        selected = -1;
    }

    function commit() {
        if (selected >= 0 && selected < profiles.length)
            Quickshell.execDetached([themeBin, "set", profiles[selected].name]);
        dismiss();
    }

    function rotate(dir) {
        if (profiles.length === 0) return;
        selected = ((selected + dir) % profiles.length + profiles.length) % profiles.length;
    }

    // Cmd released (from the libinput stream). Inside the grace window it was
    // a quick tap: pin open in browse mode. After it: the Rockstar commit.
    function metaReleased() {
        if (!active || !holdMode) return;
        if (Date.now() - openedAt < tapGraceMs) {
            holdMode = false;
        } else {
            commit();
        }
    }

    // segment under a point, or -1. Pure geometry: distance ring + angle bin.
    // Segment 0 is centered at 12 o'clock, indices run clockwise.
    function segmentAt(mx, my) {
        const dx = mx - cx, dy = my - cy;
        const dist = Math.hypot(dx, dy);
        if (dist < innerR || dist > outerR + 30 || profiles.length === 0) return -1;
        const deg = Math.atan2(dy, dx) * 180 / Math.PI;   // -180..180, 0 = east
        const a = (deg + 90 + segStep / 2 + 720) % 360;   // 0 at segment 0 start
        return Math.floor(a / segStep);
    }

    // ---- data --------------------------------------------------------------
    Process {
        id: manifestProc
        command: [root.themeBin, "manifest"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.profiles = JSON.parse(text);
                    for (const p of root.profiles)
                        if (p.thumb) wheel.loadImage("file://" + p.thumb);
                } catch (e) { /* keep old list */ }
            }
        }
    }

    Process {
        id: cursorProc
        command: ["hyprctl", "cursorpos"]
        stdout: StdioCollector {
            onStreamFinished: {
                const m = /(\d+),\s*(\d+)/.exec(text);
                if (!m) return;
                root.wheelX = parseInt(m[1]);
                root.wheelY = parseInt(m[2]);
                root.selected = -1;
                root.active = true;
            }
        }
    }

    // ---- keyboard stream: reliable Cmd-release detection (see glasstab) ----
    function handleKey(line) {
        if (line.indexOf("KEYBOARD_KEY") === -1) return;
        const pressed = line.indexOf(" pressed") !== -1;
        if (line.indexOf("KEY_LEFTMETA") !== -1 || line.indexOf("KEY_RIGHTMETA") !== -1) {
            metaDown = pressed;
            if (!pressed) metaReleased();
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

    IpcHandler {
        target: "wheel"
        function press(): void { root.press(); }
        function toggle(): void { root.toggle(); }
        function cancel(): void { root.dismiss(); }
    }

    // ---- UI ----------------------------------------------------------------
    PanelWindow {
        id: panel
        visible: root.active
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "glasswheel"
        WlrLayershell.keyboardFocus: root.active
            ? WlrKeyboardFocus.Exclusive
            : WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore
        anchors { top: true; bottom: true; left: true; right: true }

        Item {
            id: keyCatcher
            anchors.fill: parent
            focus: true

            Connections {
                target: panel
                function onVisibleChanged() {
                    if (panel.visible) keyCatcher.forceActiveFocus();
                }
            }

            Keys.onPressed: (event) => {
                switch (event.key) {
                case Qt.Key_Escape:  root.dismiss(); event.accepted = true; break;
                case Qt.Key_Tab:
                case Qt.Key_Right:
                case Qt.Key_Down:    root.rotate(1); event.accepted = true; break;
                case Qt.Key_Backtab:
                case Qt.Key_Left:
                case Qt.Key_Up:      root.rotate(-1); event.accepted = true; break;
                case Qt.Key_Return:
                case Qt.Key_Enter:
                case Qt.Key_Space:   root.commit(); event.accepted = true; break;
                }
            }
            // in-window fallback for the release, mirroring the stream
            Keys.onReleased: (event) => {
                if (event.key === Qt.Key_Super_L || event.key === Qt.Key_Super_R
                        || event.key === Qt.Key_Meta) {
                    root.metaReleased();
                    event.accepted = true;
                }
            }

            // dim sheet: pushes the surface past the layerrule's ignore_alpha,
            // so the compositor blurs + darkens everything behind the wheel
            Rectangle {
                anchors.fill: parent
                color: "black"
                opacity: root.active ? 0.15 : 0
                Behavior on opacity {
                    NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                }
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                onPositionChanged: (mouse) => {
                    const seg = root.segmentAt(mouse.x, mouse.y);
                    if (seg !== -1) root.selected = seg;
                }
                onClicked: (mouse) => {
                    const seg = root.segmentAt(mouse.x, mouse.y);
                    if (seg !== -1) { root.selected = seg; root.commit(); }
                    else root.dismiss();
                }
            }

            Item {
                id: wheelGroup
                anchors.fill: parent

                // settle-in: grow from the cursor point with a slight overshoot
                property real openScale: root.active ? 1 : 0.90
                opacity: root.active ? 1 : 0
                transform: Scale {
                    origin.x: root.cx
                    origin.y: root.cy
                    xScale: wheelGroup.openScale
                    yScale: wheelGroup.openScale
                }
                Behavior on opacity   { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                Behavior on openScale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }

                Canvas {
                    id: wheel
                    x: root.cx - (root.outerR + 6)
                    y: root.cy - (root.outerR + 6)
                    width: (root.outerR + 6) * 2
                    height: (root.outerR + 6) * 2

                    onImageLoaded: requestPaint()

                    onPaint: {
                        const ctx = getContext("2d");
                        const c = width / 2;
                        const n = root.profiles.length;
                        ctx.reset();
                        if (n === 0) return;
                        // flat looks: hard offset disc shadow under the wheel
                        if (wheelLook.flat) {
                            ctx.beginPath();
                            ctx.arc(c + wheelLook.shadowX, c + wheelLook.shadowY,
                                    root.outerR, 0, 2 * Math.PI);
                            ctx.fillStyle = wheelLook.shadowColor;
                            ctx.fill();
                        }
                        const step = 2 * Math.PI / n;
                        for (let i = 0; i < n; i++) {
                            const p = root.profiles[i];
                            const isSel = i === root.selected;
                            const a0 = -Math.PI / 2 + (i - 0.5) * step + 0.02;
                            const a1 = a0 + step - 0.04;
                            const seg = () => {
                                ctx.beginPath();
                                ctx.arc(c, c, root.outerR, a0, a1, false);
                                ctx.arc(c, c, root.innerR, a1, a0, true);
                                ctx.closePath();
                            };
                            const url = p.thumb ? "file://" + p.thumb : "";
                            if (url && wheel.isImageLoaded(url)) {
                                // wallpaper fills the wedge; veil dims the rest
                                ctx.save();
                                seg(); ctx.clip();
                                ctx.drawImage(url, c - root.outerR, c - root.outerR,
                                              root.outerR * 2, root.outerR * 2);
                                ctx.restore();
                                seg();
                                ctx.fillStyle = isSel
                                    ? Qt.alpha(p.accent, 0.10)
                                    : Qt.rgba(0, 0, 0, 0.45);
                                ctx.fill();
                            } else {
                                seg();
                                ctx.fillStyle = Qt.alpha(p.accent, isSel ? 0.60 : 0.28);
                                ctx.fill();
                            }
                            seg();
                            if (wheelLook.flat && wheelLook.borderColor !== "") {
                                ctx.lineWidth = isSel
                                    ? wheelLook.borderWidth + 1.5 : wheelLook.borderWidth;
                                ctx.strokeStyle = wheelLook.borderColor;
                            } else {
                                ctx.lineWidth = isSel ? 3 : 1;
                                ctx.strokeStyle = isSel
                                    ? Qt.rgba(1, 1, 1, 0.90)
                                    : Qt.rgba(1, 1, 1, 0.30);
                            }
                            ctx.stroke();
                        }
                    }
                }

                // segment labels at ring midline
                Repeater {
                    model: root.profiles
                    Text {
                        required property var modelData
                        required property int index
                        readonly property real midA:
                            (-90 + index * root.segStep) * Math.PI / 180
                        readonly property real midR: (root.innerR + root.outerR) / 2
                        x: root.cx + midR * Math.cos(midA) - width / 2
                        y: root.cy + midR * Math.sin(midA) - height / 2
                        text: modelData.label
                        color: "white"
                        font.family: wheelLook.font
                        font.pixelSize: 15
                        font.weight: index === root.selected ? Font.DemiBold : Font.Medium
                        style: Text.Outline
                        styleColor: Qt.rgba(0, 0, 0, 0.55)
                    }
                }

                // glass hub: shows the aimed profile, or how to use the wheel
                Rectangle {
                    x: root.cx - root.innerR + 10
                    y: root.cy - root.innerR + 10
                    width: (root.innerR - 10) * 2
                    height: (root.innerR - 10) * 2
                    radius: width / 2
                    color: wheelLook.flat ? wheelLook.surface : Qt.rgba(1, 1, 1, 0.14)
                    border.width: wheelLook.flat ? wheelLook.borderWidth : 1
                    border.color: wheelLook.flat && wheelLook.borderColor !== ""
                        ? wheelLook.borderColor : Qt.rgba(1, 1, 1, 0.35)

                    Text {
                        anchors.centerIn: parent
                        width: parent.width - 16
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: root.selected >= 0 && root.selected < root.profiles.length
                            ? root.profiles[root.selected].label
                            : "Theme"
                        color: wheelLook.flat ? wheelLook.ink : "white"
                        font.family: wheelLook.font
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                        style: Text.Outline
                        styleColor: Qt.rgba(0, 0, 0, 0.55)
                    }
                }
            }
        }
    }

    // repaint the canvas whenever the model or highlight moves
    onSelectedChanged: wheel.requestPaint()
    onProfilesChanged: wheel.requestPaint()
    onActiveChanged: if (active) wheel.requestPaint()
}
