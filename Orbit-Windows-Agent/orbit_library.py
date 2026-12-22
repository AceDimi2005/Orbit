"""The PC's game library (feature `library`): every installed game, not only Sunshine's apps.

Sources, each read from local files or the registry and robust to missing or corrupt data
(a source that fails is reported unavailable; it never hides the others):

- steam: steamapps/libraryfolders.vdf lists the libraries, each appmanifest_<id>.acf one
  installed app. Covers come from appcache/librarycache, in the old flat layout
  (<id>_library_600x900.jpg) and the 2024 per-app folders (<id>/…/library_600x900.jpg);
  without a local cover the app ID gives Steam's public artwork URL. Launch: steam://rungameid/<id>.
- epic: one JSON .item manifest per install in ProgramData; portrait artwork URLs come from the
  launcher's catalog cache when it has them. Launch: com.epicgames.launcher://apps/…?action=launch.
- gog: one registry key per game under HKLM\\SOFTWARE\\WOW6432Node\\GOG.com\\Games. Launch: the
  game's own executable and arguments from that key (GOG Galaxy has no launch URI).
- xbox: PC Game Pass / Microsoft Store games. Every fixed drive's .GamingRoot names the Xbox app's
  install folders (XboxGames by default); each game has a MicrosoftGame.config. Packages registered
  in the AppModel repository whose folder holds a MicrosoftGame.config count too. Launch:
  shell:AppsFolder\\<PackageFamilyName>!<AppId> through explorer.exe.
- ea: EA app / Origin offer manifests (ProgramData\\Origin\\LocalContent\\…\\<offer>.mfst) and the
  EA Games registry keys, each install confirmed by its __Installer\\installerdata.xml. Launch:
  origin2://game/launch?offerIds=<offer> (only when the offer ID is known).
- ubisoft: HKLM\\SOFTWARE\\WOW6432Node\\Ubisoft\\Launcher\\Installs\\<id>, titles and sizes from the
  matching "Uplay Install <id>" uninstall key. Launch: uplay://launch/<id>/0.
- battlenet: ProgramData\\Battle.net\\Agent\\product.db (protobuf). Launch: battlenet://<code> for the
  products whose code is known.
- sunshine: Sunshine's own apps (apps.json) that are not already one of the games above, so
  nothing the apps showed before disappears. A matched game carries the app's name in `sunshineApp`.

Privacy: listings never contain paths. Covers have opaque IDs (an HMAC of the file path under a
per-run key, like orbit_icons), executables become icon IDs from orbit_icons. Launching takes only
a game ID from the current scan; the URI, AUMID or executable always comes from local data.
"""
from base64 import b64decode
from collections import OrderedDict
import hashlib
import hmac
import json
import ntpath
import os
from pathlib import Path
import re
import secrets
import subprocess
import threading
import time
from datetime import datetime, timezone
from urllib.parse import parse_qs, quote
from xml.etree import ElementTree

import orbit_not_games

SOURCES = ("steam", "epic", "gog", "xbox", "ea", "ubisoft", "battlenet", "sunshine")
GAME_ID = re.compile(r"^(steam|epic|gog|xbox|ea|ubisoft|battlenet|sunshine):[A-Za-z0-9._:-]{1,128}$")
COVER_ID = re.compile(r"^[0-9a-f]{32}$")
MAX_VDF_BYTES = 32 * 1024 * 1024
MAX_MANIFEST_BYTES = 4 * 1024 * 1024
MAX_XML_BYTES = 1024 * 1024
MAX_CATALOG_BYTES = 128 * 1024 * 1024
MAX_PRODUCT_DB_BYTES = 16 * 1024 * 1024
MAX_COVER_BYTES = 8 * 1024 * 1024
MAX_SCAN_ENTRIES = 3000
MAX_REGISTRY_KEYS = 4000
MAX_GAMES_PER_SOURCE = 5000
SCAN_TTL_SECONDS = 10 * 60
STEAM_TOOLS = frozenset({"228980", "1070560", "1391110", "1628350", "1826330", "2805730"})
STEAM_TOOL_PREFIXES = ("proton ", "steam linux runtime", "steamworks common", "steamvr beta")
STEAM_CDN = "https://shared.steamstatic.com/store_item_assets/steam/apps/{appid}/library_600x900.jpg"
HELPER_WORDS = ("unins", "crash", "setup", "redist", "vcredist", "vc_redist", "dxsetup", "directx", "ue4prereq",
                "ueprereq", "prereq", "easyanticheat", "eac_", "battleye", "beservice", "cefprocess", "helper",
                "report", "updater", "launcherpatcher", "dotnet", "physx", "touchup", "cleanup", "benchmark")
EPIC_URI = "com.epicgames.launcher://apps/{namespace}%3A{item}%3A{app}?action=launch&silent=true"
EA_URI = "origin2://game/launch?offerIds={offer}"
UBISOFT_URI = "uplay://launch/{id}/0"
BATTLENET_URI = "battlenet://{code}"
LAUNCH_URI_SCHEMES = ("steam://", "com.epicgames.launcher://", "uplay://", "battlenet://", "origin2://")
AUMID = re.compile(r"^[A-Za-z0-9.-]{1,50}_[0-9a-hjkmnp-tv-z]{13}![A-Za-z][A-Za-z0-9.]{0,63}$")
UNINSTALL_KEYS = (r"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall",
                  r"SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall")
# Battle.net products: product code in product.db -> (title, battlenet:// launch code).
BATTLENET_PRODUCTS = {
    "wow": ("World of Warcraft", "WoW"), "d3": ("Diablo III", "D3"), "s2": ("StarCraft II", "S2"),
    "s1": ("StarCraft: Remastered", "S1"), "pro": ("Overwatch 2", "Pro"), "hero": ("Heroes of the Storm", "Hero"),
    "hs_beta": ("Hearthstone", "WTCG"), "osi": ("Diablo II: Resurrected", "OSI"), "fenris": ("Diablo IV", "Fen"),
    "w3": ("Warcraft III: Reforged", "W3"), "anbs": ("Diablo Immortal", "ANBS"),
    "rtro": ("Blizzard Arcade Collection", "RTRO"), "wlby": ("Crash Bandicoot 4: It's About Time", "WLBY"),
    "odin": ("Call of Duty: Modern Warfare", "ODIN"), "viper": ("Call of Duty: Black Ops 4", "VIPR"),
    "lazr": ("Call of Duty: Modern Warfare 2 Campaign Remastered", "LAZR"),
    "zeus": ("Call of Duty: Black Ops Cold War", "ZEUS"), "fore": ("Call of Duty: Vanguard", "FORE"),
    "auks": ("Call of Duty", "AUKS"),
}
BATTLENET_SKIP = frozenset({"agent", "battle.net", "bna", "bts", "app"})


# MARK: - Valve KeyValues (VDF/ACF text format)

class _CaseInsensitive(dict):
    """Steam writes the same key as "LastPlayed" or "lastplayed" depending on the file."""

    def get(self, key, default=None):
        if key in self:
            return self[key]
        folded = str(key).casefold()
        for name, value in self.items():
            if str(name).casefold() == folded:
                return value
        return default


