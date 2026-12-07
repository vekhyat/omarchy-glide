import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Windows-style window switcher for the current workspace, with live previews.
//
// Swipe: the touchpad reader below follows a 3-finger swipe as the fingers
// move (Hyprland's own gesture actions only fire once the fingers lift). The
// switcher opens once the swipe is clearly horizontal, the selection moves one
// window per stepDistance of travel, left to right as the windows sit on
// screen and stopping at the ends, and lifting the fingers picks.
//
// Alt+Tab: the global shortcuts below, bound in the user's Hyprland config
// (see README): most recent window first, wrapping, and releasing Alt picks.
//
// next/prev over IPC (no hold) pick once they stop for commitDelay ms.
// Clicking a preview or pressing Enter picks at once, Escape cancels.
Item {
  id: root

  property var shell: null
  property var manifest: null

  property bool opened: false
  property var windows: []
  property int selectedIndex: 0
  // Indexes into windows in the order steps visit them, and where in that
  // order the selection is. The same as the tile order, except for the
  // "mixed" order: tiles as the windows sit, steps most recent first.
  property var cycle: []
  property int cyclePos: 0
  // Swipes that arrive while the window list is still loading.
  property int pendingSteps: 0
  // Fingers are on the touchpad: wait for release instead of the timer.
  property bool held: false
  // Fingers lifted before the window list finished loading.
  property bool pendingRelease: false
  // "swipe": left to right on screen, stopping at the ends. "keys" (Alt+Tab):
  // most recent first, wrapping around, as on Windows.
  property string mode: "swipe"
  // Last good preview per window address (grab results, kept alive so their
  // urls stay valid). Hyprland gives no frames for a window that is off
  // screen, such as one scrolled away on the scrolling layout, so those show
  // the frame from the last time it was on screen instead.
  property var snapshots: ({})
  // Tiles name their workspace when Alt+Tab lists every workspace.
  property bool showWorkspaces: false

  readonly property int commitDelay: 650
  // The highlight slides between tiles and the picked tile grows a little.
  // Off while the overlay first appears, so nothing slides in from a corner.
  readonly property real selectedScale: 1.04
  readonly property int moveDuration: Style.duration(90)
  // Between steps the highlight leans toward the next tile by this share of
  // the way, so it moves with the fingers instead of waiting for a full step.
  readonly property real leanShare: 0.3
  // Swipe travel toward the next step, -1 to 1, while the fingers are down.
  readonly property real swipeProgress: root.opened && root.held && root.mode === "swipe"
    && root.swipeLock === "horizontal"
    ? Math.max(-1, Math.min(1, root.swipeDx / root.stepDistance)) : 0
  property bool animate: false
  // Alt+Tab shows the overlay only once Alt is held this long (a setting),
  // so a quick tap swaps to the last window without a flash, as on Windows.
  readonly property int revealDelay: root.settings.altTabDelay
  property bool revealed: false

  // User settings, edited in the settings window (Settings.qml) and kept in
  // this plugin's entry in ~/.config/omarchy/shell.json. Distances are
  // libinput's unaccelerated units; a full slide across a laptop touchpad is
  // roughly 400.
  readonly property string pluginId: "io.github.vekhyat.glide"
  readonly property var defaults: ({
    swipeEnabled: true,
    swipeFingers: 3,
    stepDistance: 105,
    reverseSwipe: false,
    swipeOrder: "position",
    wrapSwipe: false,
    previewHeight: 170,
    // Alt+Tab: "always", or "fullscreen" to show previews only over a full
    // screen app and otherwise cycle windows as stock Omarchy does.
    altTabPreviews: "always",
    altTabOrder: "recent",
    // "workspace" or "all" (every regular workspace).
    altTabScope: "workspace",
    altTabDelay: 140,
    // Set once Glide Settings has opened by itself after install.
    setupSeen: false
  })
  property var settings: defaults
  property bool hasEntry: false
  property bool settingsLoaded: false
  readonly property int swipeFingers: settings.swipeFingers
  readonly property real stepDistance: settings.stepDistance
  // Travel before deciding whether the swipe is horizontal (ours) or vertical
  // (left to Hyprland).
  readonly property real lockDistance: 15
  property bool swipeActive: false
  property string swipeLock: ""
  property real swipeDx: 0
  property real swipeDy: 0

  property color background: Commons.Color.menu.background
  property color foreground: Commons.Color.menu.text
  property color border: Commons.Color.menu.border
  property var borderSpec: Border.surfaceSpec("menu", "border", border, Math.max(1, Style.space(2)))
  property color selectedBackground: Commons.Color.menu.selectedBackground
  property color accent: Commons.Color.accent
  readonly property int cornerRadius: Style.cornerRadius
  property string fontFamily: Style.font.menuFamily
  property int gap: Style.space(12)
  // Narrowest tile, so a small window still has room for its title.
  property int minTileWidth: Style.space(110)

  // The focused screen in logical pixels, the units hyprctl gives window
  // sizes in.
  readonly property size screenSize: {
    var m = Hyprland.focusedMonitor
    if (!m || !m.width || !m.height) return Qt.size(1920, 1080)
    var scale = m.scale || 1
    var rotated = m.lastIpcObject && m.lastIpcObject.transform % 2 === 1
    return rotated ? Qt.size(m.height / scale, m.width / scale) : Qt.size(m.width / scale, m.height / scale)
  }

  // One scale for every preview, so each shows its window at its real size
  // next to the others: a window as tall as the screen is previewHeight
  // tall, a half-height one half that. The whole row shrinks together when
  // it would not fit across the screen.
  readonly property real previewScale: {
    var scale = Style.space(root.settings.previewHeight) / root.screenSize.height
    var n = root.windows.length
    if (n === 0) return scale
    var available = root.screenSize.width - Style.gapsOut * 4 - root.gap * (n + 1)
    // Tiles held at minTileWidth do not shrink, so settle in a few rounds.
    for (var round = 0; round < 4; round++) {
      var fixed = 0, scaled = 0
      for (var i = 0; i < n; i++) {
        var w = root.windows[i].width * scale + root.gap
        if (w <= root.minTileWidth) fixed += root.minTileWidth
        else scaled += w
      }
      if (fixed + scaled <= available || scaled === 0) break
      scale *= Math.max(0.05, (available - fixed) / scaled)
    }
    return scale
  }

  function previewSize(win) {
    return Qt.size(Math.max(1, Math.round(win.width * root.previewScale)),
                   Math.max(1, Math.round(win.height * root.previewScale)))
  }

  // Runs a change that moves the highlight, then lets it slide on from where
  // it was on screen, lean included, instead of from the old tile.
  function moveHighlight(change) {
    var before = root.animate ? highlight.x : NaN
    change()
    if (!isNaN(before)) highlight.settleFrom(before)
  }

  function step(delta) {
    if (root.opened) {
      root.moveHighlight(function() { root.select(root.cyclePos + delta) })
      if (!root.held) commitTimer.restart()
      return
    }
    root.pendingSteps += delta
    root.queryClients()
  }

  // Asks Hyprland for its windows over its request socket, which answers in
  // well under a millisecond; hyprctl takes about 5 ms to start. Any socket
  // trouble falls back to hyprctl.
  property bool loading: false
  property string socketReply: ""

  function queryClients() {
    if (root.loading) return
    root.loading = true
    root.socketReply = ""
    if (clientsSocket.path !== "") clientsSocket.connected = true
    else clientsProc.running = true
  }

  function hold(mode) {
    root.mode = mode
    root.held = true
    root.pendingRelease = false
    commitTimer.stop()
  }

  function release() {
    root.held = false
    if (root.loading) root.pendingRelease = true
    else if (root.opened) root.commit()
  }

  function keyStep(delta) {
    if (!root.opened && !root.loading) root.hold("keys")
    root.step(delta)
  }

  // A swipe stops at the ends instead of wrapping unless the user turned
  // wrapping on, so swiping right never lands on a window to the left.
  // Alt+Tab wraps.
  function select(pos) {
    var n = root.cycle.length
    if (n === 0) return
    if (root.mode === "keys" || root.settings.wrapSwipe) root.cyclePos = ((pos % n) + n) % n
    else root.cyclePos = Math.max(0, Math.min(n - 1, pos))
    root.selectedIndex = root.cycle[root.cyclePos]
  }

  // The window one step away in the given direction, or -1 at an end.
  function neighbourIndex(direction) {
    var n = root.cycle.length
    var pos = root.cyclePos + direction
    if (root.mode === "keys" || root.settings.wrapSwipe) pos = ((pos % n) + n) % n
    return pos >= 0 && pos < n ? root.cycle[pos] : -1
  }

  // Left to right as the windows sit on screen (top to bottom on ties), so
  // swiping right moves right and the tiles keep their places between
  // switches. Hyprland's own client list reorders whenever a window is raised.
  function orderWindows(clients) {
    return clients.slice().sort(function(a, b) {
      return (a.workspace.id - b.workspace.id) || (a.at[0] - b.at[0]) || (a.at[1] - b.at[1]) || (a.address < b.address ? -1 : 1)
    })
  }

  function toplevelFor(address) {
    var bare = String(address).replace(/^0x/, "")
    var toplevels = Hyprland.toplevels.values
    for (var i = 0; i < toplevels.length; i++) {
      if (toplevels[i].address === bare) return toplevels[i].wayland
    }
    return null
  }

  function iconFor(appId) {
    var entry = DesktopEntries.heuristicLookup(appId)
    return Quickshell.iconPath(entry && entry.icon ? entry.icon : appId, true)
  }

  function load(text, fromSocket) {
    var clients
    try {
      clients = JSON.parse(text)
    } catch (e) {
      if (fromSocket) {
        clientsProc.running = true
        return
      }
      clients = []
    }
    root.loading = false
    var steps = root.pendingSteps
    var released = root.pendingRelease
    root.pendingSteps = 0
    root.pendingRelease = false
    var keys = root.mode === "keys"

    // Alt+Tab set to previews over full screen apps only: anywhere else it
    // cycles focus in layout order, as stock Omarchy's Alt+Tab does.
    if (keys && root.settings.altTabPreviews === "fullscreen" && steps !== 0) {
      var focused = null
      for (var f = 0; f < clients.length; f++) {
        if (!focused || clients[f].focusHistoryID < focused.focusHistoryID) focused = clients[f]
      }
      if (!focused || (focused.fullscreen || 0) < 2) {
        root.held = false
        for (var n = 0; n < Math.abs(steps); n++)
          Hyprland.dispatch("hl.dsp.window.cycle_next({ next = " + (steps > 0) + " })")
        Hyprland.dispatch("hl.dsp.window.bring_to_top()")
        return
      }
    }

    // Alt+Tab can take every regular workspace (special ones have ids below 1).
    var everywhere = keys && root.settings.altTabScope === "all"
    var workspace = Hyprland.focusedWorkspace
    var workspaceId = workspace ? workspace.id : null
    var here = clients.filter(function(c) {
      return c.mapped && !c.hidden && c.workspace
        && (everywhere ? c.workspace.id > 0 : c.workspace.id === workspaceId)
    })
    if (here.length < 2 || steps === 0) return
    root.forgetClosed(clients)
    root.showWorkspaces = everywhere

    // Tiles most recent first, or as the windows sit. "mixed" keeps the
    // tiles as the windows sit but steps through them most recent first.
    var order = keys ? root.settings.altTabOrder : root.settings.swipeOrder
    var ordered = order === "recent"
      ? here.slice().sort(function(a, b) { return a.focusHistoryID - b.focusHistoryID })
      : root.orderWindows(here)
    var cycle = ordered.map(function(c, i) { return i })
    if (order === "mixed") {
      cycle.sort(function(a, b) { return ordered[a].focusHistoryID - ordered[b].focusHistoryID })
    }
    // Start from the focused window, whatever order the list is in.
    var active = 0
    for (var i = 1; i < cycle.length; i++) {
      if (ordered[cycle[i]].focusHistoryID < ordered[cycle[active]].focusHistoryID) active = i
    }
    root.cycle = cycle

    root.windows = ordered.map(function(c) {
      return {
        address: String(c.address),
        title: String(c.title || c.class || ""),
        appId: String(c.class || ""),
        workspace: String(c.workspace.name || c.workspace.id),
        width: c.size && c.size[0] > 0 ? c.size[0] : root.screenSize.width,
        height: c.size && c.size[1] > 0 ? c.size[1] : root.screenSize.height,
        toplevel: root.toplevelFor(c.address)
      }
    })
    root.select(active + steps)
    root.opened = true
    if (root.mode === "keys" && root.held && !released && root.revealDelay > 0) revealTimer.restart()
    else root.revealed = true
    if (released) root.commit()
    else if (!root.held) commitTimer.restart()
  }

  function remember(address, view) {
    view.grabToImage(function(result) {
      var next = Object.assign({}, root.snapshots)
      next[address] = result
      root.snapshots = next
    })
  }

  function forgetClosed(clients) {
    var open = {}
    for (var i = 0; i < clients.length; i++) open[String(clients[i].address)] = true
    var next = {}
    for (var address in root.snapshots) {
      if (open[address]) next[address] = root.snapshots[address]
    }
    root.snapshots = next
  }

  // One `libinput debug-events` line, already filtered to swipe events.
  function readSwipe(line) {
    var m = /GESTURE_SWIPE_(BEGIN|UPDATE|END)\s+(?:\d+\s+)?\+[\d.]+s\s+(\d+)\s*(.*)/.exec(line)
    if (!m) return
    var kind = m[1]
    if (kind === "BEGIN") {
      root.swipeActive = parseInt(m[2]) === root.swipeFingers
      root.swipeLock = ""
      root.swipeDx = 0
      root.swipeDy = 0
      return
    }
    if (kind === "END") {
      if (root.swipeActive && root.swipeLock === "horizontal") root.release()
      root.swipeActive = false
      return
    }
    if (!root.swipeActive) return
    var d = /\(\s*(-?[\d.]+)\/\s*(-?[\d.]+) unaccelerated\)/.exec(m[3])
    if (!d) return
    root.swipeDx += parseFloat(d[1]) * (root.settings.reverseSwipe ? -1 : 1)
    root.swipeDy += parseFloat(d[2])

    if (root.swipeLock === "" && Math.abs(root.swipeDx) + Math.abs(root.swipeDy) >= root.lockDistance) {
      root.swipeLock = Math.abs(root.swipeDx) > Math.abs(root.swipeDy) ? "horizontal" : "vertical"
      if (root.swipeLock === "horizontal") {
        // Open on the neighbouring window right away, as Windows does.
        root.hold("swipe")
        root.step(root.swipeDx > 0 ? 1 : -1)
        root.swipeDx = 0
      }
    }
    if (root.swipeLock !== "horizontal") return

    // Fingers moving right (positive dx) select the window to the right.
    var steps = Math.trunc(root.swipeDx / root.stepDistance)
    if (steps !== 0) {
      root.moveHighlight(function() {
        root.swipeDx -= steps * root.stepDistance
        root.step(steps)
      })
    }
  }

  // Settings as stored, with anything missing or invalid taken from defaults.
  function readSettings(text) {
    var entry = null
    root.hasEntry = false
    try {
      var plugins = JSON.parse(text).plugins || []
      for (var i = 0; i < plugins.length; i++) {
        if (plugins[i] && plugins[i].id === root.pluginId) {
          entry = plugins[i]
          root.hasEntry = true
        }
      }
    } catch (e) {
      return
    }
    var next = Object.assign({}, root.defaults)
    for (var key in root.defaults) {
      if (entry && typeof entry[key] === typeof root.defaults[key]) next[key] = entry[key]
    }
    next.swipeFingers = next.swipeFingers === 4 ? 4 : 3
    next.stepDistance = Math.max(30, Math.min(300, next.stepDistance))
    next.previewHeight = Math.max(80, Math.min(360, next.previewHeight))
    if (next.swipeOrder !== "recent" && next.swipeOrder !== "mixed") next.swipeOrder = "position"
    if (next.altTabPreviews !== "fullscreen") next.altTabPreviews = "always"
    if (next.altTabOrder !== "position" && next.altTabOrder !== "mixed") next.altTabOrder = "recent"
    if (next.altTabScope !== "all") next.altTabScope = "workspace"
    next.altTabDelay = Math.max(0, Math.min(500, Math.round(next.altTabDelay)))
    if (JSON.stringify(next) !== JSON.stringify(root.settings)) root.settings = next
    root.settingsLoaded = true
  }

  // Applies at once; writes shell.json once the user stops changing things.
  function setSetting(key, value) {
    if (!(key in root.defaults)) return
    var next = Object.assign({}, root.settings)
    next[key] = value
    root.settings = next
    saveTimer.restart()
  }

  function resetSettings() {
    var next = Object.assign({}, root.defaults)
    next.setupSeen = root.settings.setupSeen
    root.settings = next
    saveTimer.restart()
  }

  function commit() {
    commitTimer.stop()
    var win = root.windows[root.selectedIndex]
    root.cancel()
    if (!win || !/^0x[0-9a-f]+$/i.test(win.address)) return
    var target = "window = \"address:" + win.address + "\""
    Hyprland.dispatch("hl.dsp.focus({ " + target + " })")
    Hyprland.dispatch("hl.dsp.window.alter_zorder({ mode = \"top\", " + target + " })")
  }

  function cancel() {
    root.animate = false
    commitTimer.stop()
    revealTimer.stop()
    root.revealed = false
    root.held = false
    root.opened = false
    root.windows = []
    root.cycle = []
  }

  FileView {
    path: Quickshell.env("HOME") + "/.config/omarchy/shell.json"
    watchChanges: true
    onFileChanged: reload()
    onLoaded: root.readSettings(text())
  }

  // A "Glide Settings" entry in the app launcher, written by the plugin
  // itself so installing the plugin is enough. Rewritten only when missing
  // or out of date; removing the plugin leaves it behind (delete the file).
  readonly property string launcherEntry:
    "[Desktop Entry]\n" +
    "Type=Application\n" +
    "Name=Glide Settings\n" +
    "Comment=Touchpad swipe window switcher: fingers, speed, order, previews\n" +
    "Exec=omarchy-shell shell toggle " + root.pluginId + "\n" +
    "Icon=preferences-desktop-touchpad\n" +
    "Terminal=false\n" +
    "Categories=Settings;\n" +
    "Keywords=swipe;touchpad;gesture;window;switcher;alt-tab;previews;\n"

  FileView {
    id: launcherFile
    path: (Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share")
      + "/applications/" + root.pluginId + ".desktop"
    printErrors: false
    onLoaded: if (text() !== root.launcherEntry) setText(root.launcherEntry)
    onLoadFailed: function(error) { setText(root.launcherEntry) }
    onSaveFailed: function(error) { console.warn("glide: could not write the launcher entry " + path) }
  }

  Timer {
    id: saveTimer
    interval: 400
    onTriggered: {
      var saved = root.shell && typeof root.shell.updateEntryInline === "function"
        && root.shell.updateEntryInline(root.pluginId, root.settings)
      // false also means nothing changed, so only a missing entry is a failure.
      if (!saved && !root.hasEntry)
        console.warn("glide: settings not saved: no plugins[] entry for " + root.pluginId + " in shell.json")
    }
  }

  Timer {
    id: revealTimer
    interval: root.revealDelay
    onTriggered: if (root.opened) root.revealed = true
  }

  Timer {
    id: commitTimer
    interval: root.commitDelay
    onTriggered: root.commit()
  }

  Socket {
    id: clientsSocket
    readonly property string signature: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || ""
    path: signature ? Quickshell.env("XDG_RUNTIME_DIR") + "/hypr/" + signature + "/.socket.sock" : ""
    parser: SplitParser {
      splitMarker: ""
      onRead: function(data) { root.socketReply += data }
    }
    // Hyprland closes the connection once it has answered.
    onConnectedChanged: {
      if (connected) {
        write("j/clients")
        flush()
      } else if (root.loading && !clientsProc.running) {
        var reply = root.socketReply
        root.socketReply = ""
        root.load(reply, true)
      }
    }
    // Hyprland hanging up after its answer reports PeerClosedError (1) just
    // before the disconnect; that one is the normal end, not a failure.
    onError: function(error) {
      if (error !== 1 && root.loading && !clientsProc.running) clientsProc.running = true
    }
  }

  Process {
    id: clientsProc
    command: ["hyprctl", "clients", "-j"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.load(text, false)
    }
  }

  // The touchpad's swipe events, as the fingers move. Needs libinput-tools and
  // the user in the `input` group. Retried in case the touchpad comes back
  // after a resume; given up after maxQuickFailures runs that end within a
  // minute, such as without read access.
  readonly property int maxQuickFailures: 5
  property int quickFailures: 0
  property real touchpadStarted: 0
  // For the settings window: "reading", "off", "starting", "no-touchpad",
  // "no-access", "no-libinput" or "gave-up".
  property string readerStatus: "starting"

  // Set while we stop the reader ourselves, so its exit is not a failure.
  property bool stoppingReader: false

  onSettingsChanged: {
    if (root.settings.swipeEnabled && !touchpadProc.running && !touchpadRetry.running) {
      root.quickFailures = 0
      touchpadProc.running = true
    } else if (!root.settings.swipeEnabled && touchpadProc.running) {
      touchpadRetry.stop()
      root.stoppingReader = true
      touchpadProc.running = false
      root.readerStatus = "off"
    } else if (!root.settings.swipeEnabled) {
      touchpadRetry.stop()
      root.readerStatus = "off"
    }
  }

  Process {
    id: touchpadProc
    running: true
    onRunningChanged: if (running) {
      root.touchpadStarted = Date.now()
      root.readerStatus = "reading"
    }
    command: ["bash", "-c",
      "for f in /sys/class/input/event*/device/name; do " +
      "  if grep -qi touchpad \"$f\"; then " +
      "    d=${f#/sys/class/input/}; " +
      // grep is the process the shell owns. setpriv ends libinput as soon as
      // grep stops (shell restart, plugin reload), which a broken pipe alone
      // would only do at the touchpad's next event.
      "    exec grep --line-buffered GESTURE_SWIPE < <(setpriv --pdeathsig TERM stdbuf -oL libinput debug-events --device /dev/input/${d%%/*}); " +
      "  fi; " +
      "done; echo 'no touchpad found' >&2; exit 1"]
    stdout: SplitParser {
      onRead: function(line) { root.readSwipe(line) }
    }
    stderr: SplitParser {
      onRead: function(line) {
        console.warn("glide: touchpad reader: " + line)
        if (/no touchpad found/.test(line)) root.readerStatus = "no-touchpad"
        else if (/permission denied|failed to open/i.test(line)) root.readerStatus = "no-access"
        else if (/not found|No such file/i.test(line)) root.readerStatus = "no-libinput"
      }
    }
    onExited: {
      // Turned off and maybe on again before the old reader finished exiting.
      if (root.stoppingReader) {
        root.stoppingReader = false
        if (root.settings.swipeEnabled) {
          root.quickFailures = 0
          touchpadProc.running = true
        }
        return
      }
      if (!root.settings.swipeEnabled) {
        root.readerStatus = "off"
        return
      }
      if (root.readerStatus === "reading") root.readerStatus = "starting"
      root.quickFailures = Date.now() - root.touchpadStarted < 60000 ? root.quickFailures + 1 : 0
      if (root.quickFailures < root.maxQuickFailures) touchpadRetry.start()
      else {
        if (root.readerStatus === "starting") root.readerStatus = "gave-up"
        console.warn("glide: touchpad reader keeps failing; giving up until the shell restarts")
      }
    }
  }

  // ---- Setup: what a fresh install still needs, and one-click fixes ----

  // Three-finger horizontal gestures of the user's own in ~/.config/hypr,
  // which would react to the same swipe: [{ file, line, text }].
  property var conflicts: []
  // "", "access", "gesture" or "alttab" while that fix runs.
  property string fixing: ""
  // Why the last fix failed, for the settings window; "" when it worked.
  property string fixError: ""
  // Which fix that was.
  property string fixErrorWhat: ""
  readonly property bool needsAccess: root.settings.swipeEnabled
    && (root.readerStatus === "no-access" || root.readerStatus === "no-libinput" || root.readerStatus === "gave-up")
  readonly property bool setupNeeded: root.needsAccess || root.conflicts.length > 0

  // The Alt+Tab lines for ~/.config/hypr/bindings.lua. Every Alt+Tab goes to
  // the switcher, which applies the Alt+Tab settings; letting go of either
  // Alt key picks.
  readonly property string altTabSnippet:
    "-- Alt+Tab opens the window switcher (io.github.vekhyat.glide).\n" +
    "hl.unbind(\"ALT + TAB\")\n" +
    "hl.unbind(\"ALT + SHIFT + TAB\")\n" +
    "o.bind(\"ALT + TAB\", \"Window switcher: next\", hl.dsp.global(\"glide:next\"), { repeating = true })\n" +
    "o.bind(\"ALT + SHIFT + TAB\", \"Window switcher: previous\", hl.dsp.global(\"glide:prev\"), { repeating = true })\n" +
    "-- Letting go of Alt (keycodes 64/108) picks.\n" +
    "hl.on(\"input.keyboard.key\", function(keycode, _, pressed)\n" +
    "  if pressed == 0 and (keycode == 64 or keycode == 108) then\n" +
    "    hl.dispatch(hl.dsp.global(\"glide:pick\"))\n" +
    "  end\n" +
    "end)\n"

  // Run as root, after one password prompt: libinput-tools if it is
  // missing, and a udev rule that lets the user at the seat read touchpads,
  // and no other input device (unlike the `input` group, which includes
  // keyboards). Applies at once, without logging out.
  readonly property string accessScript:
    "set -e; " +
    "pacman -Q libinput-tools >/dev/null 2>&1 || pacman -S --needed --noconfirm libinput-tools; " +
    "printf '%s\\n' " +
    "'# Glide (io.github.vekhyat.glide): lets the user at the seat read touchpads, and no other input device.' " +
    "'SUBSYSTEM==\"input\", KERNEL==\"event*\", ENV{ID_INPUT_TOUCHPAD}==\"1\", TAG+=\"uaccess\"' " +
    "> /etc/udev/rules.d/70-glide-touchpad.rules; " +
    "udevadm control --reload; " +
    "udevadm trigger --action=change --subsystem-match=input; " +
    "udevadm settle"

  function refreshSetup() {
    if (!conflictScan.running) conflictScan.running = true
  }

  function fixAccess() {
    if (root.fixing !== "") return
    root.fixing = "access"
    root.fixError = ""
    fixProc.command = ["bash", "-c",
      "cmd=(/bin/sh -c \"$1\"); " +
      "omarchy-shell -q omarchy.polkit expect \"${cmd[*]}\" \"Glide needs to read your touchpad\"; " +
      "pkexec \"${cmd[@]}\"",
      "glide-setup", root.accessScript]
    fixProc.running = true
  }

  // Comments out each conflicting line, keeping a backup of the file once.
  function fixConflicts() {
    if (root.fixing !== "" || root.conflicts.length === 0) return
    var args = []
    for (var i = 0; i < root.conflicts.length; i++) {
      var c = root.conflicts[i]
      if (!/^\d+$/.test(String(c.line))) continue
      args.push(c.file, String(c.line))
    }
    if (args.length === 0) return
    root.fixing = "gesture"
    root.fixError = ""
    fixProc.command = ["bash", "-c",
      "set -e; " +
      "while [ $# -gt 1 ]; do " +
      "  cp -n \"$1\" \"$1.bak.glide\"; " +
      "  sed -i \"$2s/^/-- Off for Glide (io.github.vekhyat.glide): /\" \"$1\"; " +
      "  shift 2; " +
      "done; " +
      "hyprctl reload >/dev/null",
      "glide-setup"].concat(args)
    fixProc.running = true
  }

  // Whether the user's Hyprland bindings send Alt+Tab here.
  readonly property string bindingsPath: Quickshell.env("HOME") + "/.config/hypr/bindings.lua"
  property bool altTabBound: false
  property string bindingsText: ""
  FileView {
    id: bindingsFile
    path: root.bindingsPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      root.bindingsText = text()
      root.altTabBound = root.bindingsText.indexOf("glide:next") >= 0
    }
    onLoadFailed: function(error) {
      root.bindingsText = ""
      root.altTabBound = false
    }
  }

  // Appends the Alt+Tab lines to bindings.lua, after a backup.
  function setUpAltTab() {
    if (root.fixing !== "") return
    root.fixing = "alttab"
    root.fixError = ""
    fixProc.command = ["bash", "-c",
      "set -e; " +
      "f=\"$HOME/.config/hypr/bindings.lua\"; " +
      "cp \"$f\" \"$f.bak.glide.$(date +%s)\"; " +
      "printf '\\n%s' \"$1\" >> \"$f\"; " +
      "hyprctl reload >/dev/null",
      "glide-setup", root.altTabSnippet]
    fixProc.running = true
  }

  // bindings.lua without the Alt+Tab lines, or null when they cannot be told
  // apart from the user's own lines. The lines: the glide:next/prev binds,
  // the Alt key hook that sends glide:pick, the ALT + TAB unbinds and the
  // comments around them.
  function withoutAltTab(text) {
    var lines = text.split("\n")
    var unbind = /^\s*hl\.unbind\("ALT \+ (SHIFT \+ )?TAB"\)\s*$/
    var comment = /^\s*--/
    var ours = []
    for (var i = 0; i < lines.length; i++) {
      if (/glide:(next|prev)/.test(lines[i])) ours[i] = true
      if (/^\s*hl\.on\("input\.keyboard\.key"/.test(lines[i])) {
        var end = i
        while (end < lines.length && !/^end\)\s*$/.test(lines[end])) end++
        if (end === lines.length) return null
        if (lines.slice(i, end + 1).join("\n").indexOf("glide:pick") < 0) continue
        for (var k = i; k <= end; k++) ours[k] = true
        i = end
      }
    }
    var first = -1, last = -1
    for (var j = 0; j < lines.length; j++) {
      if (!ours[j]) continue
      if (first < 0) first = j
      last = j
    }
    if (first < 0) return null
    for (var m = first; m <= last; m++) {
      if (!ours[m] && !comment.test(lines[m]) && !unbind.test(lines[m]) && lines[m].trim() !== "") return null
    }
    while (first > 0 && (comment.test(lines[first - 1]) || unbind.test(lines[first - 1]))) first--
    lines.splice(first, last - first + 1)
    // Leave one blank line where the block was, not two.
    if (first > 0 && lines[first - 1].trim() === "" && (first === lines.length || lines[first].trim() === ""))
      lines.splice(first - 1, 1)
    return lines.join("\n")
  }

  // Takes the Alt+Tab lines back out of bindings.lua, after a backup, so
  // Alt+Tab is stock Omarchy's again.
  function removeAltTab() {
    if (root.fixing !== "") return
    var next = root.withoutAltTab(root.bindingsText)
    root.fixError = ""
    if (next === null) {
      console.warn("glide: could not tell the Alt+Tab lines in " + root.bindingsPath + " apart; remove them by hand")
      root.fixError = "failed"
      root.fixErrorWhat = "alttab"
      return
    }
    root.fixing = "alttab"
    fixProc.command = ["bash", "-c",
      "set -e; " +
      "f=\"$HOME/.config/hypr/bindings.lua\"; " +
      "cp \"$f\" \"$f.bak.glide.$(date +%s)\"; " +
      "printf '%s' \"$1\" > \"$f\"; " +
      "hyprctl reload >/dev/null",
      "glide-setup", next]
    fixProc.running = true
  }

  function restartReader() {
    touchpadRetry.stop()
    root.quickFailures = 0
    root.readerStatus = "starting"
    if (touchpadProc.running) {
      root.stoppingReader = true
      touchpadProc.running = false
    } else if (root.settings.swipeEnabled) {
      touchpadProc.running = true
    }
  }

  Process {
    id: fixProc
    stderr: StdioCollector { id: fixErrors; waitForEnd: true }
    onExited: function(code) {
      var what = root.fixing
      root.fixing = ""
      // 126/127 from pkexec: the password prompt was dismissed.
      if (code !== 0) root.fixError = (code === 126 || code === 127) ? "cancelled" : "failed"
      if (code !== 0) root.fixErrorWhat = what
      if (what === "alttab") bindingsFile.reload()
      if (code !== 0 && fixErrors.text) console.warn("glide: setup (" + what + "): " + fixErrors.text.trim())
      if (what === "access" && code === 0) root.restartReader()
      root.refreshSetup()
    }
  }

  Process {
    id: conflictScan
    command: ["bash", "-c",
      "grep -n -H -E '^[[:space:]]*hl\\.gesture\\(.*\\)[[:space:]]*$' \"$HOME\"/.config/hypr/*.lua 2>/dev/null " +
      "| grep -E \"fingers[[:space:]]*=[[:space:]]*$1([^0-9]|$)\" " +
      "| grep -E '\"(horizontal|left|right)\"' || true",
      "glide-scan", String(root.swipeFingers)]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var found = []
        var lines = text.split("\n")
        for (var i = 0; i < lines.length; i++) {
          var m = /^(.+?):(\d+):(.*)$/.exec(lines[i])
          if (m) found.push({ file: m[1], line: parseInt(m[2]), text: m[3].trim() })
        }
        root.conflicts = found
      }
    }
  }

  onSwipeFingersChanged: root.refreshSetup()
  Component.onCompleted: root.refreshSetup()

  // Right after install, open Glide Settings once, so setup is one click
  // instead of reading the README.
  Timer {
    id: firstRun
    interval: 2500
    running: true
    onTriggered: {
      if (!root.settingsLoaded || root.settings.setupSeen || !root.shell) return
      root.setSetting("setupSeen", true)
      if (typeof root.shell.summon === "function") root.shell.summon(root.pluginId, "")
      else root.shell.toggle(root.pluginId, "")
    }
  }

  Timer {
    id: touchpadRetry
    interval: 30000
    onTriggered: if (root.settings.swipeEnabled) touchpadProc.running = true
  }

  ShellIpc {
    target: "io.github.vekhyat.glide"

    function next(): void { root.step(1) }
    function prev(): void { root.step(-1) }
    function settings(): void { if (root.shell) root.shell.toggle(root.pluginId, "") }
  }

  GlobalShortcut {
    appid: "glide"
    name: "next"
    description: "Window switcher: next window"
    onPressed: root.keyStep(1)
  }

  GlobalShortcut {
    appid: "glide"
    name: "prev"
    description: "Window switcher: previous window"
    onPressed: root.keyStep(-1)
  }

  GlobalShortcut {
    appid: "glide"
    name: "pick"
    description: "Window switcher: pick the highlighted window (Alt released)"
    // A release bind reaches us as a "released" event; hyprctl dispatch and
    // press binds as "pressed". Either one picks.
    onPressed: if (root.held && root.mode === "keys") root.release()
    onReleased: if (root.held && root.mode === "keys") root.release()
  }

  component PlainText: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: root.fontFamily
    elide: Text.ElideRight
  }

  OverlayWindow {
    id: panel
    shown: root.opened && root.revealed
    WlrLayershell.namespace: "glide"

    onContentRevealedChanged: {
      if (!contentRevealed) return
      enter.restart()
      Qt.callLater(function() { if (root.opened) root.animate = true })
    }

    ParallelAnimation {
      id: enter
      NumberAnimation { target: card; property: "opacity"; from: 0; to: 1; duration: Style.duration(140); easing.type: Easing.OutCubic }
      NumberAnimation { target: card; property: "scale"; from: 0.96; to: 1; duration: Style.duration(180); easing.type: Easing.OutCubic }
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.cancel()
    }

    BorderSurface {
      id: card
      anchors.centerIn: parent
      width: tiles.implicitWidth + root.gap * 2
      height: tiles.implicitHeight + root.gap * 2
      radius: root.cornerRadius
      color: root.background
      borderSpec: root.borderSpec

      Item {
        id: keyCatcher
        anchors.fill: parent
        focus: true
        Component.onCompleted: forceActiveFocus()

        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_Escape) root.cancel()
          else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) root.commit()
          else if (event.key === Qt.Key_Right || event.key === Qt.Key_Tab) { root.step(1) }
          else if (event.key === Qt.Key_Left || event.key === Qt.Key_Backtab) { root.step(-1) }
          else return
          event.accepted = true
        }

        // Backup for the Alt release bind, once the switcher has focus.
        Keys.onReleased: function(event) {
          if (event.key === Qt.Key_Alt && root.held && root.mode === "keys") root.release()
        }
      }

      // One highlight behind the tiles, following the picked one.
      Rectangle {
        id: highlight
        readonly property Item target: {
          root.windows
          tileRepeater.count
          return tileRepeater.itemAt(root.selectedIndex)
        }
        readonly property real grow: root.selectedScale - 1
        // Where the picked tile is. The lean follows the fingers directly;
        // carry is the distance still to slide after a step, eased to 0.
        readonly property real baseX: target ? tiles.x + target.x - target.width * grow / 2 : 0
        property real carry: 0

        function settleFrom(before) {
          settle.stop()
          carry = before - baseX - lean
          settle.restart()
        }

        NumberAnimation {
          id: settle
          target: highlight
          property: "carry"
          to: 0
          duration: root.moveDuration
          easing.type: Easing.OutCubic
        }
        // The tile the next step lands on. In the "mixed" order it can sit
        // either side, so the lean heads toward wherever it is on screen.
        readonly property Item neighbour: {
          root.cycle
          tileRepeater.count
          var i = root.swipeProgress === 0 ? -1 : root.neighbourIndex(root.swipeProgress > 0 ? 1 : -1)
          return i >= 0 && i !== root.selectedIndex ? tileRepeater.itemAt(i) : null
        }
        readonly property real lean: !target ? 0
          : neighbour
            ? Math.abs(root.swipeProgress) * root.leanShare * (target.width + root.gap) * (neighbour.x > target.x ? 1 : -1)
            : root.swipeProgress * root.leanShare * (target.width + root.gap) * 0.25
              * (Commons.I18n.rightToLeft ? -1 : 1)
        visible: target !== null
        x: baseX + lean + carry
        y: target ? tiles.y + target.y - target.height * grow / 2 : 0
        width: target ? target.width * root.selectedScale : 0
        height: target ? target.height * root.selectedScale : 0
        radius: root.cornerRadius
        color: root.selectedBackground
        border.width: Math.max(2, Style.space(2))
        border.color: root.accent

        Behavior on y { enabled: root.animate; NumberAnimation { duration: root.moveDuration; easing.type: Easing.OutCubic } }
        Behavior on width { enabled: root.animate; NumberAnimation { duration: root.moveDuration; easing.type: Easing.OutCubic } }
        Behavior on height { enabled: root.animate; NumberAnimation { duration: root.moveDuration; easing.type: Easing.OutCubic } }
      }

      Row {
        id: tiles
        anchors.centerIn: parent
        spacing: root.gap

        Repeater {
          id: tileRepeater
          model: root.windows

          Rectangle {
            id: tile
            required property var modelData
            required property int index
            readonly property bool selected: index === root.selectedIndex
            readonly property size preview: root.previewSize(modelData)

            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(root.minTileWidth, preview.width + root.gap)
            height: header.height + preview.height + root.gap * 1.5
            radius: root.cornerRadius
            color: "transparent"
            scale: selected ? root.selectedScale : 1
            Behavior on scale { enabled: root.animate; NumberAnimation { duration: root.moveDuration; easing.type: Easing.OutCubic } }

            Row {
              id: header
              x: root.gap / 2
              y: root.gap / 2
              width: parent.width - root.gap
              spacing: Style.space(6)

              Image {
                id: icon
                width: Style.font.iconLarge
                height: width
                sourceSize: Qt.size(width * 2, height * 2)
                source: root.iconFor(tile.modelData.appId)
                anchors.verticalCenter: parent.verticalCenter
              }

              Rectangle {
                id: wsBadge
                visible: root.showWorkspaces
                anchors.verticalCenter: parent.verticalCenter
                width: visible ? wsLabel.implicitWidth + Style.space(10) : 0
                height: wsLabel.implicitHeight + Style.space(4)
                radius: Math.min(height / 2, root.cornerRadius)
                color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.12)
                PlainText {
                  id: wsLabel
                  anchors.centerIn: parent
                  text: tile.modelData.workspace
                  font.pixelSize: Style.font.caption
                }
              }

              PlainText {
                width: header.width - icon.width - header.spacing * (wsBadge.visible ? 2 : 1) - wsBadge.width
                text: tile.modelData.title
                font.pixelSize: Style.font.body
                anchors.verticalCenter: parent.verticalCenter
              }
            }

            // The window's own shape, at the shared scale.
            Item {
              id: previewBox
              x: (parent.width - width) / 2
              y: header.y + header.height + root.gap / 2
              width: tile.preview.width
              height: tile.preview.height

              ScreencopyView {
                id: shot
                anchors.centerIn: parent
                captureSource: tile.modelData.toplevel
                // Only the picked preview follows its window; the others keep
                // the frame captured when the switcher opened, so the copy
                // work stays the same however many windows are open.
                live: tile.selected
                constraintSize: Qt.size(previewBox.width, previewBox.height)
                // Wait a moment so the cached frame is a painted one.
                onHasContentChanged: if (hasContent) rememberTimer.start()
              }

              Timer {
                id: rememberTimer
                interval: 150
                onTriggered: if (shot.hasContent) root.remember(tile.modelData.address, shot)
              }

              // No live frame: the last one we saw, or failing that the icon.
              Image {
                readonly property var snapshot: root.snapshots[tile.modelData.address]
                visible: !shot.hasContent
                anchors.centerIn: parent
                width: snapshot ? parent.width : Math.min(parent.width, parent.height) / 2
                height: snapshot ? parent.height : Math.min(parent.width, parent.height) / 2
                fillMode: Image.PreserveAspectFit
                sourceSize: snapshot ? undefined : Qt.size(width * 2, height * 2)
                source: snapshot ? snapshot.url : root.iconFor(tile.modelData.appId)
              }
            }

            // Click only: selecting on hover would let a resting pointer
            // override the swipe.
            MouseArea {
              anchors.fill: parent
              onClicked: { root.selectedIndex = tile.index; root.commit() }
            }
          }
        }
      }
    }
  }
}
