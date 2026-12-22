"""Game library (orbit_library): every launcher parsed from fixture folders and a fake registry,
covers, launching, the HTTP routes and the running game in status.

Nothing here reads the real registry or starts anything: stores live in temporary folders or a
fake winreg, and launching goes to a fake launcher.
"""
import base64
import copy
import json
import os
from pathlib import Path
import tempfile
import unittest
from types import SimpleNamespace
from unittest.mock import Mock, patch

from fastapi.testclient import TestClient

import orbit_agent as agent
import orbit_capabilities as capabilities
import orbit_hardware as hardware
import orbit_icons
import orbit_library as library

JPEG = b"\xff\xd8\xff\xe0" + b"\x00" * 64
PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 64
MICROSOFT = "CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US"
TOKEN = "test-control-token-at-least-24-chars"


def write(path, content):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    if isinstance(content, bytes):
        path.write_bytes(content)
    else:
        path.write_text(content, encoding="utf-8")
    return path


# MARK: - A fake winreg

class FakeKey:
    def __init__(self, root, path):
        self.root, self.path = root, path

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False


class FakeRegistry:
    """winreg's OpenKey/EnumKey/QueryValueEx over {(root, "A\\B\\C"): {value: data}}.
    A key exists when it has values or any descendant does; names compare case-insensitively."""
    HKEY_LOCAL_MACHINE = "HKLM"
    HKEY_CURRENT_USER = "HKCU"

    def __init__(self, keys=None):
        self.keys = {(root, path.casefold()): (path, values) for (root, path), values in (keys or {}).items()}
        self.opened = []

    def _exists(self, root, path):
        folded = path.casefold()
        return any(kind == root and (name == folded or name.startswith(folded + "\\")) for kind, name in self.keys)

    def OpenKey(self, parent, sub):
        root, path = (parent.root, f"{parent.path}\\{sub}") if isinstance(parent, FakeKey) else (parent, sub)
        if not self._exists(root, path):
            raise FileNotFoundError(path)
        self.opened.append((root, path))
        return FakeKey(root, path)

    def EnumKey(self, key, index):
        prefix = key.path.casefold() + "\\"
        children = []
        for (kind, name), (original, _) in self.keys.items():
            if kind == key.root and name.startswith(prefix):
                child = original[len(prefix):].split("\\")[0]
                if child.casefold() not in [known.casefold() for known in children]:
                    children.append(child)
        children.sort(key=str.casefold)
        if index >= len(children):
            raise OSError("No more data")
        return children[index]

    def QueryValueEx(self, key, name):
        _, values = self.keys.get((key.root, key.path.casefold()), (None, {}))
        if name not in values:
            raise FileNotFoundError(name)
        return values[name], 1


# MARK: - Fixtures

def manifest(appid, name, installdir, flags=4, size=1000, last_played=None):
    played = f'\n\t"LastPlayed"\t\t"{last_played}"' if last_played else ""
    return (f'"AppState"\n{{\n\t"appid"\t\t"{appid}"\n\t"universe"\t\t"1"\n\t"name"\t\t"{name}"\n'
            f'\t"StateFlags"\t\t"{flags}"\n\t"installdir"\t\t"{installdir}"\n\t"SizeOnDisk"\t\t"{size}"{played}\n}}\n')


def steam_fixture(root):
    """Two libraries (new libraryfolders.vdf format), covers in both cache layouts."""
    root = Path(root)
    second = root / "SecondLibrary"
    write(root / "steamapps" / "libraryfolders.vdf",
          '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"%s"\n\t\t"label"\t\t""\n\t}\n'
          '\t"1"\n\t{\n\t\t"path"\t\t"%s"\n\t}\n}\n' % (str(root).replace("\\", "\\\\"), str(second).replace("\\", "\\\\")))
    write(root / "steamapps" / "appmanifest_1091500.acf", manifest(1091500, "Cyberpunk 2077", "Cyberpunk 2077",
                                                                   size=70_000_000_000, last_played=1_700_000_500))
    write(root / "steamapps" / "appmanifest_228980.acf", manifest(228980, "Steamworks Common Redistributables", "Steamworks Shared"))
    write(root / "steamapps" / "appmanifest_1493710.acf", manifest(1493710, "Proton Experimental", "Proton - Experimental"))
    write(root / "steamapps" / "appmanifest_99.acf", "\x00\x01 not a manifest {{{")
    write(second / "steamapps" / "appmanifest_570.acf", manifest(570, "Dota 2", "dota 2 beta"))
    write(second / "steamapps" / "appmanifest_730.acf", manifest(730, "Counter-Strike 2", "Counter-Strike Global Offensive", flags=1026))
    game = root / "steamapps" / "common" / "Cyberpunk 2077"
    write(game / "bin" / "x64" / "Cyberpunk2077.exe", b"MZ" + b"\x00" * 4000)
    write(game / "unins000.exe", b"MZ" + b"\x00" * 9000)
    write(game / "bin" / "x64" / "CrashReporter.exe", b"MZ" + b"\x00" * 9000)
    write(second / "steamapps" / "common" / "dota 2 beta" / "game" / "bin" / "win64" / "dota2.exe", b"MZ")
    write(root / "appcache" / "librarycache" / "1091500_library_600x900.jpg", JPEG)  # old flat layout
    write(root / "appcache" / "librarycache" / "570" / "4f2a9b" / "library_600x900.jpg", JPEG)  # 2024 per-app layout
    write(root / "appcache" / "librarycache" / "730" / "header.jpg", JPEG)  # landscape only: no portrait cover
    write(root / "userdata" / "123" / "config" / "localconfig.vdf",
          '"UserLocalConfigStore"\n{\n\t"Software"\n\t{\n\t\t"Valve"\n\t\t{\n\t\t\t"Steam"\n\t\t\t{\n\t\t\t\t"apps"\n\t\t\t\t{\n'
          '\t\t\t\t\t"570"\n\t\t\t\t\t{\n\t\t\t\t\t\t"LastPlayed"\t\t"1700000900"\n\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n')
    return root