def parse_vdf(text):
    """Parse Valve's text KeyValues into nested dicts. Unknown syntax ends the parse
    at that point instead of raising, so one odd file never hides a whole library."""
    tokens = _vdf_tokens(text)
    root = _CaseInsensitive()
    stack = [root]
    pending = None
    for token, quoted in tokens:
        if not quoted and token == "{":
            if pending is None:
                break
            child = _CaseInsensitive()
            stack[-1][pending] = child
            stack.append(child)
            pending = None
        elif not quoted and token == "}":
            if len(stack) == 1:
                break
            stack.pop()
            pending = None
        elif pending is None:
            pending = token
        else:
            stack[-1][pending] = token
            pending = None
    return root


def _vdf_tokens(text):
    index, length = 0, len(text)
    escapes = {"n": "\n", "t": "\t", "\\": "\\", '"': '"'}
    while index < length:
        character = text[index]
        if character.isspace():
            index += 1
        elif text.startswith("//", index):
            newline = text.find("\n", index)
            index = length if newline < 0 else newline + 1
        elif character in "{}":
            yield character, False
            index += 1
        elif character == '"':
            index += 1
            value = []
            while index < length and text[index] != '"':
                if text[index] == "\\" and index + 1 < length:
                    value.append(escapes.get(text[index + 1], text[index + 1]))
                    index += 2
                else:
                    value.append(text[index])
                    index += 1
            index += 1
            yield "".join(value), True
        elif character == "[":  # Conditionals such as [$WIN32] are ignored.
            close = text.find("]", index)
            index = length if close < 0 else close + 1
        else:
            start = index
            while index < length and not text[index].isspace() and text[index] not in '{}"':
                index += 1
            yield text[start:index], True


def read_vdf(path, limit=MAX_VDF_BYTES):
    try:
        if os.path.getsize(path) > limit:
            return _CaseInsensitive()
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            return parse_vdf(handle.read())
    except OSError:
        return _CaseInsensitive()


# MARK: - Helpers

def _int(value):
    try:
        number = int(str(value).strip())
    except (TypeError, ValueError):
        return None
    return number if number >= 0 else None


def _iso(timestamp):
    if not timestamp:
        return None
    try:
        return datetime.fromtimestamp(int(timestamp), timezone.utc).isoformat().replace("+00:00", "Z")
    except (OverflowError, OSError, ValueError):
        return None


def _text(value, limit=200):
    """A clean one-line string from local data, or None."""
    if not isinstance(value, str):
        return None
    value = " ".join(value.replace("\0", " ").split())
    return value[:limit] if value else None


def normalized_title(text):
    """"DOOM Eternal™" and "Doom Eternal" match."""
    return re.sub(r"[^0-9a-z]+", "", str(text or "").casefold().replace("™", "").replace("®", ""))


def _norm_path(value):
    return str(value or "").replace("\\", "/").rstrip("/").casefold()


def _is_dir(path):
    try:
        return bool(path) and Path(path).is_dir()
    except (OSError, ValueError):
        return False


def _is_file(path):
    try:
        return bool(path) and Path(path).is_file()
    except (OSError, ValueError):
        return False


def _read_bytes(path, limit):
    """File contents up to `limit` bytes, or None when missing, unreadable or larger."""
    try:
        if os.path.getsize(path) > limit:
            return None
        with open(path, "rb") as handle:
            return handle.read(limit + 1)
    except (OSError, ValueError):
        return None


def _read_xml(path):
    data = _read_bytes(path, MAX_XML_BYTES)
    if not data:
        return None
    try:
        return ElementTree.fromstring(data)
    except (ElementTree.ParseError, ValueError):
        return None


def _local(tag):
    return str(tag).rsplit("}", 1)[-1].casefold()


def _child(element, name):
    if element is None:
        return None
    for child in element:
        if _local(child.tag) == name:
            return child
    return None


def _children(element, name):
    return [child for child in (element if element is not None else []) if _local(child.tag) == name]


def _attribute(element, name):
    if element is None:
        return None
    for key, value in element.attrib.items():
        if _local(key) == name.casefold():
            return value
    return None


def is_helper_executable(name):
    stem = name.casefold()
    return any(word in stem for word in HELPER_WORDS)


def main_executable(folder, title, max_depth=3):
    """Best guess at a game's own executable: shallow, not an installer or crash
    reporter, preferring a name like the title. None when nothing plausible exists."""
    if not _is_dir(folder):
        return None
    folder = Path(folder)
    wanted = normalized_title(title)
    candidates = []
    seen = 0
    queue = [(folder, 0)]
    while queue and seen < MAX_SCAN_ENTRIES:
        current, depth = queue.pop(0)
        try:
            with os.scandir(current) as entries:
                for entry in entries:
                    seen += 1
                    if seen > MAX_SCAN_ENTRIES:
                        break
                    try:
                        if entry.is_dir(follow_symlinks=False):
                            # Skips __Installer and _CommonRedist, keeps Battle.net's _retail_ and _classic_.
                            hidden = entry.name.startswith((".", "__")) or (entry.name.startswith("_") and not entry.name.endswith("_"))
                            if depth < max_depth and not hidden:
                                queue.append((Path(entry.path), depth + 1))
                        elif entry.name.casefold().endswith(".exe") and not is_helper_executable(entry.name):
                            size = entry.stat(follow_symlinks=False).st_size
                            stem = normalized_title(entry.name[:-4])
                            score = (bool(wanted) and (stem == wanted or (len(stem) > 2 and (stem in wanted or wanted in stem))),
                                     -depth, size)
                            candidates.append((score, entry.path))
                    except OSError:
                        continue
        except OSError:
            continue
    return max(candidates)[1] if candidates else None


_EXE_CACHE = {}
_EXE_CACHE_LOCK = threading.Lock()


def cached_main_executable(folder, title):
    """main_executable, remembered per folder until the folder changes or a forced rescan,
    so the periodic rescan does not walk every game folder again."""
    try:
        stamp = os.stat(folder).st_mtime_ns
    except (OSError, TypeError, ValueError):
        return None
    key = (_norm_path(folder), normalized_title(title))
    with _EXE_CACHE_LOCK:
        cached = _EXE_CACHE.get(key)
    if cached is not None and cached[0] == stamp:
        return cached[1]
    found = main_executable(folder, title)
    with _EXE_CACHE_LOCK:
        if len(_EXE_CACHE) > 4096:
            _EXE_CACHE.clear()
        _EXE_CACHE[key] = (stamp, found)
    return found


def clear_executable_cache():
    with _EXE_CACHE_LOCK:
        _EXE_CACHE.clear()


def _game(source, identity, title, **fields):
    """One internal library row. Paths stay internal; snapshot() decides what leaves the PC."""
    game = {"id": f"{source}:{identity}", "source": source, "title": title, "sizeBytes": None,
            "lastPlayedAt": None, "installDir": None, "exe": None, "coverPath": None, "coverURL": None,
            "canLaunch": False, "launch": {}}
    game.update(fields)
    return game


def sunshine_command(entry):
    """The command a Sunshine app starts (`cmd`, else its first detached command), or None."""
    detached = entry.get("detached") or []
    command = entry.get("cmd") or (detached[0] if isinstance(detached, list) and detached else None)
    return command if isinstance(command, str) and command.strip() else None


