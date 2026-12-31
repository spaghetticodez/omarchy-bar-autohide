"""Run the service's band geometry and cursor parsing in Qt without a desktop.

Logic evidence only: the production function bodies are extracted from
Service.qml and exercised against mock bars and screens. This is not a
live notch-screen or multi-monitor test.
"""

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


functions = []
for name in ("bandSize", "parseCursorSample", "cursorInBarBand"):
    body = extract_function(source, name)
    if name == "cursorInBarBand":
        # The production function reads the compositor's screen list; the
        # off-screen test supplies mock screens instead.
        assert body.count("Quickshell.screens") == 1, "expected one screen-list read"
        body = body.replace("Quickshell.screens", "root.screens")
    functions.append(body)

logic = (
    "import QtQuick\n"
    "Item {\n"
    "  id: root\n"
    "  property var bar: null\n"
    "  property string position: \"top\"\n"
    "  property var screens: []\n"
    + "\n".join(functions)
    + "\n}\n"
)

test = """import QtQuick
import QtTest

TestCase {
  name: "Geometry"
  Logic { id: service }

  function setWorld(barValue, screensValue, positionValue) {
    service.bar = barValue
    service.screens = screensValue
    service.position = positionValue
  }

  function test_bandSizePerScreen() {
    setWorld({ barSize: 30, barSizeFor: function(name) { return name === "DP-1" ? 48 : 30 } }, [], "top")
    compare(service.bandSize({ name: "DP-1" }), 48)
    compare(service.bandSize({ name: "HDMI-1" }), 30)
  }

  function test_bandSizeFallbacks() {
    setWorld({ barSize: 42 }, [], "top")
    compare(service.bandSize({ name: "DP-1" }), 42, "No barSizeFor: use barSize")
    setWorld({ barSize: 30, barSizeFor: function() { return 0 } }, [], "top")
    compare(service.bandSize({ name: "DP-1" }), 30, "Zero per-screen size: use barSize")
    setWorld({ barSize: 30, barSizeFor: function() { return NaN } }, [], "top")
    compare(service.bandSize({ name: "DP-1" }), 30, "NaN per-screen size: use barSize")
    setWorld({ barSize: 30, barSizeFor: function() { return Infinity } }, [], "top")
    compare(service.bandSize({ name: "DP-1" }), 30, "Infinite per-screen size: use barSize")
    setWorld({ barSize: 30, barSizeFor: function() { return -5 } }, [], "top")
    compare(service.bandSize({ name: "DP-1" }), 30, "Negative per-screen size: use barSize")
    setWorld({ barSize: 0 }, [], "top")
    compare(service.bandSize({ name: "DP-1" }), 30, "Zero barSize: use the 30px default")
    setWorld(null, [], "top")
    compare(service.bandSize({ name: "DP-1" }), 30, "No bar at all: use the 30px default")
  }

  function test_cursorInBarBandTop() {
    setWorld({ barSize: 30, barSizeFor: function(name) { return name === "DP-1" ? 48 : 30 } },
      [{ name: "DP-1", x: 0, y: 0, width: 1920, height: 1080 },
       { name: "HDMI-1", x: 1920, y: 0, width: 1920, height: 1080 }], "top")
    verify(service.cursorInBarBand(100, 47), "Notch screen: last band pixel")
    verify(!service.cursorInBarBand(100, 48), "Notch screen: first pixel below the band")
    verify(service.cursorInBarBand(2000, 29), "Second screen: last band pixel")
    verify(!service.cursorInBarBand(2000, 30), "Second screen: first pixel below the band")
    verify(service.cursorInBarBand(1919, 10), "Last pixel of the first screen")
    verify(service.cursorInBarBand(1920, 10), "First pixel of the second screen")
    verify(!service.cursorInBarBand(100, 1080), "Below every screen")
    verify(!service.cursorInBarBand(-1, 10), "Left of every screen")
  }

  function test_cursorInBarBandBottom() {
    setWorld({ barSize: 30 }, [{ name: "DP-1", x: 0, y: 0, width: 1920, height: 1080 }], "bottom")
    verify(!service.cursorInBarBand(100, 1049), "First pixel above the bottom band")
    verify(service.cursorInBarBand(100, 1050), "First pixel of the bottom band")
    verify(service.cursorInBarBand(100, 1079), "Last pixel of the bottom band")
  }

  function test_cursorInBarBandLeft() {
    setWorld({ barSize: 30 }, [{ name: "DP-1", x: 0, y: 0, width: 1920, height: 1080 }], "left")
    verify(service.cursorInBarBand(29, 500), "Last band pixel on the left")
    verify(!service.cursorInBarBand(30, 500), "First pixel past the left band")
    verify(service.cursorInBarBand(0, 0), "Top-left corner")
  }

  function test_cursorInBarBandRight() {
    setWorld({ barSize: 30 }, [{ name: "DP-1", x: 0, y: 0, width: 1920, height: 1080 }], "right")
    verify(!service.cursorInBarBand(1889, 500), "First pixel before the right band")
    verify(service.cursorInBarBand(1890, 500), "First pixel of the right band")
    verify(service.cursorInBarBand(1919, 500), "Last pixel of the right band")
  }

  function test_cursorInBarBandSkipsBadScreens() {
    setWorld({ barSize: 10 },
      [null, { name: "bad", x: 0, y: 0, width: 0, height: 100 },
       { name: "ok", x: 0, y: 0, width: 100, height: 100 }], "top")
    verify(service.cursorInBarBand(50, 5), "Good screen still used after bad entries")
    verify(!service.cursorInBarBand(50, 50), "Outside the good screen's band")
  }

  function test_parseCursorSample() {
    let sample = service.parseCursorSample("2014, 748")
    verify(sample !== null)
    compare(sample[0], 2014)
    compare(sample[1], 748)
    sample = service.parseCursorSample(" 10, 20 ")
    verify(sample !== null)
    compare(sample[0], 10)
    compare(sample[1], 20)
    verify(service.parseCursorSample("") === null, "Empty output has no position")
    verify(service.parseCursorSample("2014") === null, "A single number has no position")
    verify(service.parseCursorSample("a, b") === null, "Non-numeric output has no position")
    verify(service.parseCursorSample("10,") === null, "Missing y has no position")
    verify(service.parseCursorSample(", 20") === null, "Missing x has no position")
  }
}
"""

with tempfile.TemporaryDirectory() as directory:
    work = Path(directory)
    (work / "Logic.qml").write_text(logic)
    (work / "tst_geometry.qml").write_text(test)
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