def epic_fixture(folder):
    data = Path(folder) / "Epic" / "EpicGamesLauncher" / "Data"
    install = Path(folder) / "Epic Games" / "Hades"
    write(install / "x64" / "Hades.exe", b"MZ")
    base = {"CatalogNamespace": "min", "bIsIncompleteInstall": False, "AppCategories": ["public", "games", "applications"]}
    write(data / "Manifests" / "A.item", json.dumps({**base, "DisplayName": "Hades", "AppName": "Min", "CatalogItemId": "abc123",
                                                    "MainGameAppName": "Min", "InstallLocation": str(install),
                                                    "LaunchExecutable": "x64/Hades.exe", "InstallSize": 15_000_000_000}))
    write(data / "Manifests" / "B.item", json.dumps({**base, "DisplayName": "Hades DLC", "AppName": "MinDLC", "CatalogItemId": "d1",
                                                    "MainGameAppName": "Min"}))
    write(data / "Manifests" / "C.item", json.dumps({**base, "DisplayName": "Half", "AppName": "Half", "CatalogItemId": "h1",
                                                    "bIsIncompleteInstall": True}))
    write(data / "Manifests" / "D.item", json.dumps({**base, "DisplayName": "Unreal Engine", "AppName": "UE_5.4",
                                                    "CatalogItemId": "ue", "AppCategories": ["public", "engines"]}))
    write(data / "Manifests" / "E.item", "{not json")
    write(data / "Manifests" / "F.item", json.dumps(["a", "list"]))
    catalog = [{"id": "abc123", "keyImages": [{"type": "DieselGameBoxTall", "url": "https://cdn1.epicgames.com/min/box.jpg"},
                                              {"type": "DieselGameBox", "url": "https://cdn1.epicgames.com/min/wide.jpg"}]},
               {"id": "h1", "keyImages": [{"type": "DieselGameBoxTall", "url": "http://evil.example/x.jpg"}]}]
    write(data / "Catalog" / "catcache.bin", base64.b64encode(json.dumps(catalog).encode()))
    return data


GOG_KEY = r"SOFTWARE\WOW6432Node\GOG.com\Games"


def gog_keys(folder):
    exe = write(Path(folder) / "GOG Games" / "Witcher 3" / "bin" / "x64" / "witcher3.exe", b"MZ")
    return {
        ("HKLM", GOG_KEY + r"\1207664643"): {"gameName": "The Witcher 3: Wild Hunt", "gameID": "1207664643", "exe": str(exe),
                                             "launchParam": "-nologo", "path": str(Path(folder) / "GOG Games" / "Witcher 3"),
                                             "workingDir": str(exe.parent)},
        ("HKLM", GOG_KEY + r"\1640424747"): {"gameName": "Hearts of Stone", "gameID": "1640424747", "dependsOn": "1207664643",
                                             "exe": str(exe)},
        ("HKLM", GOG_KEY + r"\notanumber"): {"gameName": "Odd"},
    }


def game_config(name, display, app_id="Game", exe="ForzaHorizon5.exe", logo="GraphicsLogo.png", publisher=MICROSOFT):
    executable = f'<ExecutableList><Executable Name="{exe}" Id="{app_id}" /></ExecutableList>' if app_id is not None else \
        f'<ExecutableList><Executable Name="{exe}" /></ExecutableList>'
    return (f'<?xml version="1.0" encoding="utf-8"?>\n<Game configVersion="1">\n'
            f'  <Identity Name="{name}" Publisher="{publisher}" Version="1.0.0.0" />\n  {executable}\n'
            f'  <ShellVisuals DefaultDisplayName="{display}" PublisherDisplayName="Microsoft Studios" '
            f'Square150x150Logo="{logo}" Square44x44Logo="Small.png" StoreLogo="StoreLogo.png" />\n</Game>\n')


def xbox_fixture(root):
    """Drive D has a .GamingRoot naming "Games\\Xbox"; drive C uses the default XboxGames folder."""
    drive_c, drive_d = Path(root) / "C", Path(root) / "D"
    gaming_root = b"RGBX" + (1).to_bytes(4, "little") + "\\Games\\Xbox\0".encode("utf-16-le")
    write(drive_d / ".GamingRoot", gaming_root)
    forza = drive_d / "Games" / "Xbox" / "Forza Horizon 5" / "Content"
    write(forza / "MicrosoftGame.config", game_config("Microsoft.624F8B84B80", "Forza Horizon 5"))
    write(forza / "ForzaHorizon5.exe", b"MZ")
    write(forza / "GraphicsLogo.png", PNG)
    # Display name is a resource string: the folder name stands in.
    starfield = drive_c / "XboxGames" / "Starfield" / "Content"
    write(starfield / "MicrosoftGame.config", game_config("BethesdaSoftworks.ProjectGold", "ms-resource:AppName",
                                                          app_id=None, exe="Starfield.exe", logo="missing.png",
                                                          publisher="CN=Bethesda"))
    write(starfield / "appxmanifest.xml", '<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10">'
                                          '<Applications><Application Id="Game" Executable="Starfield.exe"/></Applications></Package>')
    write(drive_c / "XboxGames" / "Broken" / "Content" / "MicrosoftGame.config", "<Game><Identity")
    write(drive_c / "XboxGames" / "Empty Folder" / "readme.txt", "x")
    write(drive_c / "XboxGames" / "BadName" / "Content" / "MicrosoftGame.config",
          game_config("bad name with spaces", "Bad"))
    packaged = Path(root) / "WindowsApps" / "Microsoft.MinecraftLauncher_1.0_x64__8wekyb3d8bbwe"
    write(packaged / "MicrosoftGame.config", game_config("Microsoft.MinecraftLauncher", "ms-resource:Title",
                                                         app_id="Launcher", exe="Minecraft.exe"))
    repository = library.XboxSource.REPOSITORY
    registry = FakeRegistry({
        ("HKCU", repository + r"\Microsoft.MinecraftLauncher_1.0_x64__8wekyb3d8bbwe"):
            {"PackageRootFolder": str(packaged), "DisplayName": "Minecraft Launcher"},
        ("HKCU", repository + r"\Microsoft.WindowsCalculator_11.0_x64__8wekyb3d8bbwe"):
            {"PackageRootFolder": str(Path(root) / "WindowsApps" / "Calculator"), "DisplayName": "@{Calculator}"},
        # The same Forza package registered too: listed once.
        ("HKCU", repository + r"\Microsoft.624F8B84B80_3.0_x64__8wekyb3d8bbwe"):
            {"PackageRootFolder": str(forza), "DisplayName": "Forza"},
    })
    return [str(drive_c), str(drive_d), str(Path(root) / "Z-missing")], registry


