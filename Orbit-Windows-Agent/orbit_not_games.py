"""Programs that live next to games but aren't games: Wallpaper Engine, SteamVR, OBS from Steam and so on.

Steam installs its software into the same `steamapps/common` folder as its games, and RTSS reports
frames for anything that draws with Direct3D. Without this list Wallpaper Engine, which renders all
day behind the desktop, was named as the running game whenever no real game ran.

Three independent signals, any of them is enough:

* a known executable name (`is_known_app("wallpaper64.exe")`),
* a known Steam folder (`.../steamapps/common/wallpaper_engine/...`),
* the folder of an app Steam itself calls Application, Tool, Config, Music, Video or Driver in its local
  `appcache/appinfo.vdf` (`steam_app_types`, set by the library scan through `set_app_folders`).

`ORBIT_NOT_GAME_PROCESSES` (exe names separated by `;`) adds more; `ORBIT_GAME_PROCESSES` always wins,
so a program somebody asked to be treated as a game stays one. Nothing here writes anything.
"""
import os
import re
import struct
import threading

# Exact executable names. Generic names (ui32.exe, launcher.exe) are left to the folder checks.
KNOWN_EXECUTABLES = frozenset({
    "wallpaper32.exe", "wallpaper64.exe", "wallpaperservice32.exe", "wallpaperservice32_c.exe", "webwallpaper32.exe",
    "webwallpaper64.exe", "applicationwallpaperinject32.exe", "applicationwallpaperinject64.exe",
    "wallpaperengine.exe", "wallpaper_engine.exe",
    "losslessscaling.exe", "soundpad.exe", "displayfusion.exe", "borderlessgaming.exe", "rainmeter.exe", "lively.exe",
    "livelywpf.exe", "vrserver.exe", "vrmonitor.exe", "vrcompositor.exe", "vrdashboard.exe", "steamwebhelper.exe",
    "obs64.exe", "obs32.exe", "blender.exe", "aseprite.exe", "krita.exe", "fpsmonitor.exe", "crosshairx.exe",
    "msiafterburner.exe", "rtss.exe", "hwinfo64.exe", "hwinfo32.exe",
})
# Steam's `installdir` names, lowercase.
KNOWN_STEAM_FOLDERS = frozenset({
    "wallpaper_engine", "lossless scaling", "soundpad", "displayfusion", "borderless gaming", "steamvr", "obs studio",
    "blender", "aseprite", "krita", "fps monitor", "crosshairx", "steamworks shared", "fpsvr", "ovr_advancedsettings",
    "ovr toolkit", "xsoverlay", "virtual desktop", "vtube studio", "steamvrperformancetest",
})
# `common/type` values of appinfo.vdf that never name a game. Demo, Beta, Mod and unknown stay games.
NOT_GAME_TYPES = frozenset({"application", "tool", "config", "music", "video", "driver", "media", "series", "guide"})

_STEAM_FOLDER = re.compile(r"/steamapps/common/([^/]+)/")
_LOCK = threading.Lock()
_APP_FOLDERS = ()


def exe_name(value):
    return str(value or "").replace("\\", "/").rsplit("/", 1)[-1].strip().lower()


def _normal(path):
    return str(path or "").replace("\\", "/").strip().lower()


def set_app_folders(folders):
    """The install folders of Steam software found by the last library scan (replaces the previous ones)."""
    global _APP_FOLDERS
    cleaned = []
    for folder in folders:
        text = _normal(folder).rstrip("/")
        if len(text) > 3:  # Never a whole drive.
            cleaned.append(text + "/")
    with _LOCK:
        _APP_FOLDERS = tuple(cleaned)


def app_folders():
    with _LOCK:
        return _APP_FOLDERS


def _configured():
    return {exe_name(name) for name in os.getenv("ORBIT_NOT_GAME_PROCESSES", "").split(";") if name.strip()}


def is_known_app(name, path=None):
    """True when this executable (name, and its full path when known) is software rather than a game."""
    name = exe_name(name)
    if name and (name in KNOWN_EXECUTABLES or name in _configured()):
        return True
    path = _normal(path)
    if not path:
        return False
    folder = _STEAM_FOLDER.search(path)
    if folder and folder[1] in KNOWN_STEAM_FOLDERS:
        return True
    return path.startswith(app_folders()) if app_folders() else False


