"""Who may talk to the agent, and over which connection.

Two pieces live here:

1. The plain-HTTP gate (`HTTPSOnlyMiddleware`). The agent listens on HTTP (8765) and on pinned
   HTTPS (8766). Since agent 4.7 the HTTP port only answers discovery (`GET /api/discover`), the
   pairing routes (which themselves insist on HTTPS) and the loopback hand-over between the
   boot-time and the signed-in instance. Everything else, WebSockets included, gets
   `426 Upgrade Required` with a short explanation, before any token is looked at, so a token
   sent over plain HTTP by an older app is never accepted. The tray's "Allow legacy HTTP clients"
   (settings.json → "security" → "allowLegacyHTTP", off by default) turns the old behaviour back
   on for apps that cannot use HTTPS yet, and logs a warning while it is on.

2. Per-device tokens (`DeviceRegistry`). Pairing with a code gives every phone, tablet or Mac
   its own control token. The agent keeps only a SHA-256 of each token with the device's name,
   when it was paired and when it was last seen, in `%LOCALAPPDATA%\\Orbit\\devices.json`, so
   one device can be revoked from the tray ("Paired devices") without touching the others. The
   shared token in `.orbit-token` (what every app received before 4.7) keeps working until the
   user revokes it there; afterwards it is only accepted for the loopback hand-over.
"""
import hashlib
import hmac
import json
import logging
import os
import re
import secrets
import threading
import time
from pathlib import Path

LOGGER = logging.getLogger("orbit.security")

SETTINGS_SECTION = "security"
LEGACY_HTTP_KEY = "allowLegacyHTTP"

# Reachable over plain HTTP no matter what: public discovery and pairing (which answers 426 by itself
# unless the request came over HTTPS). The hand-over is checked separately (loopback only).
PLAIN_HTTP_PATHS = frozenset({"/api/discover"})
PLAIN_HTTP_PREFIXES = ("/api/pair/",)
HANDOVER_PATH = "/api/internal/handover"
LOOPBACK_HOSTS = frozenset({"127.0.0.1", "::1", "localhost"})
HTTPS_REQUIRED_DETAIL = ("Orbit now needs the encrypted connection to this PC. Update Orbit on this device, "
                         "or pair the PC again with Find my PC to turn it on.")
LEGACY_WARNING_INTERVAL = 3600.0


def _settings(store):
    if store is not None:
        return store
    import orbit_settings
    return orbit_settings.shared_store()


def legacy_http_allowed(store=None):
    """True when the PC owner turned on "Allow legacy HTTP clients" (never on by itself)."""
    try:
        section = _settings(store).get(SETTINGS_SECTION, {})
    except Exception:
        LOGGER.warning("Could not read the security settings; plain HTTP stays off", exc_info=True)
        return False
    return isinstance(section, dict) and section.get(LEGACY_HTTP_KEY) is True


def set_legacy_http_allowed(allowed, store=None):
    """Saves the switch and returns the saved value."""
    saved = _settings(store).update(SETTINGS_SECTION, {LEGACY_HTTP_KEY: bool(allowed)})
    if saved.get(LEGACY_HTTP_KEY):
        LOGGER.warning("Allow legacy HTTP clients is ON: tokens and commands can cross the network unencrypted on the HTTP port")
    else:
        LOGGER.info("Allow legacy HTTP clients is off: the HTTP port only answers discovery and pairing")
    return saved.get(LEGACY_HTTP_KEY) is True


def plain_http_permitted(path, client_host):
    """Whether a plain-HTTP request to `path` may reach the app while legacy HTTP is off."""
    if path in PLAIN_HTTP_PATHS or path.startswith(PLAIN_HTTP_PREFIXES):
        return True
    return path == HANDOVER_PATH and (client_host or "") in LOOPBACK_HOSTS