def ea_fixture(root):
    root = Path(root)
    content = root / "ProgramData" / "Origin" / "LocalContent"
    bf1 = root / "EA Games" / "Battlefield 1"
    write(bf1 / "__Installer" / "installerdata.xml",
          '<DiPManifest version="4.0"><contentIDs><contentID>1026023</contentID></contentIDs>'
          '<gameTitles><gameTitle locale="de_DE">Battlefield 1 (DE)</gameTitle><gameTitle locale="en_US">Battlefield™ 1</gameTitle></gameTitles>'
          '<runtime><launcher><filePath>[HKEY_LOCAL_MACHINE\\SOFTWARE\\EA Games\\Battlefield 1\\Install Dir]bf1.exe</filePath>'
          '</launcher></runtime></DiPManifest>')
    write(bf1 / "bf1.exe", b"MZ")
    write(content / "Battlefield 1" / "OFB-EAST109546867.mfst",
          f"?currentstate=kReadyToStart&dipinstallpath={str(bf1).replace(' ', '%20')}&id=&previousstate=kInstalling")
    sims = root / "EA Games" / "The Sims 4"
    write(sims / "__Installer" / "installerdata.xml",
          '<DiPManifest><contentIDs><contentID>SIMS4.OFF.SOLP.0x0000000000030553</contentID></contentIDs>'
          '<gameTitles><gameTitle locale="en_US">The Sims 4</gameTitle></gameTitles></DiPManifest>')
    write(sims / "Game" / "Bin" / "TS4_x64.exe", b"MZ")
    write(content / "The Sims 4" / "Origin.OFR.50.0002694.mfst", f"?id=Origin.OFR.50.0002694&dipinstallpath={sims}")
    # A manifest whose game was removed, one with garbage, and a registry entry for a non-EA folder.
    write(content / "Gone" / "Origin.OFR.50.0000001.mfst", f"?dipinstallpath={root / 'EA Games' / 'Gone'}")
    write(content / "Junk" / "x.mfst", b"\xff\xfe\x00garbage")
    fifa = root / "EA Games" / "FIFA 23"
    write(fifa / "__Installer" / "installerdata.xml",
          '<DiPManifest><contentIDs><contentID>196937</contentID></contentIDs>'
          '<gameTitles><gameTitle locale="en_US">FIFA 23</gameTitle></gameTitles></DiPManifest>')
    write(root / "Other" / "readme.txt", "not EA")
    registry = FakeRegistry({
        ("HKLM", r"SOFTWARE\WOW6432Node\EA Games\Battlefield 1"): {"Install Dir": str(bf1) + "\\"},  # same as the manifest
        ("HKLM", r"SOFTWARE\WOW6432Node\EA Games\FIFA 23"): {"Install Dir": str(fifa)},
        ("HKLM", r"SOFTWARE\WOW6432Node\Electronic Arts\EA Desktop"): {"InstallDir": str(root / "Other")},
    })
    return content, registry


def ubisoft_registry(root):
    valhalla = write(Path(root) / "Ubisoft" / "games" / "Assassin's Creed Valhalla" / "ACValhalla.exe", b"MZ").parent
    anno = (Path(root) / "Ubisoft" / "games" / "Anno 1800")
    write(anno / "Bin" / "Win64" / "Anno1800.exe", b"MZ")
    installs = r"SOFTWARE\WOW6432Node\Ubisoft\Launcher\Installs"
    uninstall = r"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"
    return FakeRegistry({
        ("HKLM", installs + r"\13504"): {"InstallDir": str(valhalla).replace("\\", "/") + "/"},
        ("HKLM", installs + r"\4553"): {"InstallDir": str(anno)},
        ("HKLM", installs + r"\635"): {"InstallDir": str(Path(root) / "Ubisoft" / "games" / "Uninstalled")},
        ("HKLM", installs + r"\abc"): {"InstallDir": str(anno)},
        ("HKLM", installs + r"\77"): {},
        ("HKLM", uninstall + r"\Uplay Install 13504"): {"DisplayName": "Assassin's Creed Valhalla", "EstimatedSize": 1000},
    })


def varint(value):
    out = bytearray()
    while True:
        byte = value & 0x7F
        value >>= 7
        out.append(byte | (0x80 if value else 0))
        if not value:
            return bytes(out)


def field(number, value):
    if isinstance(value, int):
        return varint(number << 3) + varint(value)
    data = value.encode() if isinstance(value, str) else value
    return varint(number << 3 | 2) + varint(len(data)) + data


def product(uid, code, path, installed=True):
    state = field(4, field(1, field(1, 1 if installed else 0) + field(2, 1)))
    return field(1, field(1, uid) + field(2, code) + field(3, field(1, path) + field(2, "eu")) + state)


def battlenet_fixture(root):
    root = Path(root)
    wow = write(root / "World of Warcraft" / "_retail_" / "Wow.exe", b"MZ").parent.parent
    d4 = write(root / "Diablo IV" / "Diablo IV.exe", b"MZ").parent
    mystery = write(root / "New Game" / "NewGame.exe", b"MZ").parent
    data = (product("wow", "wow", str(wow)) + product("fenris", "fenris", str(d4))
            + product("agent", "agent", str(root)) + product("battle.net", "bna", str(root))
            + product("s2", "s2", str(root / "StarCraft II"))  # folder gone
            + product("hero", "hero", str(root), installed=False)
            + product("newgame", "ngame", str(mystery))
            + field(2, b"\x01\x02") + field(1, b"\xff\xff\xff"))  # an unknown field and a corrupt product
    db = write(root / "ProgramData" / "Battle.net" / "Agent" / "product.db", data)
    registry = FakeRegistry({
        ("HKLM", r"SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\New Game"):
            {"DisplayName": "New Game Deluxe", "InstallLocation": str(mystery),
             "UninstallString": '"C:\\ProgramData\\Battle.net\\Agent\\Blizzard Uninstaller.exe" --lang=enUS --uid=newgame --displayname="New Game"'},
    })
    return db, registry


# MARK: - Parsing tests

class VdfTests(unittest.TestCase):
    def test_nested_values_escapes_comments_and_case(self):
        data = library.parse_vdf('// header\n"Root"\n{\n  "Key" "va\\"lue" // trailing\n  "Child" { "LastPlayed" "12" }\n'
                                 '  "Path" "C:\\\\Games"\n  "flag" "1" [$WIN32]\n}\n')
        root = data.get("root")
        self.assertEqual(root.get("key"), 'va"lue')
        self.assertEqual(root.get("Child").get("lastplayed"), "12")
        self.assertEqual(root.get("path"), "C:\\Games")
        self.assertEqual(root.get("FLAG"), "1")

    def test_broken_files_never_raise(self):
        self.assertEqual(library.parse_vdf('"a" { "b" "c" } } } "d"').get("a").get("b"), "c")
        self.assertEqual(dict(library.parse_vdf("{ {")), {})
        self.assertEqual(dict(library.read_vdf("/nonexistent/file.vdf")), {})


class StoreTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.root = Path(self.folder.name).resolve()
        library.clear_executable_cache()

    def tearDown(self):
        self.folder.cleanup()

    def test_steam_libraries_manifests_tools_and_last_played(self):
        root = steam_fixture(self.root / "Steam")
        result = library.SteamSource(root=root).scan()
        self.assertTrue(result.available)
        games = {game["id"]: game for game in result.games}
        self.assertEqual(set(games), {"steam:1091500", "steam:570", "steam:730"})
        cyberpunk = games["steam:1091500"]
        self.assertEqual((cyberpunk["title"], cyberpunk["source"], cyberpunk["sizeBytes"]), ("Cyberpunk 2077", "steam", 70_000_000_000))
        self.assertEqual(cyberpunk["lastPlayedAt"], "2023-11-14T22:21:40Z")
        self.assertTrue(cyberpunk["exe"].endswith("Cyberpunk2077.exe"))
        self.assertEqual(cyberpunk["launch"], {"uri": "steam://rungameid/1091500"})
        self.assertEqual(games["steam:570"]["lastPlayedAt"], "2023-11-14T22:28:20Z")  # from localconfig.vdf
        self.assertFalse(games["steam:730"]["canLaunch"])  # StateFlags without "fully installed"
        self.assertTrue(games["steam:570"]["canLaunch"])

    def test_steam_covers_in_old_and_2024_layouts(self):
        root = steam_fixture(self.root / "Steam")
        self.assertEqual(library.SteamSource.covers(root, "1091500").name, "1091500_library_600x900.jpg")
        self.assertEqual(library.SteamSource.covers(root, "570").parts[-2:], ("4f2a9b", "library_600x900.jpg"))
        self.assertIsNone(library.SteamSource.covers(root, "730"))  # only a landscape header
        self.assertIsNone(library.SteamSource.covers(root, "999"))

    def test_old_libraryfolders_format_and_missing_steam(self):
        root = self.root / "Steam"
        other = self.root / "D" / "SteamLibrary"
        write(root / "steamapps" / "libraryfolders.vdf",
              '"LibraryFolders"\n{\n\t"TimeNextStatsReport"\t\t"1"\n\t"ContentStatsID"\t\t"2"\n\t"1"\t\t"%s"\n}\n'
              % str(other).replace("\\", "\\\\"))
        write(other / "steamapps" / "appmanifest_10.acf", manifest(10, "Counter-Strike", "Half-Life"))
        self.assertEqual([game["id"] for game in library.SteamSource(root=root).scan().games], ["steam:10"])
        self.assertFalse(library.SteamSource(root=None, root_finder=lambda: None).scan().available)

    def test_steam_root_comes_from_the_registry(self):
        steam = self.root / "Valve Steam"
        steam.mkdir()
        registry = FakeRegistry({("HKCU", r"Software\Valve\Steam"): {"SteamPath": str(steam)}})
        self.assertEqual(library.steam_root(registry=registry, environ={}), steam)
        self.assertIsNone(library.steam_root(registry=FakeRegistry(), environ={"PROGRAMFILES(X86)": str(self.root / "none")}))

    def test_epic_games_skip_dlc_partial_installs_engines_and_bad_files(self):
        data = epic_fixture(self.root)
        result = library.EpicSource(data_folder=data).scan()
        self.assertEqual([game["id"] for game in result.games], ["epic:Min"])
        hades = result.games[0]
        self.assertEqual(hades["launch"]["uri"], "com.epicgames.launcher://apps/min%3Aabc123%3AMin?action=launch&silent=true")
        self.assertEqual(hades["coverURL"], "https://cdn1.epicgames.com/min/box.jpg")
        self.assertEqual(hades["sizeBytes"], 15_000_000_000)
        self.assertTrue(hades["exe"].replace("\\", "/").endswith("x64/Hades.exe"))
        self.assertFalse(library.EpicSource(data_folder=self.root / "missing").scan().available)
        write(data / "Catalog" / "catcache.bin", b"not base64 !!!")
        self.assertIsNone(library.EpicSource(data_folder=data).scan().games[0]["coverURL"])

    def test_gog_games_from_the_registry_without_dlc(self):
        result = library.GogSource(registry=FakeRegistry(gog_keys(self.root))).scan()
        self.assertTrue(result.available)
        self.assertEqual([(game["id"], game["title"]) for game in result.games], [("gog:1207664643", "The Witcher 3: Wild Hunt")])
        self.assertEqual(result.games[0]["launch"]["arguments"], "-nologo")
        self.assertFalse(library.GogSource(registry=FakeRegistry()).scan().available)
        if os.name != "nt":
            self.assertFalse(library.GogSource(registry=FakeRegistry()).scan().available)

    def test_publisher_ids_match_windows(self):
        self.assertEqual(library.publisher_id(MICROSOFT), "8wekyb3d8bbwe")
        self.assertEqual(library.publisher_id("CN=Microsoft Windows, O=Microsoft Corporation, L=Redmond, S=Washington, C=US"),
                         "cw5n1h2txyewy")

    def test_gaming_root_files(self):
        data = b"RGBX" + (2).to_bytes(4, "little") + "\\XboxGames\0D:\\Games\\Xbox\0..\\..\\x\0".encode("utf-16-le")
        self.assertEqual(library.parse_gaming_root(data), ["XboxGames", "Games\\Xbox"])
        for bad in (None, b"", b"RGBX", b"NOPE" + b"\x00" * 20, "text"):
            with self.subTest(bad=bad):
                self.assertEqual(library.parse_gaming_root(bad), [])

    def test_xbox_games_from_gaming_roots_and_registered_packages(self):
        drives, registry = xbox_fixture(self.root)
        result = library.XboxSource(drives=drives, registry=registry).scan()
        self.assertTrue(result.available)
        games = {game["id"]: game for game in result.games}
        self.assertEqual(set(games), {"xbox:Microsoft.624F8B84B80_8wekyb3d8bbwe",
                                      f"xbox:BethesdaSoftworks.ProjectGold_{library.publisher_id('CN=Bethesda')}",
                                      "xbox:Microsoft.MinecraftLauncher_8wekyb3d8bbwe"})
        forza = games["xbox:Microsoft.624F8B84B80_8wekyb3d8bbwe"]
        self.assertEqual((forza["title"], forza["source"], forza["canLaunch"]), ("Forza Horizon 5", "xbox", True))
        self.assertEqual(forza["launch"], {"aumid": "Microsoft.624F8B84B80_8wekyb3d8bbwe!Game"})
        self.assertTrue(forza["exe"].endswith("ForzaHorizon5.exe"))
        self.assertEqual(Path(forza["coverPath"]).name, "GraphicsLogo.png")
        starfield = next(game for game in result.games if game["id"].startswith("xbox:BethesdaSoftworks"))
        self.assertEqual(starfield["title"], "Starfield")  # resource name -> folder name
        self.assertTrue(starfield["launch"]["aumid"].endswith("!Game"))  # App ID from appxmanifest.xml
        self.assertIsNone(starfield["coverPath"])
        self.assertIsNone(starfield["exe"])  # declared but missing
        self.assertEqual(games["xbox:Microsoft.MinecraftLauncher_8wekyb3d8bbwe"]["title"], "Minecraft Launcher")
        # The .GamingRoot folder on its own (no registry) finds Forza too.
        alone = library.XboxSource(drives=drives, registry=FakeRegistry()).scan()
        self.assertIn("xbox:Microsoft.624F8B84B80_8wekyb3d8bbwe", {game["id"] for game in alone.games})
        self.assertEqual(library.XboxSource(drives=[], registry=FakeRegistry()).scan().games, [])
        self.assertFalse(library.XboxSource(drives=[], registry=FakeRegistry()).scan().available)

    def test_ea_games_from_offer_manifests_and_registry(self):
        content, registry = ea_fixture(self.root)
        result = library.EaSource(content_folder=content, registry=registry).scan()
        self.assertTrue(result.available)
        games = {game["id"]: game for game in result.games}
        self.assertEqual(set(games), {"ea:OFB-EAST:109546867", "ea:Origin.OFR.50.0002694", "ea:196937"})
        bf1 = games["ea:OFB-EAST:109546867"]
        self.assertEqual(bf1["title"], "Battlefield™ 1")
        self.assertEqual(bf1["launch"], {"uri": "origin2://game/launch?offerIds=OFB-EAST%3A109546867"})
        self.assertTrue(bf1["exe"].endswith("bf1.exe"))
        self.assertTrue(games["ea:Origin.OFR.50.0002694"]["exe"].endswith("TS4_x64.exe"))
        fifa = games["ea:196937"]  # registry only: listed, but no offer ID to launch it with
        self.assertFalse(fifa["canLaunch"])
        self.assertEqual(library.ea_offer_id("OFB-EAST52017"), "OFB-EAST:52017")
        self.assertEqual(library.ea_offer_id("Origin.OFR.50.0001000"), "Origin.OFR.50.0001000")
        self.assertIsNone(library.ea_offer_id("../x"))
        missing = library.EaSource(content_folder=self.root / "none", registry=FakeRegistry()).scan()
        self.assertEqual((missing.available, missing.games), (False, []))

    def test_ubisoft_games_from_the_launcher_registry(self):
        result = library.UbisoftSource(registry=ubisoft_registry(self.root)).scan()
        games = {game["id"]: game for game in result.games}
        self.assertEqual(set(games), {"ubisoft:13504", "ubisoft:4553"})
        valhalla = games["ubisoft:13504"]
        self.assertEqual((valhalla["title"], valhalla["sizeBytes"]), ("Assassin's Creed Valhalla", 1024000))
        self.assertEqual(valhalla["launch"], {"uri": "uplay://launch/13504/0"})
        self.assertTrue(valhalla["exe"].endswith("ACValhalla.exe"))
        self.assertEqual(games["ubisoft:4553"]["title"], "Anno 1800")  # folder name without an uninstall entry
        self.assertFalse(library.UbisoftSource(registry=FakeRegistry()).scan().available)

    def test_battlenet_products_from_product_db(self):
        db, registry = battlenet_fixture(self.root)
        result = library.BattleNetSource(product_db=db, registry=registry).scan()
        self.assertTrue(result.available)
        games = {game["id"]: game for game in result.games}
        self.assertEqual(set(games), {"battlenet:wow", "battlenet:fenris", "battlenet:newgame"})
        self.assertEqual((games["battlenet:wow"]["title"], games["battlenet:wow"]["launch"]),
                         ("World of Warcraft", {"uri": "battlenet://WoW"}))
        self.assertEqual(games["battlenet:fenris"]["launch"], {"uri": "battlenet://Fen"})
        self.assertTrue(games["battlenet:wow"]["exe"].endswith("Wow.exe"))
        mystery = games["battlenet:newgame"]
        self.assertEqual((mystery["title"], mystery["canLaunch"]), ("New Game Deluxe", False))
        self.assertFalse(library.BattleNetSource(product_db=self.root / "none.db", registry=registry).scan().available)
        garbage = write(self.root / "garbage.db", b"\xff" * 40)
        self.assertEqual(library.BattleNetSource(product_db=garbage, registry=registry).scan().games, [])

    def test_protobuf_reader_rejects_truncated_data(self):
        self.assertEqual(library.protobuf_fields(field(1, "ab") + field(2, 300)), [(1, b"ab"), (2, 300)])
        for bad in (b"\x0a\x05ab", b"\x80", b"\x0b", b"\x00\x01"):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                library.protobuf_fields(bad)

    def test_main_executable_skips_installers_and_crash_reporters(self):
        folder = self.root / "Game"
        write(folder / "unins000.exe", b"MZ" * 900)
        write(folder / "UnityCrashHandler64.exe", b"MZ" * 900)
        write(folder / "vcredist_x64.exe", b"MZ" * 900)
        self.assertIsNone(library.main_executable(folder, "My Game"))
        write(folder / "Tool.exe", b"MZ" * 10)
        write(folder / "Binaries" / "Win64" / "MyGame-Win64-Shipping.exe", b"MZ" * 500)
        self.assertTrue(library.main_executable(folder, "My Game").endswith("MyGame-Win64-Shipping.exe"))
        self.assertIsNone(library.main_executable(self.root / "missing", "x"))

    def test_sunshine_apps_are_matched_to_library_games(self):
        game = {"title": "Cyberpunk 2077™", "steamAppID": "1091500", "installDir": "D:\\Games\\Cyberpunk 2077",
                "exe": "D:\\Games\\Cyberpunk 2077\\bin\\x64\\Cyberpunk2077.exe"}
        self.assertEqual(library.sunshine_match(game, [{"name": "Steam Big Picture", "cmd": "steam://open/bigpicture"},
                                                       {"name": "CP", "detached": ["steam://rungameid/1091500"]}]), "CP")
        self.assertIsNone(library.sunshine_match(game, [{"name": "Other", "detached": ["steam://rungameid/10915001"]}]))
        self.assertEqual(library.sunshine_match(game, [{"name": "Night City", "cmd": '"D:\\Games\\Cyberpunk 2077\\bin\\x64\\Cyberpunk2077.exe"'}]),
                         "Night City")
        self.assertEqual(library.sunshine_match(game, [{"name": "Cyberpunk 2077"}]), "Cyberpunk 2077")
        epic = {"title": "Hades", "epicAppName": "Min"}
        self.assertEqual(library.sunshine_match(epic, [{"name": "H", "cmd": "com.epicgames.launcher://apps/min%3Aabc%3AMin?action=launch"}]), "H")
        ubisoft = {"title": "AC", "launch": {"uri": "uplay://launch/13504/0"}}
        self.assertEqual(library.sunshine_match(ubisoft, [{"name": "U", "detached": ["uplay://launch/13504/0"]}]), "U")
        self.assertIsNone(library.sunshine_match({"title": "x", "launch": {"uri": "uplay://launch/1/0"}},
                                                 [{"name": "U", "cmd": "uplay://launch/1/01"}]))
        xbox = {"title": "FH5", "launch": {"aumid": "Microsoft.624F8B84B80_8wekyb3d8bbwe!Game"}}
        self.assertEqual(library.sunshine_match(xbox, [{"name": "X", "cmd": "explorer.exe shell:AppsFolder\\Microsoft.624F8B84B80_8wekyb3d8bbwe!Game"}]), "X")