def sunshine_match(game, entries):
    """The Sunshine app (by name) that starts this game, or None."""
    appid = game.get("steamAppID")
    install = _norm_path(game.get("installDir"))
    exe = _norm_path(game.get("exe"))
    epic = (game.get("epicAppName") or "").casefold()
    uri = str((game.get("launch") or {}).get("uri") or "").casefold().replace("\\", "/")
    aumid = str((game.get("launch") or {}).get("aumid") or "").casefold()
    title = normalized_title(game.get("title"))
    for entry in entries:
        name = entry.get("name")
        if not isinstance(name, str) or not name:
            continue
        commands = [entry.get("cmd")] + list(entry.get("detached") or [])
        text = " ".join(str(command) for command in commands if command).casefold().replace("\\", "/")
        if appid and re.search(rf"rungameid/{re.escape(str(appid))}(?!\d)", text):
            return name
        if epic and f"%3a{epic}" in text:
            return name
        if uri and not appid and re.search(re.escape(uri) + r"(?![0-9a-z])", text):
            return name
        if aumid and f"shell:appsfolder/{aumid}" in text:
            return name
        if (exe and exe in text) or (install and install in text):
            return name
        if title and normalized_title(name) == title:
            return name
    return None


# MARK: - Opaque cover IDs

class CoverRegistry:
    """Maps cover IDs this agent listed to image files; never accepts a path from a client."""

    def __init__(self, key=None, limit=4096):
        self._key = key or secrets.token_bytes(32)
        self._paths = OrderedDict()
        self._lock = threading.Lock()
        self._limit = limit

    def register(self, path):
        if not path:
            return None
        identity = hmac.new(self._key, str(path).casefold().encode("utf-8", "surrogatepass"), hashlib.sha256).hexdigest()[:32]
        with self._lock:
            self._paths[identity] = str(path)
            self._paths.move_to_end(identity)
            while len(self._paths) > self._limit:
                self._paths.popitem(last=False)
        return identity

    def read(self, identity):
        """(bytes, media type). KeyError for unknown IDs, OSError when the file is gone or not an image."""
        if not COVER_ID.fullmatch(str(identity or "")):
            raise KeyError(identity)
        with self._lock:
            path = self._paths.get(identity)
        if path is None:
            raise KeyError(identity)
        if os.path.getsize(path) > MAX_COVER_BYTES:
            raise OSError("Cover image is too large.")
        with open(path, "rb") as handle:
            data = handle.read(MAX_COVER_BYTES + 1)
        if len(data) > MAX_COVER_BYTES:
            raise OSError("Cover image is too large.")
        if data.startswith(b"\xff\xd8\xff"):
            return data, "image/jpeg"
        if data.startswith(b"\x89PNG\r\n\x1a\n"):
            return data, "image/png"
        if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
            return data, "image/webp"
        raise OSError("Not an image.")


# MARK: - Registry access (winreg-compatible; tests inject a fake)

class StoreScan:
    def __init__(self, store, available, games=None, app_folders=None):
        self.store, self.available, self.games = store, available, games or []
        self.app_folders = app_folders or []  # Installed software that isn't a game (Wallpaper Engine, SteamVR…).


def _windows_registry(registry):
    if registry is None and os.name == "nt":
        import winreg as registry
    return registry


def _open_key(registry, root, path):
    try:
        return registry.OpenKey(root, path)
    except (OSError, TypeError, ValueError):
        return None


def _subkey_names(registry, key):
    names = []
    for index in range(MAX_REGISTRY_KEYS):
        try:
            names.append(registry.EnumKey(key, index))
        except OSError:
            break
    return names


def _key_values(registry, key, fields):
    values = {}
    for field in fields:
        try:
            values[field] = registry.QueryValueEx(key, field)[0]
        except (OSError, TypeError, ValueError):
            pass
    return values


def _registry_value(registry, root, path, name):
    if registry is None:
        return None
    key = _open_key(registry, root, path)
    if key is None:
        return None
    with key:
        return _key_values(registry, key, (name,)).get(name)


def _registry_subkeys(registry, root, path, fields):
    """{subkey name: {field: value}} under one key; empty when the key does not exist."""
    key = _open_key(registry, root, path)
    if key is None:
        return None
    result = {}
    with key:
        for name in _subkey_names(registry, key):
            child = _open_key(registry, key, name)
            if child is None:
                continue
            with child:
                result[name] = _key_values(registry, child, fields)
    return result


def _environment_folder(environ, names, default):
    for name in names:
        if environ.get(name):
            return environ[name]
    return default


# MARK: - Steam

def steam_root(registry=None, environ=os.environ):
    registry = _windows_registry(registry)
    candidates = []
    if registry is not None:
        candidates.append(_registry_value(registry, registry.HKEY_CURRENT_USER, r"Software\Valve\Steam", "SteamPath"))
        candidates.append(_registry_value(registry, registry.HKEY_LOCAL_MACHINE, r"SOFTWARE\WOW6432Node\Valve\Steam", "InstallPath"))
        candidates.append(_registry_value(registry, registry.HKEY_LOCAL_MACHINE, r"SOFTWARE\Valve\Steam", "InstallPath"))
    program_files = _environment_folder(environ, ("PROGRAMFILES(X86)", "ProgramFiles(x86)"), r"C:\Program Files (x86)")
    candidates.append(ntpath.join(program_files, "Steam"))
    for candidate in candidates:
        if isinstance(candidate, str) and candidate and _is_dir(candidate):
            return Path(candidate)
    return None