def history_filter(column="game"):
    """SQL condition that keeps known software out of play time recorded before this list existed.
    The ledger's keys are exe names without `.exe`; the names here are constants, so nothing is escaped."""
    keys = ", ".join(f"'{name.removesuffix('.exe')}'" for name in sorted(KNOWN_EXECUTABLES))
    return f"{column} NOT IN ({keys})"


# MARK: - Steam's own classification

_MAGIC_V27, _MAGIC_V28, _MAGIC_V29 = 0x07564427, 0x07564428, 0x07564429
_MAX_APP_BYTES = 8 * 1024 * 1024
_MAX_APPS = 200_000
_TYPE_MAP, _TYPE_STRING, _TYPE_INT32, _TYPE_FLOAT, _TYPE_POINTER = 0, 1, 2, 3, 4
_TYPE_WIDE, _TYPE_COLOR, _TYPE_UINT64, _TYPE_END, _TYPE_INT64, _TYPE_ALT_END = 5, 6, 7, 8, 10, 11
_FIXED = {_TYPE_INT32: 4, _TYPE_FLOAT: 4, _TYPE_POINTER: 4, _TYPE_COLOR: 4, _TYPE_UINT64: 8, _TYPE_INT64: 8}


def steam_app_types(path, app_ids):
    """`{"431960": "application"}` for the given app IDs, from Steam's local appinfo.vdf.

    The file can be hundreds of megabytes: every other app is skipped by its size field. A missing file, a newer
    format or a damaged record leaves those apps out; the caller then keeps treating them as games."""
    wanted = {int(app) for app in app_ids if str(app).isdigit()}
    found = {}
    if not wanted:
        return found
    try:
        with open(path, "rb") as stream:
            magic, _universe = struct.unpack("<II", stream.read(8))
            if magic not in (_MAGIC_V27, _MAGIC_V28, _MAGIC_V29):
                return found
            keys = _key_table(stream) if magic == _MAGIC_V29 else None
            # infoState, lastUpdated, picsToken, SHA-1, changeNumber (+ the binary VDF's SHA-1 since v28)
            head = 4 + 4 + 8 + 20 + 4 + (0 if magic == _MAGIC_V27 else 20)
            for _ in range(_MAX_APPS):
                record = stream.read(8)
                if len(record) < 8:
                    break
                app, size = struct.unpack("<II", record)
                if app == 0:
                    break
                if app not in wanted or not head < size <= _MAX_APP_BYTES:
                    stream.seek(size, os.SEEK_CUR)
                    continue
                body = stream.read(size)
                try:
                    kind = _common_type(body[head:], keys)
                except (ValueError, IndexError, struct.error):
                    kind = None
                if kind:
                    found[str(app)] = kind
                if len(found) == len(wanted):
                    break
    except (OSError, ValueError, struct.error):
        return found
    return found


def _key_table(stream):
    """v29 keeps the key names once, in a table at the end of the file."""
    offset = struct.unpack("<q", stream.read(8))[0]
    here = stream.tell()
    stream.seek(offset)
    count = struct.unpack("<I", stream.read(4))[0]
    if count > 1_000_000:
        raise ValueError("Unexpected key table")
    keys = stream.read(64 * 1024 * 1024).split(b"\0")[:count]
    stream.seek(here)
    return [key.decode("utf-8", "replace") for key in keys]


def _common_type(data, keys):
    """The value of `appinfo/common/type`, lowercase, or None. Reads no further than it has to."""
    index, path = 0, []

    def text(start):
        end = data.index(b"\0", start)
        return data[start:end].decode("utf-8", "replace"), end + 1

    while index < len(data):
        kind = data[index]
        index += 1
        if kind in (_TYPE_END, _TYPE_ALT_END):
            if not path:
                return None
            path.pop()
            continue
        if keys is None:
            key, index = text(index)
        else:
            number = struct.unpack_from("<I", data, index)[0]
            key, index = keys[number], index + 4
        if kind == _TYPE_MAP:
            path.append(key.casefold())
            if len(path) > 64:
                raise ValueError("Nested too deeply")
        elif kind == _TYPE_STRING:
            value, index = text(index)
            if key.casefold() == "type" and path[-1:] == ["common"] and len(path) <= 2:
                return value.strip().casefold() or None
        elif kind == _TYPE_WIDE:
            while data[index:index + 2] != b"\0\0":
                if index >= len(data):
                    raise ValueError("Unterminated text")
                index += 2
            index += 2
        elif kind in _FIXED:
            index += _FIXED[kind]
        else:
            raise ValueError("Unknown value type")
    return None