class HTTPSOnlyMiddleware:
    """Pure ASGI gate in front of the whole app: plain HTTP and WS only reach the allowed routes.

    `allow_legacy` is called per rejected-by-default request, so the tray switch applies at once.
    """

    def __init__(self, app, allow_legacy=legacy_http_allowed, secure_port=lambda: None, clock=time.monotonic):
        self.app = app
        self.allow_legacy = allow_legacy
        self.secure_port = secure_port
        self.clock = clock
        self._last_warning = None
        self._warning_lock = threading.Lock()

    async def __call__(self, scope, receive, send):
        kind = scope.get("type")
        if kind not in ("http", "websocket") or scope.get("scheme") in ("https", "wss"):
            await self.app(scope, receive, send)
            return
        path = scope.get("path") or ""
        client = scope.get("client") or (None, None)
        if plain_http_permitted(path, client[0]):
            await self.app(scope, receive, send)
            return
        try:
            legacy = bool(self.allow_legacy())
        except Exception:
            legacy = False
        if legacy:
            self._warn_legacy(path)
            await self.app(scope, receive, send)
            return
        if kind == "websocket":
            # Closing before accept makes the server answer the upgrade with 403.
            await send({"type": "websocket.close", "code": 1008, "reason": "Use the encrypted connection (wss)."})
            return
        port = None
        try:
            port = self.secure_port()
        except Exception:
            pass
        body = json.dumps({"detail": HTTPS_REQUIRED_DETAIL, "httpsRequired": True, "securePort": port}).encode("utf-8")
        await send({"type": "http.response.start", "status": 426,
                    "headers": [(b"content-type", b"application/json"), (b"content-length", str(len(body)).encode()),
                                (b"upgrade", b"TLS/1.3, HTTP/1.1"), (b"connection", b"Upgrade"),
                                (b"cache-control", b"no-store")]})
        await send({"type": "http.response.body", "body": body})

    def _warn_legacy(self, path):
        now = self.clock()
        with self._warning_lock:
            if self._last_warning is not None and now - self._last_warning < LEGACY_WARNING_INTERVAL:
                return
            self._last_warning = now
        LOGGER.warning("Served %s over unencrypted HTTP because Allow legacy HTTP clients is on. "
                       "Update Orbit on every device and turn the switch off in the tray.", path)


# Per-device tokens -------------------------------------------------------------------------

DEVICES_FILE_NAME = "devices.json"
DEVICES_SECTION = "devices"
LEGACY_SECTION = "legacyToken"
MAX_DEVICES = 64
MAX_NAME_LENGTH = 60
LAST_SEEN_WRITE_INTERVAL = 300.0
_DEVICE_ID = re.compile(r"^[A-Za-z0-9_-]{8,40}$")


def default_devices_path():
    override = os.getenv("ORBIT_DEVICES_FILE")
    if override:
        return Path(override)
    from orbit_tls import data_directory
    return data_directory() / DEVICES_FILE_NAME


def token_digest(token):
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def clean_device_name(name):
    text = "".join(character for character in str(name or "") if character.isprintable()).strip()
    return text[:MAX_NAME_LENGTH] or "Device"