# MARK: - The library

class FakeLauncher:
    def __init__(self):
        self.uris, self.apps, self.started = [], [], []

    def open_uri(self, uri):
        self.uris.append(uri)

    def open_app(self, aumid):
        self.apps.append(aumid)

    def start(self, exe, arguments, working_dir):
        self.started.append((exe, arguments, working_dir))


SUNSHINE_APPS = [{"name": "Desktop", "image-path": "desktop.png"},
                 {"name": "Steam Big Picture", "detached": ["steam://open/bigpicture"], "image-path": "steam.png"},
                 {"name": "Dota", "detached": ["steam://rungameid/570"]},
                 {"name": "Emulator", "cmd": "C:\\Emu\\emu.exe --fullscreen"}]


def full_library(root, launcher, icons, sunshine_launcher=None, sunshine=SUNSHINE_APPS):
    drives, xbox_registry = xbox_fixture(root / "xbox")
    content, ea_registry = ea_fixture(root / "ea")
    db, battlenet_registry = battlenet_fixture(root / "bnet")
    return library.GameLibrary(
        sources=[library.SteamSource(root=steam_fixture(root / "Steam")),
                 library.EpicSource(data_folder=epic_fixture(root)),
                 library.GogSource(registry=FakeRegistry(gog_keys(root))),
                 library.XboxSource(drives=drives, registry=xbox_registry),
                 library.EaSource(content_folder=content, registry=ea_registry),
                 library.UbisoftSource(registry=ubisoft_registry(root)),
                 library.BattleNetSource(product_db=db, registry=battlenet_registry)],
        icons=icons, launcher=launcher, sunshine_entries=lambda: sunshine, sunshine_launcher=sunshine_launcher)


class LibraryTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.root = Path(self.folder.name).resolve()
        self.launcher = FakeLauncher()
        self.icons = orbit_icons.IconRegistry(extractor=lambda path, index: None)
        self.started = []
        self.library = full_library(self.root, self.launcher, self.icons, sunshine_launcher=self.started.append)

    def tearDown(self):
        self.folder.cleanup()

    def test_snapshot_shape_order_sources_and_running_games(self):
        dota_exe = str(self.root / "Steam" / "SecondLibrary" / "steamapps" / "common" / "dota 2 beta" / "game" / "bin" / "win64" / "dota2.exe")
        snapshot = self.library.snapshot([dota_exe, None])
        self.assertTrue(snapshot["scannedAt"].endswith("Z"))
        self.assertEqual(snapshot["sources"], [{"source": "steam", "available": True, "count": 3},
                                               {"source": "epic", "available": True, "count": 1},
                                               {"source": "gog", "available": True, "count": 1},
                                               {"source": "xbox", "available": True, "count": 3},
                                               {"source": "ea", "available": True, "count": 3},
                                               {"source": "ubisoft", "available": True, "count": 2},
                                               {"source": "battlenet", "available": True, "count": 3},
                                               {"source": "sunshine", "available": True, "count": 3}])
        games = snapshot["games"]
        self.assertEqual(len(games), 19)
        self.assertEqual(len({game["id"] for game in games}), 19)
        for game in games:
            self.assertEqual(set(game), {"id", "source", "title", "sizeBytes", "lastPlayedAt", "isRunning",
                                         "coverID", "coverURL", "iconID", "sunshineApp", "canLaunch"})
            self.assertTrue(library.GAME_ID.fullmatch(game["id"]), game["id"])
            self.assertEqual(game["id"].split(":", 1)[0], game["source"])
        self.assertEqual(games[0]["id"], "steam:570")  # running first
        self.assertTrue(games[0]["isRunning"])
        self.assertEqual(games[0]["sunshineApp"], "Dota")
        self.assertEqual(games[1]["id"], "steam:1091500")  # then most recently played
        self.assertEqual(sum(game["isRunning"] for game in games), 1)
        text = json.dumps(snapshot)
        self.assertNotIn(str(self.root), text)  # never a path
        self.assertNotIn(str(self.root).replace("\\", "/"), text)
        self.assertNotIn("dipinstallpath", text)
        self.assertRegex(games[1]["coverID"], r"^[0-9a-f]{32}$")
        self.assertRegex(games[1]["iconID"], r"^[0-9a-f]{32}$")
        steam_730 = next(game for game in games if game["id"] == "steam:730")
        self.assertIsNone(steam_730["coverID"])
        self.assertEqual(steam_730["coverURL"], "https://shared.steamstatic.com/store_item_assets/steam/apps/730/library_600x900.jpg")
        # Sunshine apps that are a library game appear once, as that game; the others stay listed.
        sunshine = [game for game in games if game["source"] == "sunshine"]
        self.assertEqual(sorted(game["title"] for game in sunshine), ["Desktop", "Emulator", "Steam Big Picture"])
        self.assertEqual({game["title"]: game["canLaunch"] for game in sunshine},
                         {"Desktop": False, "Emulator": True, "Steam Big Picture": True})
        self.assertTrue(all(game["sunshineApp"] == game["title"] for game in sunshine))
        self.assertEqual(sunshine[0]["id"], f"sunshine:{library.sunshine_game_id(sunshine[0]['title'])}")
        forza = next(game for game in games if game["title"] == "Forza Horizon 5")
        self.assertRegex(forza["coverID"], r"^[0-9a-f]{32}$")

    def test_covers_are_served_by_opaque_id_only(self):
        games = self.library.snapshot()["games"]
        cover = next(game["coverID"] for game in games if game["id"] == "steam:1091500")
        self.assertEqual(self.library.covers.read(cover), (JPEG, "image/jpeg"))
        forza = next(game["coverID"] for game in games if game["title"] == "Forza Horizon 5")
        self.assertEqual(self.library.covers.read(forza), (PNG, "image/png"))
        for bad in ("0" * 32, "../../etc/passwd", str(self.root), "", None):
            with self.assertRaises(KeyError):
                self.library.covers.read(bad)
        not_image = write(self.root / "fake.jpg", b"<html>")
        identity = self.library.covers.register(not_image)
        with self.assertRaises(OSError):
            self.library.covers.read(identity)
        huge = write(self.root / "huge.jpg", JPEG + b"\x00" * library.MAX_COVER_BYTES)
        with self.assertRaises(OSError):
            self.library.covers.read(self.library.covers.register(huge))

    def test_launch_through_each_store(self):
        self.assertEqual(self.library.launch("steam:1091500")["title"], "Cyberpunk 2077")
        self.library.launch("epic:Min")
        self.library.launch("gog:1207664643")
        self.library.launch("xbox:Microsoft.624F8B84B80_8wekyb3d8bbwe")
        self.library.launch("ea:Origin.OFR.50.0002694")
        self.library.launch("ubisoft:13504")
        self.library.launch("battlenet:wow")
        emulator = next(game["id"] for game in self.library.snapshot()["games"] if game["title"] == "Emulator")
        self.library.launch(emulator)
        self.assertEqual(self.launcher.uris, ["steam://rungameid/1091500",
                                              "com.epicgames.launcher://apps/min%3Aabc123%3AMin?action=launch&silent=true",
                                              "origin2://game/launch?offerIds=Origin.OFR.50.0002694",
                                              "uplay://launch/13504/0", "battlenet://WoW"])
        self.assertEqual(self.launcher.apps, ["Microsoft.624F8B84B80_8wekyb3d8bbwe!Game"])
        self.assertEqual(self.launcher.started[0][1:], ("-nologo", self.launcher.started[0][2]))
        self.assertTrue(self.launcher.started[0][0].endswith("witcher3.exe"))
        self.assertEqual(self.started, [SUNSHINE_APPS[3]])
        for refused in ("steam:730", "ea:196937", "battlenet:newgame",
                        f"sunshine:{library.sunshine_game_id('Desktop')}"):
            with self.subTest(game=refused), self.assertRaises(PermissionError):
                self.library.launch(refused)
        with self.assertRaises(KeyError):
            self.library.launch("steam:1")

    def test_running_executable_maps_to_the_library_game(self):
        self.library.scan()
        exe = self.root / "Steam" / "steamapps" / "common" / "Cyberpunk 2077" / "bin" / "x64" / "Cyberpunk2077.exe"
        self.assertEqual(self.library.match_executable(str(exe))["title"], "Cyberpunk 2077")
        self.assertEqual(self.library.match_executable(str(exe).upper().replace("/", "\\"))["id"], "steam:1091500")
        self.assertIsNone(self.library.match_executable(str(self.root / "Steam" / "steamapps" / "common" / "Cyberpunk 20777" / "x.exe")))
        self.assertIsNone(self.library.match_executable(None))
        valhalla = self.root / "Ubisoft" / "games" / "Assassin's Creed Valhalla" / "ACValhalla.exe"
        self.assertEqual(self.library.match_executable(str(valhalla))["id"], "ubisoft:13504")
        self.assertTrue(all(root.endswith("/") for root in self.library.install_roots()))

    def test_failing_store_is_reported_unavailable_not_fatal(self):
        broken = Mock(store="epic")
        broken.scan.side_effect = RuntimeError("corrupt")
        bad_ids = Mock(store="steam")
        bad_ids.scan.return_value = library.StoreScan("steam", True, [
            library._game("steam", "../../x", "Bad"), library._game("steam", "1", ""), library._game("steam", "2", "Ok"),
            library._game("steam", "2", "Duplicate")])

        def failing_sunshine():
            raise OSError("unreadable")
        lib = library.GameLibrary(sources=[broken, bad_ids], icons=self.icons, launcher=self.launcher,
                                  sunshine_entries=failing_sunshine)
        snapshot = lib.snapshot()
        self.assertEqual(snapshot["sources"], [{"source": "epic", "available": False, "count": 0},
                                               {"source": "steam", "available": True, "count": 1},
                                               {"source": "sunshine", "available": False, "count": 0}])
        self.assertEqual([(game["id"], game["title"]) for game in snapshot["games"]], [("steam:2", "Ok")])

    def test_scan_is_cached_until_the_ttl_or_a_rescan(self):
        source = Mock(store="steam")
        source.scan.return_value = library.StoreScan("steam", True, [])
        now = [1000.0]
        lib = library.GameLibrary(sources=[source], icons=self.icons, launcher=self.launcher, clock=lambda: now[0])
        lib.snapshot()
        lib.snapshot()
        self.assertEqual(source.scan.call_count, 1)
        lib.scan(force=True)
        self.assertEqual(source.scan.call_count, 2)
        now[0] += library.SCAN_TTL_SECONDS + 1
        lib.snapshot()
        self.assertEqual(source.scan.call_count, 3)

    def test_real_launcher_refuses_anything_but_store_links_and_app_ids(self):
        launcher = library.Launcher()
        for uri in ("C:\\Windows\\System32\\cmd.exe", "file:///C:/x.exe", "https://example.com", "ms-settings:", None):
            with self.subTest(uri=uri), self.assertRaises(PermissionError):
                launcher.open_uri(uri)
        for aumid in ("cmd.exe", "Microsoft.X_8wekyb3d8bbwe!Game & calc", "Microsoft.X_8wekyb3d8bbwe", None):
            with self.subTest(aumid=aumid), self.assertRaises(PermissionError):
                launcher.open_app(aumid)
        if os.name != "nt":
            with self.assertRaises(OSError):
                launcher.open_uri("steam://rungameid/570")
            with self.assertRaises(OSError):
                launcher.open_app("Microsoft.X_8wekyb3d8bbwe!Game")

    def test_default_sources_cover_every_launcher(self):
        self.assertEqual([source.store for source in library.default_sources()],
                         ["steam", "epic", "gog", "xbox", "ea", "ubisoft", "battlenet"])
        self.assertEqual(library.SOURCES, ("steam", "epic", "gog", "xbox", "ea", "ubisoft", "battlenet", "sunshine"))


