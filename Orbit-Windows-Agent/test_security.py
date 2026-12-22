"""Security hardening (agent 4.7): the HTTPS-only gate, the legacy HTTP switch, no token in the log,
per-device tokens with revocation, and the DPAPI-protected Sunshine login.

Nothing touches the real settings, devices file, registry, clipboard or a real tray.
"""
import ast
import base64
import io
import json
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import MagicMock, patch

from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

import orbit_agent as agent
import orbit_dpapi as dpapi
import orbit_security as security
import orbit_settings
import orbit_tray as tray

TOKEN = "shared-token-with-more-than-24-characters"
AUTH = {"Authorization": f"Bearer {TOKEN}"}


class TempStores(unittest.TestCase):
    """Own settings.json (legacy HTTP switch) and devices.json (paired devices) per test."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.settings = orbit_settings.SettingsStore(self.folder / "settings.json")
        orbit_settings.set_shared_store(self.settings)
        self.addCleanup(orbit_settings.set_shared_store, None)
        self.now = 1_800_000_000.0
        self.devices = security.DeviceRegistry(self.folder / "devices.json", clock=lambda: self.now)
        for patcher in (patch.object(agent, "API_TOKEN", TOKEN), patch.object(agent, "DEVICES", self.devices),
                        patch.object(agent.orbit_energy, "start")):
            patcher.start()
            self.addCleanup(patcher.stop)
        self.https = TestClient(agent.app, base_url="https://testserver")
        self.http = TestClient(agent.app)
        self.addCleanup(self.https.close)
        self.addCleanup(self.http.close)


class HTTPSGateTests(TempStores):
    SENSITIVE = (("post", "/api/action/shutdown"), ("post", "/api/input/mouse"), ("post", "/api/input/keyboard?key=enter"),
                 ("post", "/api/input/cursor"), ("post", "/api/processes/4/terminate?expectedCreateTime=1"),
                 ("post", "/api/sunshine/credentials"), ("post", "/api/sunshine/launch?app=x"),
                 ("post", "/api/widget/pairing"), ("post", "/api/update/apply"), ("get", "/api/status"),
                 ("get", "/api/update/check"), ("get", "/api/paired-devices"), ("post", "/api/volume?level=5"))

    def test_plain_http_serves_only_discovery_and_refuses_everything_else_before_auth(self):
        self.assertEqual(self.http.get("/api/discover").status_code, 200)
        with patch.object(agent, "perform_action") as perform, patch.object(agent, "require_windows"):
            for method, path in self.SENSITIVE:
                with self.subTest(path=path):
                    response = getattr(self.http, method)(path, headers=AUTH)
                    self.assertEqual(response.status_code, 426)
                    body = response.json()
                    self.assertTrue(body["httpsRequired"])
                    self.assertEqual(body["securePort"], agent.SECURE_PORT)
                    self.assertIn("encrypted connection", body["detail"])
                    self.assertNotIn(TOKEN, response.text)
        perform.assert_not_called()

    def test_pairing_routes_reach_their_own_https_check(self):
        response = self.http.post("/api/pair/start", json={"name": "x", "clientPublic": "ab"})
        self.assertEqual(response.status_code, 426)
        self.assertIn("Pairing requires HTTPS", response.text)

    def test_websockets_need_wss(self):
        for path in ("/ws/input", "/ws/stream", "/ws/camera"):
            with self.subTest(path=path), self.assertRaises(WebSocketDisconnect) as refused:
                with self.http.websocket_connect(path, headers=AUTH):
                    pass
            self.assertEqual(refused.exception.code, 1008)

    def test_https_works_as_before(self):
        self.assertEqual(self.https.get("/api/status", headers=AUTH).status_code, 200)
        self.assertEqual(self.https.get("/api/status").status_code, 401)

    def test_handover_works_over_plain_http_on_loopback_only(self):
        loopback = TestClient(agent.app, client=("127.0.0.1", 50000))
        self.addCleanup(loopback.close)
        with patch.object(agent.threading, "Timer"):
            self.assertEqual(loopback.post("/api/internal/handover", headers=AUTH).status_code, 200)
            self.assertEqual(self.http.post("/api/internal/handover", headers=AUTH).status_code, 426)

    def test_legacy_http_switch_brings_back_the_old_behaviour_and_warns(self):
        self.assertFalse(security.legacy_http_allowed())
        with self.assertLogs("orbit.security", "WARNING"):
            self.assertTrue(security.set_legacy_http_allowed(True))
        with self.assertLogs("orbit.security", "WARNING") as logs:
            self.assertEqual(self.http.get("/api/status", headers=AUTH).status_code, 200)
        self.assertIn("unencrypted HTTP", logs.output[0])
        self.assertEqual(self.http.get("/api/status").status_code, 401)
        # Updates are applied over HTTPS only, even with the switch on.
        self.assertEqual(self.http.post("/api/update/apply", headers=AUTH).status_code, 426)
        # The Sunshine web UI login and its PIN never travel over plain HTTP either.
        self.assertEqual(self.http.post("/api/sunshine/credentials", headers=AUTH,
                                        json={"username": "u", "password": "p"}).status_code, 426)
        self.assertEqual(self.http.delete("/api/sunshine/credentials", headers=AUTH).status_code, 426)
        self.assertEqual(self.http.post("/api/sunshine/pin", headers=AUTH, params={"pin": "1234"}).status_code, 426)
        security.set_legacy_http_allowed(False)
        self.assertEqual(self.http.get("/api/status", headers=AUTH).status_code, 426)
        self.assertEqual(self.settings.get("security"), {"allowLegacyHTTP": False})

    def test_the_legacy_warning_is_rate_limited(self):
        clock = [0.0]
        gate = security.HTTPSOnlyMiddleware(None, clock=lambda: clock[0])
        with self.assertLogs("orbit.security", "WARNING") as logs:
            gate._warn_legacy("/a")
            gate._warn_legacy("/b")
            clock[0] = security.LEGACY_WARNING_INTERVAL + 1
            gate._warn_legacy("/c")
        self.assertEqual(len(logs.output), 2)

    def test_tray_toggle_asks_before_turning_it_on(self):
        user32 = MagicMock()
        icon = tray.OrbitTrayIcon(status_provider=lambda: {}, on_stop=lambda: None,
                                  startup_manager=MagicMock(is_enabled=MagicMock(return_value=False)),
                                  boot_task=MagicMock(is_installed=MagicMock(return_value=False)),
                                  apis=(user32, MagicMock(), MagicMock(GetConsoleWindow=MagicMock(return_value=0))),
                                  settings_store=self.settings)
        item = lambda: next(i for i in icon.build_menu_items() if i.get("id") == tray.ID_LEGACY_HTTP)
        self.assertEqual(item()["label"], "Allow legacy HTTP clients")
        self.assertFalse(item()["checked"])
        user32.MessageBoxW.return_value = tray.IDNO
        self.assertEqual(icon.toggle_legacy_http(), "cancelled")
        self.assertFalse(security.legacy_http_allowed(self.settings))
        user32.MessageBoxW.return_value = tray.IDYES
        self.assertEqual(icon.toggle_legacy_http(), "legacy_http_on")
        self.assertIn("unencrypted", user32.MessageBoxW.call_args.args[1])
        self.assertTrue(item()["checked"])
        user32.MessageBoxW.reset_mock()
        self.assertEqual(icon.toggle_legacy_http(), "legacy_http_off")
        user32.MessageBoxW.assert_not_called()


class TokenLogTests(unittest.TestCase):
    def test_startup_never_prints_or_logs_a_token(self):
        source = Path(agent.__file__).read_text(encoding="utf-8")
        tree = ast.parse(source)
        for node in ast.walk(tree):
            if isinstance(node, ast.Call) and getattr(node.func, "id", getattr(node.func, "attr", "")) in (
                    "print", "info", "warning", "error", "debug", "exception"):
                names = {n.id for n in ast.walk(node) if isinstance(n, ast.Name)}
                with self.subTest(line=node.lineno):
                    self.assertFalse(names & {"API_TOKEN", "WIDGET_TOKEN", "token"},
                                     f"line {node.lineno} would write a token to the log")
        self.assertNotIn("Advanced manual pairing token: {API_TOKEN}", source)

    def test_manual_token_is_made_only_on_request_after_confirmation(self):
        user32 = MagicMock()
        issued = []
        icon = tray.OrbitTrayIcon(status_provider=lambda: {}, on_stop=lambda: None,
                                  startup_manager=MagicMock(), boot_task=MagicMock(),
                                  token_provider=lambda: issued.append(1) or "fresh-device-token-1234567890",
                                  apis=(user32, MagicMock(), MagicMock()))
        user32.MessageBoxW.return_value = tray.IDNO
        self.assertEqual(icon.copy_manual_token(), "cancelled")
        self.assertEqual(issued, [])
        user32.MessageBoxW.return_value = tray.IDYES
        clipboard = MagicMock()
        with patch("orbit_desktop.WindowsClipboard", return_value=clipboard):
            self.assertEqual(icon.copy_manual_token(), "token_copied")
        clipboard.write.assert_called_once_with("fresh-device-token-1234567890")
        self.assertEqual(issued, [1])


class DeviceTokenTests(TempStores):
    def test_pairing_issues_a_per_device_token_that_works_and_is_stored_hashed(self):
        payload = agent.pairing_payload("192.0.2.5", "Dimitrie’s iPhone")
        token = payload["apiToken"]
        self.assertNotEqual(token, TOKEN)
        self.assertEqual(self.https.get("/api/status", headers={"Authorization": f"Bearer {token}"}).status_code, 200)
        saved = (self.folder / "devices.json").read_text(encoding="utf-8")
        self.assertNotIn(token, saved)
        devices = self.devices.devices()
        self.assertEqual([(d["id"], d["name"]) for d in devices], [(payload["deviceID"], "Dimitrie’s iPhone")])

    def test_revoking_one_device_leaves_the_others_and_the_shared_token(self):
        first_id, first = self.devices.issue("iPhone")
        _, second = self.devices.issue("Mac")
        self.assertTrue(self.devices.revoke(first_id))
        self.assertFalse(self.devices.revoke(first_id))
        self.assertEqual(self.https.get("/api/status", headers={"Authorization": f"Bearer {first}"}).status_code, 401)
        self.assertEqual(self.https.get("/api/status", headers={"Authorization": f"Bearer {second}"}).status_code, 200)
        self.assertEqual(self.https.get("/api/status", headers=AUTH).status_code, 200)

    def test_shared_token_works_until_revoked_then_only_for_the_handover(self):
        _, device = self.devices.issue("iPhone")
        listing = self.https.get("/api/paired-devices", headers={"Authorization": f"Bearer {device}"}).json()
        self.assertTrue(listing["sharedTokenActive"])
        self.assertEqual([d["current"] for d in listing["devices"]], [True])
        self.assertEqual(self.https.post("/api/paired-devices/shared/revoke", headers=AUTH).json()["id"], "shared")
        self.assertEqual(self.https.get("/api/status", headers=AUTH).status_code, 401)
        self.assertEqual(self.https.get("/api/status", headers={"Authorization": f"Bearer {device}"}).status_code, 200)
        loopback = TestClient(agent.app, client=("127.0.0.1", 50000))
        self.addCleanup(loopback.close)
        with patch.object(agent.threading, "Timer"):
            self.assertEqual(loopback.post("/api/internal/handover", headers=AUTH).status_code, 200)

    def test_revoke_route_and_unknown_ids(self):
        device_id, token = self.devices.issue("iPad")
        self.assertEqual(self.https.post("/api/paired-devices/nope-nope-nope/revoke", headers=AUTH).status_code, 404)
        self.assertEqual(self.https.post(f"/api/paired-devices/{device_id}/revoke").status_code, 401)
        self.assertEqual(self.https.post(f"/api/paired-devices/{device_id}/revoke", headers=AUTH).status_code, 200)
        self.assertEqual(self.https.get("/api/status", headers={"Authorization": f"Bearer {token}"}).status_code, 401)

    def test_last_seen_is_kept_in_memory_and_saved_now_and_then(self):
        device_id, token = self.devices.issue("iPhone")
        self.assertEqual(self.devices.verify(token), device_id)
        stored = json.loads((self.folder / "devices.json").read_text(encoding="utf-8"))["devices"][0]
        self.assertEqual(stored["lastSeen"], self.now)
        self.now += 60
        self.devices.verify(token)
        stored = json.loads((self.folder / "devices.json").read_text(encoding="utf-8"))["devices"][0]
        self.assertEqual(stored["lastSeen"], self.now - 60)  # not written again within 5 minutes
        self.assertEqual(self.devices.devices()[0]["lastSeen"], self.now)
        self.assertIsNone(self.devices.verify("x" * 30))
        self.assertIsNone(self.devices.verify(None))

    def test_a_second_registry_on_the_same_file_sees_revocations(self):
        device_id, token = self.devices.issue("iPhone")
        other = security.DeviceRegistry(self.folder / "devices.json")
        self.assertEqual(other.verify(token), device_id)
        self.devices.revoke(device_id)
        self.assertIsNone(other.verify(token))

    def test_tray_lists_devices_and_revokes_after_confirmation(self):
        device_id, token = self.devices.issue("Dimitrie’s iPhone")
        self.devices.verify(token)
        user32 = MagicMock()
        icon = tray.OrbitTrayIcon(status_provider=lambda: {}, on_stop=lambda: None,
                                  startup_manager=MagicMock(is_enabled=MagicMock(return_value=False)),
                                  boot_task=MagicMock(is_installed=MagicMock(return_value=False)),
                                  apis=(user32, MagicMock(), MagicMock(GetConsoleWindow=MagicMock(return_value=0))),
                                  settings_store=self.settings, device_registry=self.devices)
        icon._run_in_background = lambda function, name: function()  # no helper thread in tests
        menu = next(i for i in icon.build_menu_items() if i.get("label") == "Paired devices")
        labels = [child.get("label") for child in menu["submenu"] if not child.get("separator")]
        self.assertTrue(labels[0].startswith("Dimitrie’s iPhone · seen just now"))
        self.assertIn("Shared token (older Orbit apps) · Revoke...", labels)
        user32.MessageBoxW.return_value = tray.IDNO
        self.assertEqual(icon.execute_command(tray.ID_REVOKE_DEVICE_BASE), "revoke_started")
        self.assertEqual(self.devices.verify(token), device_id)
        user32.MessageBoxW.return_value = tray.IDYES
        icon.execute_command(tray.ID_REVOKE_DEVICE_BASE)
        self.assertIsNone(self.devices.verify(token))
        icon.execute_command(tray.ID_REVOKE_SHARED)
        self.assertTrue(self.devices.legacy_revoked())
        menu = next(i for i in icon.build_menu_items() if i.get("label") == "Paired devices")
        self.assertEqual([c["label"] for c in menu["submenu"]], ["No paired devices"])

    def test_native_menu_builds_the_submenu(self):
        user32 = MagicMock()
        user32.CreatePopupMenu.side_effect = [101, 102]
        tray.OrbitTrayIcon._append_menu_items(user32, 100, [
            {"id": 5, "label": "A", "enabled": True},
            {"id": 0, "label": "Paired devices", "submenu": [{"id": 3000, "label": "iPhone", "enabled": True}]}])
        calls = [call.args for call in user32.AppendMenuW.call_args_list]
        self.assertIn((101, tray.MF_STRING, 3000, "iPhone"), calls)
        self.assertIn((100, tray.MF_POPUP | tray.MF_STRING, 101, "Paired devices"), calls)

    def test_format_last_seen(self):
        now = 10_000_000
        self.assertEqual(security.format_last_seen(None, now), "never")
        self.assertEqual(security.format_last_seen(now - 30, now), "just now")
        self.assertEqual(security.format_last_seen(now - 600, now), "10 min ago")
        self.assertEqual(security.format_last_seen(now - 7200, now), "2 h ago")
        self.assertEqual(security.format_last_seen(now - 86400 * 3, now), "3 days ago")


def fake_protect(data):
    return b"DPAPI:" + bytes(reversed(data))


def fake_unprotect(blob):
    if not blob.startswith(b"DPAPI:"):
        raise OSError("bad blob")
    return bytes(reversed(blob[6:]))


class BootSunshineTests(TempStores):
    def setUp(self):
        super().setUp()
        self.login = self.folder / ".orbit-sunshine-login"
        for name, value in (("BOOT_MODE", True), ("SUNSHINE_CREDENTIALS_PATH", self.login),
                            ("SUNSHINE_CONF_PATHS", []), ("SUNSHINE_APPS_PATHS", []),
                            ("SUNSHINE_EXECUTABLE_PATHS", [])):
            self.enterContext(patch.object(agent, name, value))
        self.enterContext(patch.object(agent, "sunshine_running", return_value=True))
        self.enterContext(patch.object(dpapi, "available", return_value=True))
        self.enterContext(patch.object(dpapi, "protect", fake_protect))
        self.enterContext(patch.object(dpapi, "unprotect", fake_unprotect))

    def test_boot_leaves_protected_and_legacy_logins_for_the_signed_in_agent(self):
        values = {"username": "demo", "password": "test"}
        for legacy in (False, True):
            with self.subTest(legacy=legacy):
                if legacy:
                    self.login.write_text(json.dumps(values), encoding="utf-8")
                else:
                    dpapi.write_json_secret(self.login, values)
                before = self.login.read_bytes()
                with patch.object(dpapi, "read_json_secret", wraps=dpapi.read_json_secret) as read:
                    self.assertIsNone(agent.sunshine_credentials())
                    info = self.https.get("/api/sunshine/info", headers=AUTH)
                    self.assertEqual(info.status_code, 200)
                    self.assertTrue(info.json()["running"])
                    self.assertFalse(info.json()["canSubmitPin"])
                    self.assertFalse(agent.STREAM_DISPLAY.sunshine.login_saved())
                    read.assert_not_called()
                self.assertEqual(self.login.read_bytes(), before)
                with patch.object(agent, "BOOT_MODE", False):
                    self.assertEqual(agent.sunshine_credentials(), ("demo", "test"))
                    self.assertTrue(self.https.get("/api/sunshine/info", headers=AUTH).json()["canSubmitPin"])
                    self.assertEqual(json.loads(self.login.read_text(encoding="utf-8"))["format"], dpapi.DPAPI_FORMAT)

    def test_boot_rejects_login_changes_and_pin_after_auth_without_touching_secrets(self):
        self.login.write_bytes(b"untouched")
        with patch.object(dpapi, "write_json_secret") as write, \
                patch.object(dpapi, "read_json_secret", return_value=(None, False)) as read, \
                patch.object(agent, "post_sunshine_pin") as forward:
            for method, path, body in (
                ("POST", "/api/sunshine/credentials", {"username": "new", "password": "test"}),
                ("DELETE", "/api/sunshine/credentials", None),
                ("POST", "/api/sunshine/pin?pin=1234", None),
            ):
                with self.subTest(method=method, path=path):
                    self.assertEqual(self.https.request(method, path, json=body).status_code, 401)
                    response = self.https.request(method, path, json=body, headers=AUTH)
                    self.assertEqual(response.status_code, 409)
                    self.assertIn("Sign in to Windows", response.json()["detail"])
            write.assert_not_called()
            read.assert_not_called()
            forward.assert_not_called()
        self.assertEqual(self.login.read_bytes(), b"untouched")


class DPAPITests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name) / ".orbit-sunshine-login"

    def test_protected_file_holds_no_plaintext_and_reads_back(self):
        dpapi.write_json_secret(self.path, {"username": "admin", "password": "hunter2"}, protector=fake_protect)
        document = json.loads(self.path.read_text(encoding="utf-8"))
        self.assertEqual(document["format"], "dpapi-v1")
        self.assertNotIn("hunter2", self.path.read_text(encoding="utf-8"))
        values, migrated = dpapi.read_json_secret(self.path, protector=fake_protect, unprotector=fake_unprotect)
        self.assertEqual((values, migrated), ({"username": "admin", "password": "hunter2"}, False))

    def test_a_legacy_plain_file_is_migrated_on_first_read(self):
        self.path.write_text(json.dumps({"username": "admin", "password": "hunter2"}), encoding="utf-8")
        values, migrated = dpapi.read_json_secret(self.path, protector=fake_protect, unprotector=fake_unprotect)
        self.assertTrue(migrated)
        self.assertEqual(values["password"], "hunter2")
        self.assertNotIn("hunter2", self.path.read_text(encoding="utf-8"))
        self.assertEqual(dpapi.read_json_secret(self.path, protector=fake_protect, unprotector=fake_unprotect),
                         ({"username": "admin", "password": "hunter2"}, False))

    def test_without_dpapi_the_file_stays_private_plain_json(self):
        with patch.object(dpapi, "available", return_value=False):
            dpapi.write_json_secret(self.path, {"username": "a", "password": "b"})
            self.assertEqual(json.loads(self.path.read_text(encoding="utf-8"))["format"], "plain-v1")
            self.assertEqual(dpapi.read_json_secret(self.path), ({"username": "a", "password": "b"}, False))
            # A protected file copied to a machine without DPAPI cannot be read.
            dpapi.write_json_secret(self.path, {"username": "a", "password": "b"}, protector=fake_protect)
            self.assertEqual(dpapi.read_json_secret(self.path), (None, False))
        if hasattr(__import__("os"), "getuid"):
            self.assertEqual(self.path.stat().st_mode & 0o777, 0o600)

    def test_damaged_files_read_as_nothing(self):
        for content in ("", "{", "[]", json.dumps({"format": "dpapi-v1", "data": "!!"}),
                        json.dumps({"format": "dpapi-v1", "data": base64.b64encode(b"other").decode()}),
                        json.dumps({"format": "dpapi-v1", "data": 7}), json.dumps({"format": "dpapi-v1", "data": ["x"]})):
            self.path.write_text(content, encoding="utf-8")
            with self.subTest(content=content):
                self.assertEqual(dpapi.read_json_secret(self.path, protector=fake_protect, unprotector=fake_unprotect)[0], None)

    def test_the_agent_saves_and_migrates_the_sunshine_login_through_dpapi(self):
        with patch.object(agent, "SUNSHINE_CREDENTIALS_PATH", self.path), patch.object(agent, "API_TOKEN", TOKEN), \
                patch.object(dpapi, "available", return_value=True), patch.object(dpapi, "protect", fake_protect), \
                patch.object(dpapi, "unprotect", fake_unprotect), patch.object(agent.orbit_energy, "start"):
            self.path.write_text(json.dumps({"username": "old", "password": "plain"}), encoding="utf-8")
            with self.assertLogs("orbit", "INFO"):
                self.assertEqual(agent.sunshine_credentials(), ("old", "plain"))
            self.assertNotIn("plain", self.path.read_text(encoding="utf-8"))
            client = TestClient(agent.app, base_url="https://testserver")
            self.addCleanup(client.close)
            response = client.post("/api/sunshine/credentials", json={"username": "new", "password": "secret-pass"}, headers=AUTH)
            self.assertEqual(response.status_code, 200)
            self.assertNotIn("secret-pass", self.path.read_text(encoding="utf-8"))
            self.assertEqual(agent.sunshine_credentials(), ("new", "secret-pass"))

    @unittest.skipUnless(dpapi.available(), "Windows only")
    def test_real_dpapi_round_trip(self):
        blob = dpapi.protect(b"orbit")
        self.assertNotIn(b"orbit", blob)
        self.assertEqual(dpapi.unprotect(blob), b"orbit")


if __name__ == "__main__":
    unittest.main()
