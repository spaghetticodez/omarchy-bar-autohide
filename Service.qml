import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import qs.Commons

// Hide the bar. A one-pixel edge reveals it; the pointer leaving that band hides it again.
// Third-party services only get barHidden, the bar size, and position, so leave-detection
// is a cursor poll after the pointer leaves the edge. The poll does not cover the bar, so clicks still land.
Item {
  id: root

  readonly property int revealThickness: 1
  readonly property int hideDelayMs: 1000

  property var shell: null
  property bool autoRevealed: false
  property bool togglePending: false
  property bool issuedHidden: false
  property bool desiredHidden: false
  property var hoveredScreens: ({})
  readonly property bool edgeHovered: Object.values(hoveredScreens).some(function(value) { return value === true })
  property bool pointerInBarBand: false

  readonly property var bar: shell ? shell.bar : null
  readonly property string position: bar && bar.position ? bar.position : "top"
  readonly property bool vertical: position === "left" || position === "right"
  readonly property bool barHidden: !!(bar && bar.barHidden)
  readonly property bool holding: edgeHovered || pointerInBarBand

  // Issue one omarchy-toggle-bar command. `on` creates the bar-off flag,
  // which hides the bar. The command also asks the shell to re-read the
  // flag; a raw touch can be missed. Callers must go through requestHidden()
  // so toggles never race; only Component.onDestruction calls this directly.
  function issueToggle(hidden) {
    Util.execArgv(["omarchy-toggle-bar", hidden ? "on" : "off"])
  }

  // Record the latest visibility intent. While a toggle is in flight, newer
  // intents coalesce into desiredHidden and are pumped when the in-flight
  // toggle is confirmed by barHiddenChanged (or the timeout fires).
  function requestHidden(hidden) {
    desiredHidden = hidden
    pumpToggle()
  }

  function pumpToggle(knownHidden) {
    if (togglePending) return
    // Already in the desired state. Before the shell injects bar, barHidden
    // reads false, so issue anyway in that case. knownHidden lets the
    // barHiddenChanged handler pass the signal's source value, which can
    // arrive before the barHidden binding updates.
    const currentHidden = knownHidden !== undefined ? knownHidden : barHidden
    if (shell && currentHidden === desiredHidden) return
    issuedHidden = desiredHidden
    togglePending = true
    toggleTimeout.restart()
    issueToggle(desiredHidden)
  }

  // Each screen's trigger reports hover by screen name. A single shared flag
  // let one screen's exit clear another screen's hover, so track the set.
  function setEdgeHovered(screenName, hovered) {
    const key = String(screenName || "")
    if ((hoveredScreens[key] === true) === hovered) return
    const next = Object.assign({}, hoveredScreens)
    if (hovered) next[key] = true
    else delete next[key]
    hoveredScreens = next
  }

  // Drop hover entries for screens that no longer exist, so a trigger
  // destroyed while hovered (for example a screen unplug) cannot pin
  // edgeHovered true forever.
  function pruneHoveredScreens(screenNames) {
    const present = {}
    for (const name of screenNames || []) present[String(name || "")] = true
    let changed = false
    const next = Object.assign({}, hoveredScreens)
    for (const key of Object.keys(next)) {
      if (!present[key]) {
        delete next[key]
        changed = true
      }
    }
    if (changed) hoveredScreens = next
  }

  function hideBar() {
    if (!autoRevealed || barHidden || holding) return
    autoRevealed = false
    pointerInBarBand = false
    requestHidden(true)
  }

  function showBar() {
    if (!barHidden) {
      autoRevealed = true
      // A pending hide would otherwise land under the pointer. Cancel it.
      if (togglePending && desiredHidden) desiredHidden = false
      return
    }
    autoRevealed = true
    requestHidden(false)
  }

  // A notch can make the bar thicker on one screen. Omarchy 4.5 reports that
  // through barSizeFor(); older shells only have barSize.
  function bandSize(screen) {
    let size = 0
    if (bar && typeof bar.barSizeFor === "function") {
      const perScreen = Number(bar.barSizeFor(String(screen.name || "")))
      if (Number.isFinite(perScreen) && perScreen > 0) size = perScreen
    }
    if (!size && bar) {
      const fallback = Number(bar.barSize)
      if (Number.isFinite(fallback) && fallback > 0) size = fallback
    }
    return Math.max(1, size || 30)
  }

  // Parse `hyprctl cursorpos` output. Returns [x, y], or null when the
  // sample carries no position, so callers fail closed instead of keeping
  // the last answer.
  function parseCursorSample(text) {
    const parts = String(text || "").trim().split(",")
    if (parts.length < 2 || parts[0].trim() === "" || parts[1].trim() === "") return null
    const px = Number(parts[0])
    const py = Number(parts[1])
    if (Number.isNaN(px) || Number.isNaN(py)) return null
    return [px, py]
  }

  function cursorInBarBand(px, py) {
    const screens = Quickshell.screens || []
    for (let i = 0; i < screens.length; ++i) {
      const s = screens[i]
      if (!s) continue
      const sx = Number(s.x || 0)
      const sy = Number(s.y || 0)
      const sw = Number(s.width || 0)
      const sh = Number(s.height || 0)
      if (sw <= 0 || sh <= 0) continue
      if (px < sx || px >= sx + sw || py < sy || py >= sy + sh) continue
      const size = bandSize(s)
      if (position === "top") return py < sy + size
      if (position === "bottom") return py >= sy + sh - size
      if (position === "left") return px < sx + size
      if (position === "right") return px >= sx + sw - size
    }
    return false
  }

  Process {
    id: cursorProbe

    running: false
    command: ["hyprctl", "cursorpos"]
    stdout: StdioCollector {
      onStreamFinished: {
        if (!root.autoRevealed || root.barHidden) return
        const sample = root.parseCursorSample(this.text)
        if (!sample) {
          root.pointerInBarBand = false
          return
        }
        root.pointerInBarBand = root.cursorInBarBand(sample[0], sample[1])
      }
    }
  }

  Timer {
    id: toggleTimeout
    interval: 2000
    onTriggered: {
      if (!root.togglePending) return
      // No confirmation yet (shell not injected, or the toggle changed
      // nothing). Keep waiting while bar is unknown; otherwise assume the
      // toggle landed and pump any newer intent.
      if (!root.bar) {
        restart()
        return
      }
      root.togglePending = false
      if (root.desiredHidden !== root.barHidden) root.pumpToggle()
    }
  }

  Timer {
    interval: 200
    repeat: true
    running: root.autoRevealed && !root.barHidden && !root.edgeHovered
    onTriggered: if (!cursorProbe.running) cursorProbe.running = true
    onRunningChanged: if (!running) root.pointerInBarBand = false
  }

  Timer {
    interval: root.hideDelayMs
    running: root.autoRevealed && !root.barHidden && !root.holding
    onTriggered: root.hideBar()
  }

  Connections {
    target: root.bar
    function onBarHiddenChanged() {
      // The signal can arrive before the root.barHidden binding updates.
      const hidden = root.bar.barHidden
      if (hidden) {
        root.autoRevealed = false
        root.pointerInBarBand = false
      }
      // Only a change matching the in-flight toggle confirms it. An external
      // change leaves togglePending alone, so a racing command still owns
      // the next pump (bounded by toggleTimeout).
      if (root.togglePending && hidden === root.issuedHidden) {
        root.togglePending = false
        if (root.desiredHidden !== hidden)
          root.pumpToggle(hidden)
      }
    }
  }

  Connections {
    target: Quickshell
    function onScreensChanged() {
      root.pruneHoveredScreens(Quickshell.screens.map(function(screen) { return screen ? screen.name : "" }))
    }
  }

  Variants {
    model: Quickshell.screens

    delegate: Component {
      PanelWindow {
        required property var modelData

        screen: modelData
        visible: root.barHidden || root.autoRevealed
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        implicitWidth: root.vertical ? root.revealThickness : 0
        implicitHeight: root.vertical ? 0 : root.revealThickness

        anchors {
          top: root.position === "top" || root.vertical
          bottom: root.position === "bottom" || root.vertical
          left: root.position === "left" || !root.vertical
          right: root.position === "right" || !root.vertical
        }

        WlrLayershell.namespace: "omarchy-bar-autohide-trigger"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        HoverHandler {
          onHoveredChanged: {
            root.setEdgeHovered(modelData.name, hovered)
            if (hovered) root.showBar()
          }
        }
      }
    }
  }

  Component.onCompleted: root.requestHidden(true)
  // The service is dying, so bypass the queue and show the bar directly.
  Component.onDestruction: root.issueToggle(false)
}
