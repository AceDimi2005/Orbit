"""The Play tab's game library: the Swift client (Shared/OrbitGameLibrary.swift) against the agent (orbit_library.py).

Checks that the routes, the feature string and every field the agent sends are the ones the app reads, that the
agent's real snapshot decodes with the field types the Swift model expects, and that the Play tab keeps its
fallback to Sunshine's app list for an older PC Companion.

Run with the venv python: python3 -I Orbit-iOS/Tests/check_game_library.py
"""
from pathlib import Path
import json
import re
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Orbit-Windows-Agent"))
import orbit_library  # noqa: E402


def read(path):
    return (ROOT / "Orbit-iOS" / path).read_text(encoding="utf-8")


swift = read("Shared/OrbitGameLibrary.swift")
agent = (ROOT / "Orbit-Windows-Agent" / "orbit_library.py").read_text(encoding="utf-8")
main = (ROOT / "Orbit-Windows-Agent" / "orbit_agent.py").read_text(encoding="utf-8")

# Routes and feature.
assert 'register_feature("library")' in main and 'static let feature = "library"' in swift
assert 'prefix="/api/library"' in agent
for route, path in (('@router.get("")', '"/api/library"'), ('@router.post("/rescan")', '"/api/library/rescan"'),
                    ('@router.post("/launch"', '"/api/library/launch"'), ('@router.get("/cover/{cover_id}")', '/cover/')):
    assert route in agent, route
    assert path in swift, path
assert "class LaunchBody" in agent and "id: str" in agent and "struct LaunchBody: Encodable { let id: String }" in swift

# Every field of a game row is read by the Swift model, with matching names.
row = agent[agent.index("rows.append({"):agent.index("def played(row)")]
fields = set(re.findall(r'"([A-Za-z]+)":', row))
assert fields == {"id", "source", "title", "sizeBytes", "lastPlayedAt", "isRunning", "coverID", "coverURL", "iconID",
                  "sunshineApp", "canLaunch"}, fields
model = swift[swift.index("struct OrbitLibraryGame"):swift.index("var lastPlayed: Date?")]
for field in fields:
    assert re.search(rf"\bvar {field}\b", model), f"Swift model lacks {field}"
    assert f"forKey: .{field}" in model, f"Swift decoder ignores {field}"
assert '{"scannedAt": _iso(scanned), "sources": stores, "games": rows}' in agent
for field in ("scannedAt", "sources", "games"):
    assert f"forKey: .{field}" in swift
assert '{"source": result.store, "available": bool(result.available), "count": count}' in agent
assert "var source: OrbitGameSource" in swift and "var available: Bool" in swift and "var count: Int" in swift

# Every launcher the agent knows has a name and a glyph in the app.
for source in orbit_library.SOURCES:
    assert f'case "{source}":' in swift, f"no title/glyph for {source}"
    assert f'rawValue: "{source}"' in swift, f"no OrbitGameSource.{source}"

# Cover IDs: the same shape on both sides (32 lowercase hex).
assert orbit_library.COVER_ID.pattern == r"^[0-9a-f]{32}$"
assert "id.utf8.count == 32" in swift and "(97...102).contains($0)" in swift

# A real snapshot from the agent decodes with the Swift types (ISO dates, integers, nulls).
library = orbit_library.GameLibrary(sources=[], icons=orbit_library.CoverRegistry(), covers=orbit_library.CoverRegistry(),
                                    sunshine_entries=lambda: [{"name": "Desktop"}, {"name": "Steam Big Picture", "cmd": "steam://open/bigpicture"}])
snapshot = json.loads(json.dumps(library.snapshot([])))
assert set(snapshot) == {"scannedAt", "sources", "games"}
assert snapshot["scannedAt"].endswith("Z")
assert [game["title"] for game in snapshot["games"]] == ["Desktop", "Steam Big Picture"]
assert snapshot["games"][0]["sunshineApp"] == "Desktop", "the Desktop entry is a Sunshine app the Play tab hides"
for game in snapshot["games"]:
    assert isinstance(game["id"], str) and isinstance(game["isRunning"], bool) and isinstance(game["canLaunch"], bool)
    assert game["sizeBytes"] is None or isinstance(game["sizeBytes"], int)
    assert game["lastPlayedAt"] is None or game["lastPlayedAt"].endswith("Z")

# The Play tab: library first, Sunshine's apps for an older PC Companion, Desktop has its own row.
play = read("Orbit/Play/PlayView.swift")
model_play = read("Orbit/Play/PlayLibraryModel.swift")
assert "library.support == .olderAgent" in play and "PlayLibrary.sunshineGames(" in play
assert "isDesktop(" in model_play and '"Desktop"' in model_play
assert "OrbitGameLibraryAPI.launch" in swift and "library.launch(game)" in play
assert 'vm.sendPowerAction("kill_game")' in play, "Quit on PC reuses the close-active-game action"
assert 'PlayLauncherFilter.storageKey' in play and 'static let storageKey = "orbit.play.filter"' in model_play
content = read("Orbit/ContentView.swift")
assert "PlayView(vm: vm)" in content and 'Label("Play", systemImage: "play.rectangle.fill")' in content
assert "GameLibraryView" not in content and "struct GameCoverCard" not in content
covers = read("Orbit/Play/GameCoverCard.swift")
assert "gamecontroller" not in covers, "no gamepad symbol as fake cover art"

print("game library: OK")