class DeviceRegistry:
    """Control tokens issued per device. Only SHA-256 digests are saved, never a token itself.

    The file is a settings store (atomic replace, re-read when another process changed it), so the
    boot-time instance and the signed-in one see the same list and revocations apply to both.
    """

    def __init__(self, path=None, clock=time.time):
        self._path = Path(path) if path is not None else None
        self._store = None
        self.clock = clock
        self._lock = threading.Lock()
        self._seen = {}          # device id → last seen (in memory, written now and then)
        self._seen_written = {}  # device id → when last seen was last saved

    @property
    def store(self):
        with self._lock:
            if self._store is None:
                import orbit_settings
                self._store = orbit_settings.SettingsStore(self._path or default_devices_path())
            return self._store

    def _entries(self):
        try:
            entries = self.store.get(DEVICES_SECTION, [])
        except Exception:
            LOGGER.warning("Could not read the paired devices", exc_info=True)
            return []
        return [entry for entry in entries if isinstance(entry, dict) and isinstance(entry.get("id"), str)
                and isinstance(entry.get("tokenSHA256"), str)] if isinstance(entries, list) else []

    # Issuing and checking ----------------------------------------------------------------

    def issue(self, name):
        """A new control token for a device called `name`: returns (device id, token)."""
        token = secrets.token_urlsafe(32)
        device_id = secrets.token_urlsafe(9)
        now = self.clock()
        entry = {"id": device_id, "name": clean_device_name(name), "tokenSHA256": token_digest(token),
                 "created": now, "lastSeen": None}

        def add(entries):
            entries = [item for item in (entries or []) if isinstance(item, dict)]
            if len(entries) >= MAX_DEVICES:
                # Drop the device that has been silent longest; it can pair again.
                entries.sort(key=lambda item: item.get("lastSeen") or item.get("created") or 0)
                entries = entries[len(entries) - MAX_DEVICES + 1:]
            entries.append(entry)
            return entries
        self.store.modify(DEVICES_SECTION, add, default=[])
        LOGGER.info("Paired a new device: %s", entry["name"])
        return device_id, token

    def verify(self, token):
        """The device id that owns `token`, or None. Updates when the device was last seen."""
        if not isinstance(token, str) or len(token) < 24:
            return None
        digest = token_digest(token)
        match = None
        for entry in self._entries():
            # Compare every entry, so the time taken does not depend on which one matched.
            if hmac.compare_digest(entry["tokenSHA256"], digest):
                match = entry["id"]
        if match is not None:
            self._touch(match)
        return match

    def _touch(self, device_id):
        now = self.clock()
        with self._lock:
            self._seen[device_id] = now
            due = now - self._seen_written.get(device_id, 0) >= LAST_SEEN_WRITE_INTERVAL
            if due:
                self._seen_written[device_id] = now
        if not due:
            return

        def stamp(entries):
            for item in entries or []:
                if isinstance(item, dict) and item.get("id") == device_id:
                    item["lastSeen"] = now
            return entries or []
        try:
            self.store.modify(DEVICES_SECTION, stamp, default=[])
        except Exception:
            LOGGER.warning("Could not save when a device was last seen", exc_info=True)

    # Listing and revoking ----------------------------------------------------------------

    def devices(self):
        """Paired devices, newest first: id, name, created, lastSeen (seconds since 1970 or None)."""
        with self._lock:
            seen = dict(self._seen)
        result = []
        for entry in self._entries():
            last = max(filter(None, (entry.get("lastSeen"), seen.get(entry["id"]))), default=None)
            result.append({"id": entry["id"], "name": clean_device_name(entry.get("name")),
                           "created": entry.get("created"), "lastSeen": last})
        result.sort(key=lambda item: item.get("created") or 0, reverse=True)
        return result

    def revoke(self, device_id):
        """Removes one device's token. Returns True when it existed."""
        if not isinstance(device_id, str) or not _DEVICE_ID.match(device_id):
            return False
        removed = []

        def drop(entries):
            kept = []
            for item in entries or []:
                if isinstance(item, dict) and item.get("id") == device_id:
                    removed.append(item)
                else:
                    kept.append(item)
            return kept
        self.store.modify(DEVICES_SECTION, drop, default=[])
        with self._lock:
            self._seen.pop(device_id, None)
            self._seen_written.pop(device_id, None)
        if removed:
            LOGGER.info("Revoked the token of %s", clean_device_name(removed[0].get("name")))
        return bool(removed)

    # The shared token (.orbit-token) -----------------------------------------------------

    def legacy_revoked(self):
        try:
            section = self.store.get(LEGACY_SECTION, {})
        except Exception:
            return False
        return isinstance(section, dict) and bool(section.get("revokedAt"))

    def revoke_legacy(self):
        """Stops accepting the shared token from other devices (it stays valid for the hand-over)."""
        self.store.update(LEGACY_SECTION, {"revokedAt": self.clock()})
        LOGGER.info("Revoked the shared token: only devices with their own token can connect now")
        return True

    def legacy_last_seen(self):
        with self._lock:
            return self._seen.get("legacy")

    def note_legacy_use(self):
        with self._lock:
            self._seen["legacy"] = self.clock()


def format_last_seen(timestamp, now=None):
    """'just now', '5 min ago', '3 h ago', '2 days ago' or 'never'."""
    if not timestamp:
        return "never"
    seconds = max(0, (now if now is not None else time.time()) - float(timestamp))
    if seconds < 90:
        return "just now"
    if seconds < 3600:
        return f"{int(seconds // 60)} min ago"
    if seconds < 86400 * 2:
        return f"{int(seconds // 3600)} h ago"
    return f"{int(seconds // 86400)} days ago"
