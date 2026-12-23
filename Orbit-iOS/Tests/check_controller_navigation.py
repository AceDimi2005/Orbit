"""Compile and run the rules for moving around Orbit with a game controller (Orbit/Controller/PadFocusMap.swift).

Covers: where each direction leads in grids, shelves, rows and sheets, where a screen starts, how far a page scrolls
to show the choice, one press per push with repeating directions, buttons held since before a stream ended, and the
stick's dead zone.

Then checks the wiring: the controls that carry the markers are in the iPhone/iPad app only, both designs change tabs
with L1 and R1, the navigation rests while a stream has the controller, and Orbit declares its controller support.
"""
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile

APP = Path(__file__).resolve().parents[1]

with tempfile.TemporaryDirectory(prefix="orbit-pad-") as directory:
    binary = Path(directory) / "pad-tests"
    subprocess.run([
        "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
        str(APP / "Orbit/Controller/PadFocusMap.swift"), str(APP / "Tests/OrbitPadFocusTests.swift"), "-o", str(binary),
    ], check=True)
    result = subprocess.run([str(binary)], timeout=60, capture_output=True, text=True)
    print(result.stdout, end="")
    assert result.returncode == 0 and "PASS" in result.stdout


def read(path):
    return (APP / path).read_text(encoding="utf-8")


project = read("Orbit.xcodeproj/project.pbxproj")
for name in ("PadFocusMap.swift", "PadNavigator.swift", "PadControls.swift", "GamesView.swift"):
    # One build file entry and one place in a Sources phase: a single target compiles it.
    assert len(re.findall(rf"/\* {name} in Sources \*/,", project)) == 1, f"{name} must be in the iPhone/iPad app only"

controls = read("Orbit/Controller/PadControls.swift")
for control in ("Button", "Toggle", "Slider", "NavigationLink", "Menu", "Picker"):
    assert re.search(rf"^struct {control}<", controls, re.M), f"{control} lost its controller version"
    assert f"SwiftUI.{control}" in controls

for root in ("Orbit/ContentView.swift", "Orbit/Classic/ClassicRootView.swift"):
    text = read(root)
    assert ".onPadPress(.previousTab)" in text and ".onPadPress(.nextTab)" in text, f"{root}: L1/R1 must change tabs"
    assert "PadNavigator.shared.start()" in text, f"{root}: controller navigation never starts"

navigator = read("Orbit/Controller/PadNavigator.swift")
assert "stream.session?.isActive == true" in navigator, "a running stream must keep the controller to itself"
assert "valueChangedHandler" not in navigator, "the stream's controller bridge owns the controllers' handlers"

for app in ("Orbit", "OrbitMac", "OrbitTV"):
    info = plistlib.loads((APP / app / "Info.plist").read_bytes())
    assert info.get("GCSupportsControllerUserInteraction") is True, f"{app}: controller support is not declared"
    assert {"ProfileName": "ExtendedGamepad"} in info.get("GCSupportedGameControllers", [])

print("PASS: controller navigation wiring")