class SteamSource:
    store = "steam"

    def __init__(self, root=None, root_finder=steam_root):
        self._root = root
        self._root_finder = root_finder

    def _libraries(self, root):
        folders = [root]
        data = read_vdf(root / "steamapps" / "libraryfolders.vdf")
        section = data.get("libraryfolders") or data.get("LibraryFolders") or {}
        for key, value in section.items() if isinstance(section, dict) else []:
            if not str(key).isdigit():
                continue
            path = value.get("path") if isinstance(value, dict) else value
            if isinstance(path, str) and path:
                folder = Path(path)
                if all(_norm_path(folder) != _norm_path(known) for known in folders):
                    folders.append(folder)
        return folders

    def _last_played(self, root):
        """LastPlayed per app from the most recently used account's localconfig.vdf."""
        newest, found = 0, None
        try:
            with os.scandir(root / "userdata") as users:
                for user in users:
                    config = Path(user.path) / "config" / "localconfig.vdf"
                    try:
                        modified = config.stat().st_mtime
                    except OSError:
                        continue
                    if modified > newest:
                        newest, found = modified, config
        except OSError:
            return {}
        if found is None:
            return {}
        node = read_vdf(found)
        for key in ("UserLocalConfigStore", "Software", "Valve", "Steam", "apps"):
            node = node.get(key) if isinstance(node, dict) else None
        if not isinstance(node, dict):
            return {}
        return {str(appid): _int(values.get("LastPlayed")) for appid, values in node.items() if isinstance(values, dict)}

    @staticmethod
    def covers(root, appid):
        """Portrait cover path or None. Handles the old flat and the 2024 per-app layouts."""
        cache = root / "appcache" / "librarycache"
        for name in (f"{appid}_library_600x900.jpg", f"{appid}_library_600x900_2x.jpg"):
            if (cache / name).is_file():
                return cache / name
        folder = cache / str(appid)
        if folder.is_dir():
            found = []
            ranks = {"library_600x900.jpg": 0, "library_600x900_2x.jpg": 1, "library_capsule.jpg": 2}
            try:
                for current, directories, files in os.walk(folder):
                    depth = len(Path(current).relative_to(folder).parts)
                    if depth >= 2:
                        directories[:] = []
                    for name in files:
                        lowered = name.casefold()
                        if lowered in ranks:
                            found.append((ranks[lowered], depth, os.path.join(current, name)))
            except (OSError, ValueError):
                return None
            if found:
                return Path(min(found)[2])
        return None

    def scan(self):
        root = self._root or self._root_finder()
        if root is None or not _is_dir(root):
            return StoreScan(self.store, False)
        root = Path(root)
        last_played = self._last_played(root)
        found, app_folders = [], []
        for library in self._libraries(root):
            steamapps = library / "steamapps"
            try:
                manifests = sorted(steamapps.glob("appmanifest_*.acf"))
            except OSError:
                continue
            for manifest in manifests:
                state = read_vdf(manifest, MAX_MANIFEST_BYTES).get("AppState")
                if not isinstance(state, dict):
                    continue
                appid = str(state.get("appid") or "").strip()
                name = _text(state.get("name"))
                if not appid.isdigit() or not name or appid in STEAM_TOOLS or name.casefold().startswith(STEAM_TOOL_PREFIXES):
                    continue
                installdir = str(state.get("installdir") or "").strip()
                found.append((appid, name, state, steamapps / "common" / installdir if installdir else None))
        # Steam sells software too: what Steam calls an application or a tool is not a game.
        types = orbit_not_games.steam_app_types(root / "appcache" / "appinfo.vdf", [row[0] for row in found])
        games = []
        for appid, name, state, folder in found:
            if types.get(appid) in orbit_not_games.NOT_GAME_TYPES or (
                    folder is not None and folder.name.casefold() in orbit_not_games.KNOWN_STEAM_FOLDERS):
                if folder is not None:
                    app_folders.append(str(folder))
                continue
            flags = _int(state.get("StateFlags")) or 0
            played = _int(state.get("LastPlayed")) or last_played.get(appid)
            games.append(_game(
                "steam", appid, name, steamAppID=appid, sizeBytes=_int(state.get("SizeOnDisk")),
                lastPlayedAt=_iso(played), installDir=str(folder) if folder else None,
                exe=cached_main_executable(folder, name) if folder else None,
                coverPath=self.covers(root, appid), coverURL=STEAM_CDN.format(appid=appid),
                canLaunch=bool(flags & 4), launch={"uri": f"steam://rungameid/{appid}"}))
        return StoreScan(self.store, True, games, app_folders)


# MARK: - Epic Games

class EpicSource:
    store = "epic"

    def __init__(self, data_folder=None, environ=os.environ):
        program_data = _environment_folder(environ, ("PROGRAMDATA", "ProgramData"), r"C:\ProgramData")
        self.folder = Path(data_folder) if data_folder else Path(program_data) / "Epic" / "EpicGamesLauncher" / "Data"

    def _artwork(self):
        """Portrait artwork URLs by catalog item ID, from the launcher's catalog cache."""
        cache = self.folder / "Catalog" / "catcache.bin"
        try:
            if cache.stat().st_size > MAX_CATALOG_BYTES:
                return {}
            items = json.loads(b64decode(cache.read_bytes()))
        except (OSError, ValueError):
            return {}
        result = {}
        for item in items if isinstance(items, list) else []:
            if not isinstance(item, dict) or not isinstance(item.get("id"), str):
                continue
            images = {image.get("type"): image.get("url") for image in item.get("keyImages") or [] if isinstance(image, dict)}
            url = images.get("DieselGameBoxTall") or images.get("OfferImageTall")
            if isinstance(url, str) and re.match(r"^https://[a-z0-9.-]+\.(epicgames|unrealengine)\.com/", url):
                result[item["id"]] = url
        return result

    def scan(self):
        manifests = self.folder / "Manifests"
        if not _is_dir(manifests):
            return StoreScan(self.store, False)
        artwork = self._artwork()
        games = []
        for path in sorted(manifests.glob("*.item")):
            try:
                if path.stat().st_size > MAX_MANIFEST_BYTES:
                    continue
                item = json.loads(path.read_text(encoding="utf-8-sig"))
            except (OSError, ValueError):
                continue
            if not isinstance(item, dict) or item.get("bIsIncompleteInstall"):
                continue
            app, namespace, catalog = item.get("AppName"), item.get("CatalogNamespace"), item.get("CatalogItemId")
            title = _text(item.get("DisplayName"))
            if not title or not all(isinstance(value, str) and value for value in (app, namespace, catalog)):
                continue
            main = item.get("MainGameAppName")
            if isinstance(main, str) and main and main != app:
                continue  # DLC
            categories = item.get("AppCategories")
            if isinstance(categories, list) and categories and "games" not in categories:
                continue  # Engines and other tools.
            if not re.fullmatch(r"[A-Za-z0-9._-]{1,128}", app):
                continue
            install = item.get("InstallLocation") if isinstance(item.get("InstallLocation"), str) else None
            launch = item.get("LaunchExecutable") if isinstance(item.get("LaunchExecutable"), str) else None
            exe = str(Path(install) / launch) if install and launch else None
            games.append(_game(
                "epic", app, title, sizeBytes=_int(item.get("InstallSize")), installDir=install, exe=exe,
                coverURL=artwork.get(catalog), canLaunch=True, epicAppName=app,
                launch={"uri": EPIC_URI.format(namespace=quote(namespace, safe=""), item=quote(catalog, safe=""), app=app)}))
        return StoreScan(self.store, True, games)


# MARK: - GOG

class GogSource:
    store = "gog"
    KEY = r"SOFTWARE\WOW6432Node\GOG.com\Games"

    def __init__(self, registry=None):
        self.registry = _windows_registry(registry)

    def scan(self):
        registry = self.registry
        if registry is None:
            return StoreScan(self.store, False)
        entries = _registry_subkeys(registry, registry.HKEY_LOCAL_MACHINE, self.KEY,
                                    ("gameName", "gameID", "exe", "launchParam", "path", "workingDir", "dependsOn"))
        if entries is None:
            return StoreScan(self.store, False)
        games = []
        for name, values in entries.items():
            game_id = str(values.get("gameID") or name).strip()
            title, exe = _text(values.get("gameName")), values.get("exe")
            if values.get("dependsOn") or not re.fullmatch(r"[0-9]{1,20}", game_id) or not title:
                continue
            exe = exe if isinstance(exe, str) and exe else None
            folder = values.get("path") if isinstance(values.get("path"), str) else None
            working = values.get("workingDir") if isinstance(values.get("workingDir"), str) else None
            arguments = values.get("launchParam") if isinstance(values.get("launchParam"), str) else ""
            games.append(_game(
                "gog", game_id, title, installDir=folder, exe=exe, canLaunch=bool(exe),
                launch={"exe": exe, "arguments": arguments.strip(), "workingDir": working or folder}))
        return StoreScan(self.store, True, games)


