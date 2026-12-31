"""Run the service's visibility bindings and timers in Qt without a desktop."""

from pathlib import Path
import subprocess
import tempfile


source = (Path(__file__).resolve().parents[1] / "Service.qml").read_text()


def extract_function(source, name):
    start = source.index(f"  function {name}(")
    brace = source.index("{", start)
    depth = 0
    in_string = False
    escaped = False
    index = brace
    while index < len(source):
        char = source[index]
        if in_string:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                in_string = False
        elif char == '"':
            in_string = True
        elif source.startswith("//", index):
            index = source.index("\n", index)
        elif char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
        index += 1
    raise AssertionError(f"unterminated function {name}")


# Keep Qt's signal delivery order. Replace commands with a signal and omit the
# Wayland windows and cursor process so the test cannot toggle the real bar.
header = source[source.index("Item {"):source.index("  function ")]
functions = "\n".join(
    extract_function(source, name)
    for name in ("setEdgeHovered", "pruneHoveredScreens", "requestHidden", "pumpToggle", "hideBar", "showBar")
)
# The production Connections listens on the Quickshell singleton, which
# cannot be stubbed in the off-screen Logic (ids cannot start uppercase).
# Drop that block; pruneHoveredScreens() itself is tested directly.
timers = source[source.index("  Timer {"):source.index("  Variants {")]
marker = "  Connections {\n    target: Quickshell"
start = timers.index(marker)
brace = timers.index("{", start)
depth = 0
for index in range(brace, len(timers)):
    if timers[index] == "{":
        depth += 1
    elif timers[index] == "}":
        depth -= 1
        if depth == 0:
            timers = timers[:start] + timers[index + 1:]
            break
else:
    raise AssertionError("unterminated Quickshell Connections block")

logic = (
    "import QtQuick\n"
    + header
    + "  signal issueToggle(bool hidden)\n"
    + functions
    + "\n  QtObject { id: cursorProbe; property bool running: false }\n"
    + timers
    + "}\n"
)

test = """import QtQuick
import QtTest

TestCase {
  name: "Visibility"
  QtObject { id: barState; property bool barHidden: true }
  Logic { id: service }
  SignalSpy { id: requests; target: service; signalName: "issueToggle" }

  function test_edgeHoverPerScreen() {
    service.setEdgeHovered("DP-1", true)
    verify(service.edgeHovered, "Hovering one screen's edge must hold the bar")
    service.setEdgeHovered("HDMI-1", true)
    verify(service.edgeHovered)
    service.setEdgeHovered("DP-1", false)
    verify(service.edgeHovered, "Leaving one screen must not clear another screen's hover")
    service.setEdgeHovered("HDMI-1", false)
    verify(!service.edgeHovered, "Leaving the last hovered edge must release the hold")
    service.setEdgeHovered("DP-1", true)
    service.setEdgeHovered("DP-1", true)
    service.setEdgeHovered("DP-1", false)
    verify(!service.edgeHovered, "A repeated hover report must not double-count")
  }

  function test_hoverPruneOnScreensChanged() {
    service.setEdgeHovered("DP-1", true)
    service.setEdgeHovered("HDMI-1", true)
    service.pruneHoveredScreens(["HDMI-1"])
    verify(service.edgeHovered, "Pruning a removed screen must keep the surviving hover")
    service.pruneHoveredScreens([])
    verify(!service.edgeHovered, "Pruning every screen must release the hold")
  }

  function test_rapidHideShowCoalesces() {
    // Omarchy injects the shell after creating the service.
    service.shell = { bar: barState }
    barState.barHidden = true
    const before = requests.count
    service.requestHidden(true)
    compare(requests.count, before, "Already hidden must not issue a toggle")

    service.setEdgeHovered("test", true)
    service.showBar()
    compare(requests.count, before + 1)
    compare(requests.signalArguments[before][0], false)

    // A hide intent arrives before the show toggle has landed. Coalesce it
    // instead of issuing a second, racing toggle.
    service.requestHidden(true)
    compare(requests.count, before + 1, "A pending toggle must not be duplicated")

    // The show confirms: pump the coalesced hide.
    barState.barHidden = false
    compare(requests.count, before + 2)
    compare(requests.signalArguments[before + 1][0], true)

    // The hide confirms: nothing more to issue.
    barState.barHidden = true
    compare(requests.count, before + 2)
    service.setEdgeHovered("test", false)
  }

  function test_edgeReveal() {
    // Omarchy injects the shell after creating the service.
    service.shell = { bar: barState }
    barState.barHidden = true
    const before = requests.count
    service.setEdgeHovered("test", true)
    service.showBar()
    compare(requests.count, before + 1)
    compare(requests.signalArguments[before][0], false)
    barState.barHidden = false
    verify(service.autoRevealed, "Showing the bar must not cancel autohide")

    service.setEdgeHovered("test", false)
    tryCompare(requests, "count", before + 2, service.hideDelayMs + 500)
    compare(requests.signalArguments[before + 1][0], true)
    barState.barHidden = true

    service.setEdgeHovered("test", true)
    service.showBar()
    barState.barHidden = false
    verify(service.autoRevealed)
    barState.barHidden = true
    verify(!service.autoRevealed, "A manual hide must cancel the reveal")
  }
}
"""

with tempfile.TemporaryDirectory() as directory:
    work = Path(directory)
    (work / "Logic.qml").write_text(logic)
    (work / "tst_visibility.qml").write_text(test)
    result = subprocess.run(
        ["/usr/lib/qt6/bin/qmltestrunner", "-input", directory],
        cwd=work,
        env={
            "HOME": directory, "XDG_RUNTIME_DIR": directory, "TMPDIR": directory,
            "QT_QPA_PLATFORM": "offscreen", "QT_QPA_PLATFORMTHEME": "",
            "QT_STYLE_OVERRIDE": "Fusion", "DBUS_SESSION_BUS_ADDRESS": "disabled:",
        },
        timeout=10,
    )
    raise SystemExit(result.returncode)
