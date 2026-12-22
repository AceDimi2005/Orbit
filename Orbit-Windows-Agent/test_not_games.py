"""Wallpaper Engine and other software is never reported, listed or summed up as a game."""
import os
from pathlib import Path
import struct
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import orbit_hardware as hardware
import orbit_library as library
import orbit_not_games as not_games
import orbit_rtss as rtss
import test_library as fixtures

WALLPAPER = "C:\\Program Files (x86)\\Steam\\steamapps\\common\\wallpaper_engine\\wallpaper64.exe"


def process(pid, path, created=1):
    return SimpleNamespace(info={"pid": pid, "name": path.replace("\\", "/").rsplit("/", 1)[-1], "exe": path, "create_time": created})


def appinfo(apps, version=29):
    """A small appinfo.vdf. `apps`: {id: type or None}. v29 keeps key names in a table at the end."""
    names = []

    def key(name):
        if version < 29:
            return name.encode() + b"\0"
        if name not in names:
            names.append(name)
        return struct.pack("<I", names.index(name))

    def text(name, value):
        return b"\x01" + key(name) + value.encode() + b"\0"

    records = b""
    for app, kind in apps.items():
        common = text("name", "Some App") + b"\x02" + key("gameid") + struct.pack("<I", app)
        common += b"\x00" + key("associations") + text("type", "developer") + b"\x08"  # another "type", deeper
        common += (text("Type", kind) if kind else b"") + b"\x07" + key("size") + struct.pack("<Q", 9)
        body = (b"\x00" + key("appinfo") + b"\x02" + key("appid") + struct.pack("<I", app)
                + b"\x00" + key("extended") + text("type", "wrong") + b"\x08"
                + b"\x00" + key("common") + common + b"\x08" + b"\x08" + b"\x08")
        head = struct.pack("<IIQ", 2, 1_700_000_000, 0) + b"\x11" * 20 + struct.pack("<I", 5) + (b"\x22" * 20 if version >= 28 else b"")
        records += struct.pack("<II", app, len(head) + len(body)) + head + body
    records += struct.pack("<I", 0)
    start = struct.pack("<II", {27: 0x07564427, 28: 0x07564428, 29: 0x07564429}[version], 1)
    if version < 29:
        return start + records
    offset = len(start) + 8 + len(records)
    return start + struct.pack("<q", offset) + records + struct.pack("<I", len(names)) + b"".join(name.encode() + b"\0" for name in names)


class NotGamesCase(unittest.TestCase):
    def setUp(self):
        self.addCleanup(not_games.set_app_folders, [])
        environment = patch.dict(os.environ, {"ORBIT_NOT_GAME_PROCESSES": "", "ORBIT_GAME_PROCESSES": ""})
        environment.start()
        self.addCleanup(environment.stop)


class KnownAppTests(NotGamesCase):
    def test_names_folders_and_the_setting(self):
        for name, path in (("wallpaper64.exe", None), ("WALLPAPER32.EXE", None), (WALLPAPER, None), ("ui32.exe", WALLPAPER.replace("wallpaper64", "ui32")),
                           ("vrserver.exe", None), ("obs64.exe", "D:/SteamLibrary/steamapps/common/OBS Studio/bin/64bit/obs64.exe")):
            with self.subTest(name=name):
                self.assertTrue(not_games.is_known_app(name, path))
        for name, path in (("eldenring.exe", "D:/SteamLibrary/steamapps/common/ELDEN RING/Game/eldenring.exe"), ("", None), (None, None),
                           ("wallpaper.exe", "D:/Games/wallpaper.exe")):
            with self.subTest(name=name):
                self.assertFalse(not_games.is_known_app(name, path))
        with patch.dict(os.environ, {"ORBIT_NOT_GAME_PROCESSES": "MyTool.exe; D:\\Tools\\Other.exe"}):
            self.assertTrue(not_games.is_known_app("mytool.exe"))
            self.assertTrue(not_games.is_known_app("other.exe"))

    def test_folders_from_the_library_scan(self):
        not_games.set_app_folders(["D:\\SteamLibrary\\steamapps\\common\\Some Editor\\", "C:\\", ""])
        self.assertTrue(not_games.is_known_app("editor.exe", "d:/steamlibrary/STEAMAPPS/common/some editor/bin/editor.exe"))
        self.assertFalse(not_games.is_known_app("editor.exe", "d:/steamlibrary/steamapps/common/some editor 2/editor.exe"))
        self.assertFalse(not_games.is_known_app("editor.exe", "C:/anything/editor.exe"))  # never a whole drive