# MARK: - Xbox / Microsoft Store

def publisher_id(publisher):
    """The 13-character publisher ID in package family names (CN=Microsoft Corporation, … -> 8wekyb3d8bbwe):
    the first 8 bytes of SHA-256 over the UTF-16LE publisher, in Crockford base32."""
    digest = hashlib.sha256(publisher.encode("utf-16-le")).digest()[:8]
    bits = int.from_bytes(digest, "big") << 1
    alphabet = "0123456789abcdefghjkmnpqrstvwxyz"
    return "".join(alphabet[(bits >> (60 - 5 * index)) & 31] for index in range(13))


def parse_gaming_root(data):
    """Folders named by a drive's .GamingRoot ("RGBX", a count, then UTF-16 paths), relative to that drive."""
    if not isinstance(data, (bytes, bytearray)) or len(data) < 8 or data[:4] != b"RGBX":
        return []
    try:
        text = bytes(data[8:]).decode("utf-16-le", errors="ignore")
    except (UnicodeDecodeError, ValueError):
        return []
    folders = []
    for part in text.split("\0"):
        part = part.strip().replace("/", "\\")
        if len(part) >= 2 and part[1] == ":":
            part = part[2:]
        part = part.strip("\\")
        if part and len(part) < 260 and ".." not in part.split("\\") and part not in folders:
            folders.append(part)
    return folders


def fixed_drives():
    """Fixed local drives ("C:\\", "D:\\"); none outside Windows."""
    if os.name != "nt":
        return []
    try:
        import ctypes
        kernel = ctypes.windll.kernel32
        mask = kernel.GetLogicalDrives()
        drives = []
        for index in range(26):
            if mask & (1 << index):
                drive = f"{chr(65 + index)}:\\"
                if kernel.GetDriveTypeW(drive) == 3:  # DRIVE_FIXED
                    drives.append(drive)
        return drives
    except (AttributeError, OSError):
        return []


def read_game_config(folder):
    """What a MicrosoftGame.config says about a game, or None. `folder` holds the config."""
    root = _read_xml(Path(folder) / "MicrosoftGame.config")
    if root is None or _local(root.tag) != "game":
        return None
    identity = _child(root, "identity")
    name, publisher = _attribute(identity, "Name"), _attribute(identity, "Publisher")
    if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z0-9.-]{3,50}", name) or not isinstance(publisher, str) or not publisher:
        return None
    visuals = _child(root, "shellvisuals")
    executable = next((item for item in _children(_child(root, "executablelist"), "executable")
                       if _attribute(item, "Id") or _attribute(item, "Name")), None)
    app_id = _attribute(executable, "Id")
    if not app_id:
        manifest = _read_xml(Path(folder) / "appxmanifest.xml")
        application = next(iter(_children(_child(manifest, "applications"), "application")), None)
        app_id = _attribute(application, "Id")
    logos = [_attribute(visuals, name) for name in ("Square480x480Logo", "Square150x150Logo", "StoreLogo")]
    return {"name": name, "publisher": publisher, "displayName": _attribute(visuals, "DefaultDisplayName"),
            "appID": app_id if isinstance(app_id, str) else None, "exeName": _attribute(executable, "Name"),
            "logos": [logo for logo in logos if isinstance(logo, str) and logo]}


def _visible_name(value):
    text = _text(value)
    if not text or text.startswith(("@", "ms-resource:")):
        return None
    return text


class XboxSource:
    store = "xbox"
    REPOSITORY = r"Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages"

    def __init__(self, drives=None, registry=None, file_reader=None):
        self._drives = drives
        self.registry = _windows_registry(registry)
        self._read = file_reader or (lambda path: _read_bytes(path, 64 * 1024))

    def _install_folders(self):
        """(drive folder holding games, game folder name fallback) pairs from every .GamingRoot."""
        drives = self._drives if self._drives is not None else fixed_drives()
        roots = []
        for drive in drives:
            names = parse_gaming_root(self._read(os.path.join(drive, ".GamingRoot"))) or []
            for name in names + ["XboxGames"]:
                folder = Path(drive).joinpath(*name.split("\\"))
                if all(_norm_path(folder) != _norm_path(known) for known in roots) and _is_dir(folder):
                    roots.append(folder)
        return roots

    def _game(self, folder, fallback_title):
        """A game whose MicrosoftGame.config is in `folder` (its Content folder), or None."""
        config = read_game_config(folder)
        if config is None:
            return None
        family = f"{config['name']}_{publisher_id(config['publisher'])}"
        title = _visible_name(config["displayName"]) or _visible_name(fallback_title) or config["name"]
        aumid = f"{family}!{config['appID']}" if config["appID"] else None
        if aumid and not AUMID.fullmatch(aumid):
            aumid = None
        exe = None
        if isinstance(config["exeName"], str) and config["exeName"]:
            candidate = Path(folder) / config["exeName"].replace("\\", os.sep)
            exe = str(candidate) if _is_file(candidate) else None
        cover = next((Path(folder) / logo.replace("\\", os.sep) for logo in config["logos"]
                      if _is_file(Path(folder) / logo.replace("\\", os.sep))), None)
        return _game("xbox", family, title, installDir=str(folder), exe=exe, coverPath=cover,
                     canLaunch=bool(aumid), launch={"aumid": aumid} if aumid else {})

    def scan(self):
        games, seen, found_anything = [], set(), False
        for root in self._install_folders():
            found_anything = True
            try:
                children = sorted(os.scandir(root), key=lambda entry: entry.name.casefold())
            except OSError:
                continue
            for entry in children[:MAX_GAMES_PER_SOURCE]:
                try:
                    if not entry.is_dir(follow_symlinks=False):
                        continue
                except OSError:
                    continue
                for folder in (Path(entry.path) / "Content", Path(entry.path)):
                    game = self._game(folder, entry.name) if _is_file(folder / "MicrosoftGame.config") else None
                    if game and game["id"] not in seen:
                        seen.add(game["id"])
                        games.append(game)
                        break
        registry = self.registry
        packages = None
        if registry is not None:
            packages = _registry_subkeys(registry, registry.HKEY_CURRENT_USER, self.REPOSITORY,
                                         ("PackageRootFolder", "DisplayName"))
        for full_name, values in (packages or {}).items():
            folder = values.get("PackageRootFolder")
            if not isinstance(folder, str) or not folder or not _is_file(Path(folder) / "MicrosoftGame.config"):
                continue
            game = self._game(Path(folder), values.get("DisplayName"))
            if game and game["id"] not in seen:
                seen.add(game["id"])
                games.append(game)
        return StoreScan(self.store, found_anything or packages is not None, games)


# MARK: - EA app / Origin

def ea_offer_id(stem):
    """Offer ID from a .mfst file name: files cannot hold ':', so OFB-EAST52017 means OFB-EAST:52017."""
    stem = str(stem or "").strip()
    if not stem.startswith("Origin"):
        match = re.fullmatch(r"([A-Za-z][A-Za-z-]*?)(\d+)", stem)
        if match:
            stem = f"{match.group(1)}:{match.group(2)}"
    return stem if re.fullmatch(r"[A-Za-z0-9._:-]{3,100}", stem) else None