# MARK: - HTTP routes

class LibraryAPITests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        root = Path(self.folder.name).resolve()
        library.clear_executable_cache()
        self.launcher = FakeLauncher()
        self.library = full_library(root, self.launcher, orbit_icons.IconRegistry(extractor=lambda path, index: None))
        self.auth = {"Authorization": f"Bearer {TOKEN}"}
        self.patches = [patch.object(agent, "LIBRARY", self.library), patch.object(agent, "API_TOKEN", TOKEN),
                        patch.object(agent, "WIDGET_TOKEN", "widget-only-token"),
                        patch.object(agent, "running_executables", return_value=[])]
        for item in self.patches:
            item.start()
        self.https = TestClient(agent.app, base_url="https://testserver")
        self.http = TestClient(agent.app)

    def tearDown(self):
        self.https.close()
        self.http.close()
        for item in reversed(self.patches):
            item.stop()
        self.folder.cleanup()

    def test_every_route_needs_the_main_token_and_https_before_doing_anything(self):
        routes = (("get", "/api/library", None), ("post", "/api/library/rescan", None),
                  ("get", f"/api/library/cover/{'0' * 32}", None), ("post", "/api/library/launch", {"id": "steam:570"}))
        with patch.object(self.library, "scan") as scan:
            for method, path, body in routes:
                options = {"json": body} if body is not None else {}
                with self.subTest(path=path):
                    self.assertEqual(getattr(self.https, method)(path, **options).status_code, 401)
                    self.assertEqual(getattr(self.https, method)(path, headers={"Authorization": "Bearer widget-only-token"},
                                                                 **options).status_code, 401)
                    self.assertEqual(getattr(self.http, method)(path, headers=self.auth, **options).status_code, 426)
            scan.assert_not_called()
        self.assertEqual(self.launcher.uris, [])

    def test_library_listing_and_rescan(self):
        response = self.https.get("/api/library", headers=self.auth)
        self.assertEqual(response.status_code, 200)
        body = response.json()
        self.assertEqual(set(body), {"scannedAt", "sources", "games"})
        self.assertIn("steam:1091500", {game["id"] for game in body["games"]})
        self.assertIn("xbox:Microsoft.624F8B84B80_8wekyb3d8bbwe", {game["id"] for game in body["games"]})
        with patch.object(agent, "running_executables", return_value=[]) as running:
            rescanned = self.https.post("/api/library/rescan", headers=self.auth)
        self.assertEqual(rescanned.status_code, 200)
        self.assertEqual(len(rescanned.json()["games"]), len(body["games"]))
        running.assert_called_once()

    def test_cover_endpoint(self):
        cover = next(game["coverID"] for game in self.https.get("/api/library", headers=self.auth).json()["games"] if game["coverID"])
        response = self.https.get(f"/api/library/cover/{cover}", headers=self.auth)
        self.assertEqual(response.status_code, 200)
        self.assertIn(response.headers["content-type"], ("image/jpeg", "image/png"))
        self.assertIn("max-age", response.headers["cache-control"])
        self.assertEqual(response.headers["x-content-type-options"], "nosniff")
        self.assertEqual(self.https.get(f"/api/library/cover/{'0' * 32}", headers=self.auth).status_code, 404)
        # Anything that is not an opaque cover ID is refused before reaching the file system.
        self.assertIn(self.https.get("/api/library/cover/..%2F..%2Fsecret", headers=self.auth).status_code, (403, 404, 422))
        self.assertEqual(self.https.get("/api/library/cover/not-hex", headers=self.auth).status_code, 422)

    def test_launch_takes_only_ids_from_the_scan(self):
        with patch.object(agent, "require_windows"):
            response = self.https.post("/api/library/launch", json={"id": "steam:1091500"}, headers=self.auth)
            self.assertEqual(response.status_code, 202)
            self.assertEqual(response.json(), {"status": "launch_requested", "id": "steam:1091500", "title": "Cyberpunk 2077"})
            self.assertEqual(self.https.post("/api/library/launch", json={"id": "ubisoft:13504"}, headers=self.auth).status_code, 202)
            self.assertEqual(self.https.post("/api/library/launch", json={"id": "steam:730"}, headers=self.auth).status_code, 409)
            self.assertEqual(self.https.post("/api/library/launch", json={"id": "steam:42"}, headers=self.auth).status_code, 404)
            for bad in ("uplay:1", "C:\\Windows\\System32\\cmd.exe", "steam://rungameid/570", "steam:570 & calc", "x" * 300, ""):
                with self.subTest(bad=bad):
                    self.assertEqual(self.https.post("/api/library/launch", json={"id": bad}, headers=self.auth).status_code, 422)
            self.assertEqual(self.https.post("/api/library/launch", json={"path": "C:\\x.exe"}, headers=self.auth).status_code, 422)
            with patch.object(agent, "BOOT_MODE", True):
                self.assertEqual(self.https.post("/api/library/launch", json={"id": "steam:570"}, headers=self.auth).status_code, 409)
            with patch.object(self.launcher, "open_uri", side_effect=OSError("no handler")):
                self.assertEqual(self.https.post("/api/library/launch", json={"id": "steam:570"}, headers=self.auth).status_code, 503)
        self.assertEqual(self.launcher.uris, ["steam://rungameid/1091500", "uplay://launch/13504/0"])
        if os.name != "nt":  # PC controls need Windows; on Windows the fake launcher runs instead
            self.assertEqual(self.https.post("/api/library/launch", json={"id": "steam:570"}, headers=self.auth).status_code, 501)

    def test_feature_is_advertised_and_bundled(self):
        self.assertIn("library", capabilities.KNOWN_FEATURES)
        body = self.https.get("/api/capabilities", headers=self.auth).json()
        self.assertIn("library", body["features"])
        self.assertEqual(body["agentVersion"], "4.8.0b2")
        script = (Path(agent.__file__).resolve().parent / "build_exe.bat").read_text(encoding="utf-8")
        self.assertIn('--hidden-import "orbit_library"', script)


