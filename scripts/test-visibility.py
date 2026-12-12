"""Run the service's visibility bindings and timers in Qt without a desktop."""

from pathlib import Path
import subprocess
import tempfile


source = (Path(__file__).resolve().parents[1] / "Service.qml").read_text()
# Keep Qt's signal delivery order. Replace commands with a signal and omit the
# Wayland windows and cursor process so the test cannot toggle the real bar.
logic = (
    "import QtQuick\n"
    + source[source.index("Item {"):source.index("  function setHidden(")]
    + "  signal setHidden(bool hidden)\n"
    + source[source.index("  function hideBar("):source.index("  function bandSize(")]
    + "  QtObject { id: cursorProbe; property bool running: false }\n"
    + source[source.index("  Timer {"):source.index("  Variants {")]
    + "}\n"
)

test = """import QtQuick
import QtTest

TestCase {
  name: "Visibility"
  QtObject { id: barState; property bool barHidden: true }
  Logic { id: service }
  SignalSpy { id: requests; target: service; signalName: "setHidden" }

  function test_edgeReveal() {
    // Omarchy injects the shell after creating the service.
    service.shell = { bar: barState }
    service.edgeHovered = true
    service.showBar()
    compare(requests.count, 1)
    compare(requests.signalArguments[0][0], false)
    barState.barHidden = false
    verify(service.autoRevealed, "Showing the bar must not cancel autohide")

    service.edgeHovered = false
    tryCompare(requests, "count", 2, service.hideDelayMs + 500)
    compare(requests.signalArguments[1][0], true)
    barState.barHidden = true

    service.edgeHovered = true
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