def read_ea_installer_data(folder):
    """(title, executable path or None, first content ID or None) from __Installer\\installerdata.xml, or None."""
    root = _read_xml(Path(folder) / "__Installer" / "installerdata.xml")
    if root is None:
        return None
    titles = {}
    for element in root.iter():
        if _local(element.tag) == "gametitle" and _text(element.text):
            titles.setdefault((_attribute(element, "locale") or "").casefold(), _text(element.text))
    title = titles.get("en_us") or titles.get("en_gb") or next(iter(titles.values()), None)
    content = next((_text(element.text) for element in root.iter() if _local(element.tag) == "contentid" and _text(element.text)), None)
    exe = None
    for element in root.iter():
        if _local(element.tag) == "filepath" and isinstance(element.text, str) and "]" in element.text:
            relative = element.text.rsplit("]", 1)[1].strip().replace("\\", os.sep)
            if relative.casefold().endswith(".exe") and ".." not in Path(relative).parts and _is_file(Path(folder) / relative):
                exe = str(Path(folder) / relative)
                break
    return title, exe, content


class EaSource:
    store = "ea"
    REGISTRY_KEYS = (r"SOFTWARE\WOW6432Node\EA Games", r"SOFTWARE\EA Games",
                     r"SOFTWARE\WOW6432Node\Electronic Arts", r"SOFTWARE\WOW6432Node\Origin Games")

    def __init__(self, content_folder=None, registry=None, environ=os.environ):
        program_data = _environment_folder(environ, ("PROGRAMDATA", "ProgramData"), r"C:\ProgramData")
        self.content = Path(content_folder) if content_folder else Path(program_data) / "Origin" / "LocalContent"
        self.registry = _windows_registry(registry)

    def _offers(self):
        """[(offer ID, install folder)] from the offer manifests."""
        offers = []
        try:
            files = sorted(self.content.glob("*/*.mfst")) + sorted(self.content.glob("*.mfst"))
        except OSError:
            return offers
        for path in files[:MAX_GAMES_PER_SOURCE]:
            data = _read_bytes(path, MAX_MANIFEST_BYTES)
            if data is None:
                continue
            fields = parse_qs(data.decode("utf-8", errors="replace").strip().lstrip("?"), keep_blank_values=False)
            offer = ea_offer_id((fields.get("id") or [None])[0] or path.stem)
            folder = (fields.get("dipinstallpath") or [None])[0]
            if offer and folder:
                offers.append((offer, folder.strip()))
        return offers

    def _registry_folders(self):
        """(install folders from the EA Games registry keys, whether any of those keys exists)."""
        registry = self.registry
        folders, found = [], False
        if registry is None:
            return folders, found
        for path in self.REGISTRY_KEYS:
            entries = _registry_subkeys(registry, registry.HKEY_LOCAL_MACHINE, path, ("Install Dir", "InstallDir"))
            found = found or entries is not None
            for values in (entries or {}).values():
                folder = values.get("Install Dir") or values.get("InstallDir")
                if isinstance(folder, str) and folder.strip():
                    folders.append(folder.strip())
        return folders, found

    def scan(self):
        registry_folders, registry_found = self._registry_folders()
        available = _is_dir(self.content) or registry_found
        games, seen_folders, seen_ids = [], set(), set()
        candidates = self._offers() + [(None, folder) for folder in registry_folders]
        for offer, folder in candidates:
            key = _norm_path(folder)
            if not key or key in seen_folders or not _is_dir(folder):
                continue
            data = read_ea_installer_data(folder)
            if data is None:
                continue  # Not an EA install (or no longer installed).
            seen_folders.add(key)
            title, exe, content = data
            title = title or _text(Path(folder.rstrip("\\/")).name)
            identity = offer or (content if content and re.fullmatch(r"[A-Za-z0-9._:-]{1,100}", content) else None) \
                or hashlib.sha256(key.encode("utf-8", "surrogatepass")).hexdigest()[:16]
            if not title or identity in seen_ids:
                continue
            seen_ids.add(identity)
            games.append(_game("ea", identity, title, installDir=folder, exe=exe or cached_main_executable(folder, title),
                               canLaunch=bool(offer), launch={"uri": EA_URI.format(offer=quote(offer, safe=""))} if offer else {}))
        return StoreScan(self.store, available, games)


# MARK: - Ubisoft Connect

class UbisoftSource:
    store = "ubisoft"
    KEY = r"SOFTWARE\WOW6432Node\Ubisoft\Launcher\Installs"

    def __init__(self, registry=None):
        self.registry = _windows_registry(registry)

    def _uninstall_info(self, game_id):
        registry = self.registry
        for path in UNINSTALL_KEYS:
            values = None
            key = _open_key(registry, registry.HKEY_LOCAL_MACHINE, f"{path}\\Uplay Install {game_id}")
            if key is not None:
                with key:
                    values = _key_values(registry, key, ("DisplayName", "EstimatedSize"))
            if values:
                return values
        return {}

    def scan(self):
        registry = self.registry
        if registry is None:
            return StoreScan(self.store, False)
        installs = _registry_subkeys(registry, registry.HKEY_LOCAL_MACHINE, self.KEY, ("InstallDir",))
        if installs is None:
            return StoreScan(self.store, False)
        games = []
        for game_id, values in installs.items():
            folder = values.get("InstallDir")
            if not re.fullmatch(r"[0-9]{1,10}", str(game_id)) or not isinstance(folder, str) or not _is_dir(folder.strip()):
                continue
            folder = folder.strip()
            info = self._uninstall_info(game_id)
            title = _visible_name(info.get("DisplayName")) or _text(Path(folder.rstrip("\\/")).name)
            if not title:
                continue
            size_kb = _int(info.get("EstimatedSize"))
            games.append(_game("ubisoft", game_id, title, installDir=folder, sizeBytes=size_kb * 1024 if size_kb else None,
                               exe=cached_main_executable(folder, title), canLaunch=True,
                               launch={"uri": UBISOFT_URI.format(id=game_id)}))
        return StoreScan(self.store, True, games)


# MARK: - Battle.net

def _varint(data, index):
    result = shift = 0
    while True:
        if index >= len(data) or shift > 63:
            raise ValueError("Truncated varint")
        byte = data[index]
        index += 1
        result |= (byte & 0x7F) << shift
        if not byte & 0x80:
            return result, index
        shift += 7


def protobuf_fields(data):
    """[(field number, value)] of one protobuf message: ints for varints, bytes for
    length-delimited fields. ValueError on malformed data."""
    fields, index = [], 0
    while index < len(data):
        key, index = _varint(data, index)
        number, wire = key >> 3, key & 7
        if wire == 0:
            value, index = _varint(data, index)
        elif wire == 1:
            value, index = data[index:index + 8], index + 8
        elif wire == 2:
            length, index = _varint(data, index)
            if index + length > len(data):
                raise ValueError("Truncated field")
            value, index = data[index:index + length], index + length
        elif wire == 5:
            value, index = data[index:index + 4], index + 4
        else:
            raise ValueError("Unsupported wire type")
        if index > len(data) or number == 0:
            raise ValueError("Malformed message")
        fields.append((number, value))
    return fields