class DetectionTests(NotGamesCase):
    def detect(self, processes, foreground=0, configured=None):
        with patch.object(hardware.psutil, "process_iter", return_value=processes), \
                patch.object(hardware, "foreground_pid", return_value=foreground):
            return hardware.detect_game(configured if configured is not None else {})

    def test_wallpaper_engine_alone_is_no_game(self):
        self.assertIsNone(self.detect([process(7, WALLPAPER)]))
        self.assertIsNone(self.detect([process(7, WALLPAPER)], foreground=7))
        self.assertIsNone(self.detect([process(7, WALLPAPER.replace("wallpaper64", "ui32"))], foreground=7))

    def test_a_real_game_is_still_found_next_to_it(self):
        game = process(8, "D:/SteamLibrary/steamapps/common/Hades/x64/Hades.exe")
        self.assertEqual(self.detect([process(7, WALLPAPER, created=99), game])["pid"], 8)

    def test_a_program_named_in_the_setting_stays_a_game(self):
        self.assertEqual(self.detect([process(7, WALLPAPER)], configured={"wallpaper64.exe": "wallpaper64"})["pid"], 7)

    def test_rtss_does_not_pick_it_from_the_foreground(self):
        entries = [{"pid": 7, "process": "wallpaper64.exe", "fps": 30}]
        with patch.object(rtss, "foreground_pid", return_value=7), patch.object(rtss, "_live_identity", return_value=(7, 1)), \
                patch.object(rtss, "_entry_path", return_value=WALLPAPER):
            self.assertIsNone(rtss._foreground_game(entries))
            self.assertIsNone(rtss._foreground_game([{"pid": 7, "process": "ui32.exe", "fps": 30}]))
        with patch.object(rtss, "foreground_pid", return_value=7), patch.object(rtss, "_live_identity", return_value=(7, 1)), \
                patch.object(rtss, "_entry_path", return_value=None):
            self.assertEqual(rtss._foreground_game([{"pid": 7, "process": "hades.exe", "fps": 90}])[1], (7, 1))


class SteamTypeTests(NotGamesCase):
    def test_every_file_version(self):
        for version in (27, 28, 29):
            with self.subTest(version=version), tempfile.TemporaryDirectory() as folder:
                path = Path(folder) / "appinfo.vdf"
                path.write_bytes(appinfo({10: "Game", 431960: "Application", 250820: "Tool", 7: None}, version))
                self.assertEqual(not_games.steam_app_types(path, ["10", "431960", "250820", "7", "999", "x"]),
                                 {"10": "game", "431960": "application", "250820": "tool"})
                self.assertEqual(not_games.steam_app_types(path, []), {})

    def test_missing_damaged_and_unknown_files_name_nothing(self):
        good = appinfo({431960: "Application"})
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "appinfo.vdf"
            self.assertEqual(not_games.steam_app_types(path, ["431960"]), {})
            for data in (b"", b"\0" * 7, b"\x30" + good[1:], good[:60], good[:16] + b"\xff" * (len(good) - 16),
                         good[:8] + struct.pack("<q", 2 ** 40) + good[16:], good[:8] + struct.pack("<q", -5) + good[16:]):
                path.write_bytes(data)
                with self.subTest(size=len(data)):
                    self.assertEqual(not_games.steam_app_types(path, ["431960"]), {})

    def test_the_library_leaves_software_out_and_remembers_its_folders(self):
        with tempfile.TemporaryDirectory() as folder:
            root = fixtures.steam_fixture(folder)
            for appid, name, installdir in ((431960, "Wallpaper Engine", "wallpaper_engine"), (777, "Level Editor", "Level Editor")):
                fixtures.write(root / "steamapps" / f"appmanifest_{appid}.acf", fixtures.manifest(appid, name, installdir))
            scan = library.SteamSource(root=root).scan()
            self.assertNotIn("steam:431960", [game["id"] for game in scan.games])  # known folder, no appinfo.vdf needed
            self.assertIn("steam:777", [game["id"] for game in scan.games])
            fixtures.write(root / "appcache" / "appinfo.vdf", appinfo({777: "Application", 570: "Game", 431960: "Application"}))
            lib = library.GameLibrary(sources=[library.SteamSource(root=root)])
            ids = [game["id"] for game in lib.snapshot()["games"]]
            self.assertNotIn("steam:777", ids)
            self.assertIn("steam:570", ids)
            editor = root / "steamapps" / "common" / "Level Editor" / "editor.exe"
            self.assertTrue(not_games.is_known_app("editor.exe", str(editor)))
            self.assertIsNone(lib.match_executable(str(editor)))


class HistoryTests(unittest.TestCase):
    def test_recorded_play_time_of_software_is_left_out(self):
        import sqlite3
        db = sqlite3.connect(":memory:")
        self.addCleanup(db.close)
        db.execute("CREATE TABLE game_daily (game TEXT)")
        db.executemany("INSERT INTO game_daily VALUES (?)", [("wallpaper64",), ("wallpaper32",), ("eldenring",), ("obs64",)])
        self.assertEqual(db.execute(f"SELECT game FROM game_daily WHERE {not_games.history_filter()}").fetchall(), [("eldenring",)])


if __name__ == "__main__":
    unittest.main()