# MARK: - The running game in status

class StatusGameTests(unittest.TestCase):
    def run_worker(self, lib, game, frames=None):
        state = copy.deepcopy(agent.STATE)
        stop = Mock()
        stop.wait.side_effect = [False, True]
        with patch.object(agent, "LIBRARY", lib), patch.object(agent, "STATE", state), patch.object(agent, "STOP_EVENT", stop), \
             patch.object(agent, "HISTORY_RECORDER", None), \
             patch.object(agent.psutil, "virtual_memory", return_value=SimpleNamespace(used=1, total=2)), \
             patch.object(agent.psutil, "disk_usage", return_value=SimpleNamespace(used=1, total=2)), \
             patch.object(agent, "io_metrics", return_value={}), patch.object(agent, "nvidia_metrics", return_value=[]), \
             patch.object(agent, "detect_game", return_value=game) as detect, \
             patch.object(agent, "read_fps", return_value=frames or {"fps": None}), patch.object(agent, "audio_metrics", return_value={}), \
             patch.object(agent.orbit_alerts, "observe"), patch.object(agent.orbit_energy, "record_tick"):
            agent.telemetry_worker()
        return state, detect

    def test_status_names_the_running_library_game(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            lib = library.GameLibrary(sources=[library.SteamSource(root=steam_fixture(root / "Steam"))],
                                      icons=orbit_icons.IconRegistry(extractor=lambda path, index: None), launcher=FakeLauncher())
            lib.scan()
            exe = str(root / "Steam" / "steamapps" / "common" / "Cyberpunk 2077" / "bin" / "x64" / "Cyberpunk2077.exe")
            game = {"name": "cyberpunk2077", "process": "Cyberpunk2077.exe", "pid": 7, "exe": exe, "foreground": True, "created": 1}
            state, detect = self.run_worker(lib, game)
            self.assertEqual((state["activeGame"], state["activeGameID"], state["activeGameProcess"]),
                             ("Cyberpunk 2077", "steam:1091500", "Cyberpunk2077.exe"))
            self.assertTrue(any(path.endswith("cyberpunk 2077/") for path in detect.call_args.kwargs["roots"]))
            # A game outside the library keeps its exe name and has no ID.
            other = {"name": "indie", "process": "indie.exe", "pid": 8, "exe": "D:/Indie/indie.exe", "foreground": True, "created": 1}
            state, _ = self.run_worker(lib, other)
            self.assertEqual((state["activeGame"], state["activeGameID"]), ("indie", None))
            # FPS readings that name another game drop the library ID.
            state, _ = self.run_worker(lib, game, {"fps": 60, "activeGame": "other", "activeGameProcess": "other.exe"})
            self.assertEqual((state["activeGame"], state["activeGameID"]), ("other", None))
            state, _ = self.run_worker(lib, None)
            self.assertEqual((state["activeGame"], state["activeGameID"]), (None, None))

    def test_detection_accepts_games_under_library_folders(self):
        processes = [SimpleNamespace(info={"pid": 9, "name": "Game.exe", "exe": "D:/MyGames/Indie/Game.exe", "create_time": 1}),
                     SimpleNamespace(info={"pid": 10, "name": "notepad.exe", "exe": "C:/Windows/notepad.exe", "create_time": 2})]
        with patch.object(hardware.psutil, "process_iter", return_value=processes), patch.object(hardware, "foreground_pid", return_value=9):
            self.assertIsNone(hardware.detect_game({}))
            found = hardware.detect_game({}, roots=["d:/mygames/indie/"])
            self.assertIsNone(hardware.detect_game({}, roots=["/", "", None, "c:/"]))  # never a whole drive
        self.assertEqual((found["pid"], found["exe"]), (9, "D:/MyGames/Indie/Game.exe"))


if __name__ == "__main__":
    unittest.main()