def _first(fields, number, kind):
    return next((value for field, value in fields if field == number and isinstance(value, kind)), None)


def parse_battlenet_products(data):
    """[{uid, productCode, installPath, installed}] from product.db (Database.product_install = 1:
    uid = 1, product_code = 2, settings = 3 { install_path = 1 }, cached_product_state = 4
    { base_product_state = 1 { installed = 1 } }). Unreadable entries are skipped."""
    products = []
    try:
        top = protobuf_fields(data)
    except ValueError:
        return products
    for number, value in top:
        if number != 1 or not isinstance(value, bytes):
            continue
        try:
            fields = protobuf_fields(value)
            uid = (_first(fields, 1, bytes) or b"").decode("utf-8")
            code = (_first(fields, 2, bytes) or b"").decode("utf-8")
            settings = protobuf_fields(_first(fields, 3, bytes) or b"")
            path = (_first(settings, 1, bytes) or b"").decode("utf-8")
            installed = None
            state = _first(fields, 4, bytes)
            if state is not None:
                base = _first(protobuf_fields(state), 1, bytes)
                if base is not None:
                    flag = _first(protobuf_fields(base), 1, int)
                    installed = None if flag is None else bool(flag)
        except (ValueError, UnicodeDecodeError):
            continue
        products.append({"uid": uid, "productCode": code, "installPath": path, "installed": installed})
    return products


class BattleNetSource:
    store = "battlenet"

    def __init__(self, product_db=None, registry=None, environ=os.environ):
        program_data = _environment_folder(environ, ("PROGRAMDATA", "ProgramData"), r"C:\ProgramData")
        self.product_db = Path(product_db) if product_db else Path(program_data) / "Battle.net" / "Agent" / "product.db"
        self.registry = _windows_registry(registry)

    def _uninstall_titles(self):
        """{normalized install folder: DisplayName} for Battle.net's own uninstall entries."""
        registry = self.registry
        titles = {}
        if registry is None:
            return titles
        for path in UNINSTALL_KEYS:
            entries = _registry_subkeys(registry, registry.HKEY_LOCAL_MACHINE, path,
                                        ("DisplayName", "InstallLocation", "UninstallString"))
            for values in (entries or {}).values():
                command = values.get("UninstallString")
                if isinstance(command, str) and "battle.net" in command.casefold() and "--uid=" in command.casefold():
                    name, folder = _visible_name(values.get("DisplayName")), values.get("InstallLocation")
                    if name and isinstance(folder, str) and folder:
                        titles[_norm_path(folder)] = name
        return titles

    def scan(self):
        data = _read_bytes(self.product_db, MAX_PRODUCT_DB_BYTES)
        if data is None:
            return StoreScan(self.store, False)
        titles = None
        games, seen = [], set()
        for product in parse_battlenet_products(data):
            uid, code, folder = product["uid"], product["productCode"].casefold(), product["installPath"].strip()
            if (not re.fullmatch(r"[A-Za-z0-9._-]{1,64}", uid) or uid.casefold() in BATTLENET_SKIP
                    or code in BATTLENET_SKIP or product["installed"] is False or not _is_dir(folder) or uid in seen):
                continue
            seen.add(uid)
            known = BATTLENET_PRODUCTS.get(code) or BATTLENET_PRODUCTS.get(uid.casefold())
            if known is None and titles is None:
                titles = self._uninstall_titles()
            title = known[0] if known else ((titles or {}).get(_norm_path(folder)) or _text(Path(folder.rstrip("\\/")).name))
            if not title:
                continue
            games.append(_game("battlenet", uid, title, installDir=folder, exe=cached_main_executable(folder, title),
                               canLaunch=bool(known), launch={"uri": BATTLENET_URI.format(code=known[1])} if known else {}))
        return StoreScan(self.store, True, games)


# MARK: - Sunshine

def sunshine_game_id(name):
    """A stable ID for a Sunshine app: apps have no ID of their own and their order can change."""
    return hashlib.sha256(str(name).casefold().encode("utf-8", "surrogatepass")).hexdigest()[:16]


def sunshine_games(entries, matched_names):
    games, seen = [], set()
    for entry in entries:
        name = _text(entry.get("name"))
        if not name or name in matched_names:
            continue
        identity = sunshine_game_id(name)
        if identity in seen:
            continue
        seen.add(identity)
        image = entry.get("image-path")
        cover = image if isinstance(image, str) and (os.path.isabs(image) or ntpath.isabs(image)) and _is_file(image) else None
        games.append(_game("sunshine", identity, name, coverPath=cover, sunshineApp=name,
                           canLaunch=sunshine_command(entry) is not None, launch={"sunshine": dict(entry)}))
    return games


# MARK: - Launching

class Launcher:
    """Starts games the way their store does. Windows only; tests use a fake."""

    def open_uri(self, uri):
        if not isinstance(uri, str) or not uri.casefold().startswith(LAUNCH_URI_SCHEMES):
            raise PermissionError("Only store launch links are opened.")
        if os.name != "nt":
            raise OSError("Launching games requires Windows.")
        os.startfile(uri)  # noqa: S606 - a store URI built from local manifests, never from the client

    def open_app(self, aumid):
        if not isinstance(aumid, str) or not AUMID.fullmatch(aumid):
            raise PermissionError("Not a packaged app ID.")
        if os.name != "nt":
            raise OSError("Launching games requires Windows.")
        explorer = ntpath.join(os.environ.get("SystemRoot") or r"C:\Windows", "explorer.exe")
        subprocess.Popen([explorer, f"shell:AppsFolder\\{aumid}"], close_fds=True)

    def start(self, exe, arguments, working_dir):
        if os.name != "nt":
            raise OSError("Launching games requires Windows.")
        command = subprocess.list2cmdline([exe]) + (f" {arguments}" if arguments else "")
        subprocess.Popen(command, cwd=working_dir if working_dir and os.path.isdir(working_dir) else None,
                         close_fds=True, creationflags=0x00000008)  # DETACHED_PROCESS


def default_sources():
    return [SteamSource(), EpicSource(), GogSource(), XboxSource(), EaSource(), UbisoftSource(), BattleNetSource()]


# MARK: - The library

class GameLibrary:
    def __init__(self, sources=None, icons=None, covers=None, sunshine_entries=None, launcher=None,
                 sunshine_launcher=None, clock=time.time, ttl=SCAN_TTL_SECONDS):
        self.sources = sources if sources is not None else default_sources()
        if icons is None:
            from orbit_icons import ICONS
            icons = ICONS
        self.icons = icons
        self.covers = covers or CoverRegistry()
        self.sunshine_entries = sunshine_entries
        self.sunshine_launcher = sunshine_launcher
        self.launcher = launcher or Launcher()
        self.clock = clock
        self.ttl = ttl
        self._lock = threading.Lock()
        self._scan_lock = threading.Lock()
        self._games = []
        self._stores = []
        self._scanned_at = None

    def scan(self, force=False):
        with self._scan_lock:
            with self._lock:
                fresh = self._scanned_at is not None and self.clock() - self._scanned_at < self.ttl
            if fresh and not force:
                return
            if force:
                clear_executable_cache()
            stores, games, ids, app_folders = [], [], set(), []
            try:
                sunshine = [entry for entry in (self.sunshine_entries() if self.sunshine_entries else []) if isinstance(entry, dict)]
                sunshine_ok = self.sunshine_entries is not None
            except Exception:
                sunshine, sunshine_ok = [], False
            matched = set()
            for source in self.sources:
                try:
                    result = source.scan()
                except Exception:
                    result = StoreScan(getattr(source, "store", "unknown"), False)
                app_folders.extend(result.app_folders)
                count = 0
                for game in result.games[:MAX_GAMES_PER_SOURCE]:
                    if not GAME_ID.fullmatch(game.get("id") or "") or game["id"] in ids or not game.get("title"):
                        continue
                    ids.add(game["id"])
                    game["sunshineApp"] = sunshine_match(game, sunshine)
                    if game["sunshineApp"]:
                        matched.add(game["sunshineApp"])
                    games.append(game)
                    count += 1
                stores.append({"source": result.store, "available": bool(result.available), "count": count})
            if self.sunshine_entries is not None:
                extra = [game for game in sunshine_games(sunshine, matched) if game["id"] not in ids]
                games.extend(extra)
                stores.append({"source": "sunshine", "available": sunshine_ok and bool(sunshine), "count": len(extra)})
            for game in games:
                game["coverID"] = self.covers.register(game.get("coverPath")) if game.get("coverPath") else None
                game["iconID"] = self.icons.register(game["exe"]) if game.get("exe") else None
            orbit_not_games.set_app_folders(app_folders)
            with self._lock:
                self._games, self._stores, self._scanned_at = games, stores, self.clock()

    def snapshot(self, running_executables=()):
        self.scan()
        running = [_norm_path(path) for path in running_executables if path]
        with self._lock:
            games, stores, scanned = list(self._games), list(self._stores), self._scanned_at
        rows = []
        for game in games:
            install = _norm_path(game.get("installDir"))
            is_running = bool(install) and any(path.startswith(install + "/") for path in running)
            rows.append({"id": game["id"], "source": game["source"], "title": game["title"],
                         "sizeBytes": game.get("sizeBytes"), "lastPlayedAt": game.get("lastPlayedAt"),
                         "isRunning": is_running, "coverID": game.get("coverID"), "coverURL": game.get("coverURL"),
                         "iconID": game.get("iconID"), "sunshineApp": game.get("sunshineApp"),
                         "canLaunch": bool(game.get("canLaunch"))})

        def played(row):
            try:
                return datetime.fromisoformat(row["lastPlayedAt"].replace("Z", "+00:00")).timestamp()
            except (AttributeError, ValueError):
                return 0

        rows.sort(key=lambda row: (not row["isRunning"], -played(row), row["title"].casefold()))
        return {"scannedAt": _iso(scanned), "sources": stores, "games": rows}

    def find(self, game_id):
        self.scan()
        with self._lock:
            for game in self._games:
                if game["id"] == game_id:
                    return dict(game)
        raise KeyError(game_id)

    def match_executable(self, executable):
        """The library game whose install folder holds this running executable."""
        path = _norm_path(executable)
        if not path:
            return None
        with self._lock:
            best = None
            for game in self._games:
                install = _norm_path(game.get("installDir"))
                if install and path.startswith(install + "/") and (best is None or len(install) > len(_norm_path(best.get("installDir")))):
                    best = game
            return dict(best) if best else None

    def install_roots(self):
        with self._lock:
            return [_norm_path(game.get("installDir")) + "/" for game in self._games if game.get("installDir")]

    def launch(self, game_id):
        """Starts a game from the current scan. KeyError: unknown; PermissionError: cannot be
        started from Orbit; OSError: Windows refused."""
        game = self.find(game_id)
        if not game.get("canLaunch"):
            if game["source"] in ("ea", "battlenet", "xbox"):
                raise PermissionError(f"Open {game['title']} from its launcher on the PC; Orbit cannot start it directly.")
            if game["source"] == "sunshine":
                raise PermissionError("This Sunshine app has no launch command. Open it in Moonlight.")
            raise PermissionError("This game is not fully installed. Finish the download in its store first.")
        launch = game["launch"]
        if launch.get("uri"):
            self.launcher.open_uri(launch["uri"])
        elif launch.get("aumid"):
            self.launcher.open_app(launch["aumid"])
        elif launch.get("sunshine") is not None:
            if self.sunshine_launcher is None:
                raise OSError("Sunshine apps cannot be started here.")
            self.sunshine_launcher(launch["sunshine"])
        elif launch.get("exe"):
            self.launcher.start(launch["exe"], launch.get("arguments"), launch.get("workingDir"))
        else:
            raise PermissionError("This game cannot be started from Orbit.")
        return game


# MARK: - HTTP routes

def create_library_router(verify_token, require_https, library, running_executables,
                          require_windows=lambda: None, desktop_available=lambda: True):
    """`library` and the other callables are looked up on every request, so tests can replace them."""
    from fastapi import APIRouter, Depends, HTTPException, Path as PathParameter, Response
    from pydantic import BaseModel, Field

    class LaunchBody(BaseModel):
        id: str = Field(max_length=200)

    router = APIRouter(prefix="/api/library", dependencies=[Depends(verify_token), Depends(require_https)])

    @router.get("")
    def get_library():
        """Installed games from every launcher. Covers by opaque ID; never paths."""
        return library().snapshot(running_executables())

    @router.post("/rescan")
    def rescan_library():
        current = library()
        current.scan(force=True)
        return current.snapshot(running_executables())

    @router.get("/cover/{cover_id}")
    def get_cover(cover_id: str = PathParameter(..., pattern=COVER_ID.pattern)):
        try:
            data, media_type = library().covers.read(cover_id)
        except (KeyError, OSError) as error:
            raise HTTPException(status_code=404, detail="This cover is not available. Refresh the library.") from error
        return Response(content=data, media_type=media_type,
                        headers={"Cache-Control": "private, max-age=86400", "X-Content-Type-Options": "nosniff"})

    @router.post("/launch", status_code=202)
    def launch_game(body: LaunchBody):
        """Starts a game through its store: a launcher URI, a packaged app's AUMID, GOG's exe or a Sunshine app."""
        if not GAME_ID.fullmatch(body.id):
            raise HTTPException(status_code=422, detail="Unknown game ID format.")
        require_windows()
        if not desktop_available():
            raise HTTPException(status_code=409, detail="Sign in to Windows on the PC first. Games start on the signed-in desktop.")
        try:
            game = library().launch(body.id)
        except KeyError as error:
            raise HTTPException(status_code=404, detail="This game is not in the PC's library. Refresh the library.") from error
        except PermissionError as error:
            raise HTTPException(status_code=409, detail=str(error)) from error
        except OSError as error:
            raise HTTPException(status_code=503, detail="Windows could not start this game.") from error
        return {"status": "launch_requested", "id": game["id"], "title": game["title"]}

    return router
