"""The DualSense feature around the virtual controller: driver setup, plugging in and out, the phone's
connection. No Windows, no driver: a small USB/IP client plays its part."""
from array import array
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import tempfile
import threading
import time
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from fastapi import FastAPI, Header, HTTPException, Request
from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

import orbit_dualsense as dualsense
import orbit_settings
import orbit_virtual_dualsense as virtual
import orbit_webcam as webcam
from test_virtual_dualsense import UsbIpClient, output_report, sound

TOKEN = "test-control-token-at-least-24-chars"
READY = dualsense.DriverState(installed=True, version="0.9.8.1", current=True, present=True)


def until(check, seconds=5.0):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if check():
            return True
        time.sleep(0.01)
    return bool(check())


def registry_values(values):
    return patch.object(webcam, "_read_value", lambda registry, path, name, view: values.get((path, name)))


class ProgramFilesCase(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        for patcher in (patch.object(webcam, "program_files", lambda: self.root / "Program Files"),
                        patch.object(webcam, "native_machine", lambda: "x64"),
                        patch.object(dualsense, "installer_cache", lambda: self.root / "data" / dualsense.INSTALLER_NAME),
                        patch.object(dualsense.orbit_notify, "notify")):
            patcher.start()
            self.addCleanup(patcher.stop)

    def add_driver(self):
        folder = dualsense.driver_folder()
        folder.mkdir(parents=True, exist_ok=True)
        for name in ("usbip.exe", "unins000.exe"):
            (folder / name).write_bytes(b"MZ")

    def pin(self, data):
        for name, value in (("INSTALLER_BYTES", len(data)), ("INSTALLER_SHA256", hashlib.sha256(data).hexdigest())):
            patcher = patch.object(dualsense, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        return data


class DriverStateTests(ProgramFilesCase):
    def state(self, version="0.9.8.1", present=True):
        with registry_values({(dualsense.UNINSTALL_KEY, "DisplayVersion"): version}):
            return dualsense.driver_state(present=lambda: present)

    def test_the_states_a_pc_can_be_in(self):
        self.assertEqual((self.state().installed, self.state().reason), (False, dualsense.NOT_INSTALLED))
        self.add_driver()
        self.assertTrue(self.state().ready)
        self.assertIsNone(self.state().reason)
        self.assertTrue(self.state("0.9.9").ready)
        self.assertEqual(self.state(present=False).reason, dualsense.NEEDS_RESTART)
        for version in ("0.9.7.9", None, "?"):
            with self.subTest(version=version):
                state = self.state(version)
                self.assertEqual((state.ready, state.needs_update, state.reason), (False, True, dualsense.NEEDS_UPDATE))
        with patch.object(webcam, "native_machine", lambda: "arm64"):
            self.assertEqual(self.state().reason, dualsense.UNSUPPORTED_WINDOWS)

    def test_old_windows_is_unsupported(self):
        with patch.object(dualsense.sys, "getwindowsversion", lambda: SimpleNamespace(build=17763), create=True):
            self.assertFalse(dualsense.windows_supported())
        with patch.object(dualsense.sys, "getwindowsversion", lambda: SimpleNamespace(build=26300), create=True):
            self.assertTrue(dualsense.windows_supported())

    def test_anti_cheat_is_named_only_when_its_driver_is_there(self):
        with registry_values({}):
            self.assertIsNone(dualsense.anti_cheat_warning())
        with registry_values({(dualsense.SERVICES_KEY + "\\FACEIT", "Type"): 1}):
            self.assertIn("FACEIT Anti-Cheat is on this PC", dualsense.anti_cheat_warning())


class InstallTests(ProgramFilesCase):
    def setUp(self):
        super().setUp()
        self.data = self.pin(b"MZ the installer")
        self.fetch = Mock(return_value=self.data)
        self.states = [dualsense.DriverState()]
        self.stages = []

    def install(self, code=0, after=READY, **options):
        def elevate(program, parameters, timeout, approved):
            self.assertTrue(program.endswith("powershell.exe"))
            self.assertIn("orbit-dualsense-install", parameters)
            approved()
            if isinstance(code, Exception):
                raise code
            self.states = [after]
            return code
        return dualsense.install_driver(self.stages.append, elevate=elevate, fetch=self.fetch,
                                        state=lambda: self.states[-1], ready_seconds=0, **options)

    def test_download_prompt_install_verify(self):
        self.assertEqual(self.install(), "installed")
        self.assertEqual(self.stages, ["preparing", "downloading", "waitingForApproval", "installing", "verifying"])
        self.assertEqual(self.fetch.call_args.args, (dualsense.INSTALLER_URL,))
        self.assertEqual(dualsense.installer_cache().read_bytes(), self.data)

    def test_a_downloaded_installer_is_used_again_unless_it_changed(self):
        self.install()
        self.states = [dualsense.DriverState()]
        self.install()
        self.assertEqual(self.fetch.call_count, 1)
        dualsense.installer_cache().write_bytes(b"MZ the installeR")
        self.states = [dualsense.DriverState()]
        self.install()
        self.assertEqual(self.fetch.call_count, 2)

    def test_nothing_happens_when_the_driver_is_there(self):
        self.states = [READY]
        self.assertEqual(self.install(), "alreadyInstalled")
        self.fetch.assert_not_called()

    def test_a_restart_can_still_be_needed(self):
        waiting = dualsense.DriverState(installed=True, version="0.9.8.1", current=True)
        self.assertEqual(self.install(after=waiting), "installed")
        self.assertEqual(dualsense.orbit_notify.notify.call_args.args[1], dualsense.NEEDS_RESTART)

    def test_a_wrong_file_is_never_run(self):
        self.fetch.return_value = b"MZ the installe?"
        with self.assertLogs(dualsense.LOGGER, "ERROR"), self.assertRaises(webcam.InstallError) as caught:
            self.install()
        self.assertEqual((caught.exception.status, self.stages[-1]), (503, "downloading"))
        self.assertFalse(dualsense.installer_cache().exists())

    def test_failures_are_plain_sentences(self):
        missing = dualsense.DriverState()
        cases = ((webcam.ElevationDeclined(), 403, "The DualSense driver was not installed"), (21, 503, "changed during"),
                 (54, 503, "stopped with error 4"), (77, 503, "was not installed"),
                 (TimeoutError(), 503, "did not finish within 5 minutes"))
        for code, status, text in cases:
            with self.subTest(code=code):
                self.states = [missing]
                with self.assertRaises(webcam.InstallError) as caught:
                    self.install(code, after=missing)
                self.assertEqual(caught.exception.status, status)
                self.assertIn(text, caught.exception.message)

    def test_unsupported_windows(self):
        with patch.object(webcam, "native_machine", lambda: "arm64"), self.assertRaises(webcam.InstallError) as caught:
            self.install()
        self.assertEqual(caught.exception.status, 409)

    def test_the_elevated_script(self):
        script = dualsense.install_script("C:\\Users\\Ana's\\USBip.exe", "C:\\Program Files\\Orbit\\Driver-1")
        webcam.powershell_parameters(script)  # refuses double quotes
        self.assertIn("'C:\\Users\\Ana''s\\USBip.exe'", script)
        self.assertLess(script.index("ComputeHash($b)"), script.index("WriteAllBytes"))
        self.assertLess(script.index("WriteAllBytes"), script.index("Start-Process"))
        self.assertIn(dualsense.INSTALLER_SHA256.upper(), script)
        for argument in ("/VERYSILENT", "/NORESTART", "/SUPPRESSMSGBOXES"):
            self.assertIn(argument, script)
        started = script[script.index("Start-Process"):]
        self.assertNotIn("Ana", started)  # only the administrators' copy is run

    def test_the_pinned_installer(self):
        self.assertTrue(dualsense.INSTALLER_URL.startswith("https://github.com/vadimgrn/usbip-win2/releases/download/"))
        from orbit_updater import validate_github_url
        validate_github_url(dualsense.INSTALLER_URL)


class UninstallTests(ProgramFilesCase):
    def uninstall(self, code=0, after=dualsense.DriverState(), **options):
        self.states = [READY]

        def elevate(program, parameters, timeout, approved):
            self.assertIn("unins000.exe", parameters)
            self.states = [after]
            return code
        return dualsense.uninstall_driver(elevate=elevate, state=lambda: self.states[-1],
                                          before_removal=options.get("before_removal", lambda: None))

    def test_removal(self):
        self.add_driver()
        self.assertEqual(self.uninstall(), "uninstalled")
        with self.assertRaises(webcam.InstallError), self.assertLogs(dualsense.LOGGER, "WARNING"):
            self.uninstall(31, after=READY)
        self.assertEqual(dualsense.uninstall_driver(state=dualsense.DriverState), "notInstalled")

    def test_not_while_a_phone_plays(self):
        self.add_driver()
        host = Mock(active=True)
        with self.assertRaises(webcam.InstallError) as caught:
            self.uninstall(before_removal=lambda: dualsense.DualSenseHost.require_unused(host))
        self.assertEqual((caught.exception.status, caught.exception.message), (409, dualsense.IN_USE))

    def test_a_missing_uninstaller(self):
        with self.assertRaises(webcam.InstallError) as caught:
            self.uninstall()
        self.assertIn("Windows Settings", caught.exception.message)

    def test_messages_name_the_driver(self):
        installer = dualsense.DriverInstaller(Mock(side_effect=RuntimeError("boom")))
        with self.assertLogs(webcam.LOGGER, "ERROR"), self.assertRaises(webcam.InstallError) as caught:
            installer.start("install").result(5)
        self.assertIn("DualSense driver", caught.exception.message)
        self.assertIs(installer._default_runner("uninstall"), dualsense.uninstall_driver)


class CommandTests(unittest.TestCase):
    def driver(self, returncode=0, stdout="", error=None):
        self.run_command = Mock(side_effect=error, return_value=SimpleNamespace(returncode=returncode, stdout=stdout, stderr=""))
        return dualsense.UsbIpDriver(lambda: Path("usbip.exe"), self.run_command)

    def test_attach_detach_and_forget(self):
        self.assertEqual(self.driver(stdout="3\r\n").attach(50123), 3)
        self.assertEqual(self.run_command.call_args.args[0], ["usbip.exe", "-t", "50123", "attach", "-r", "127.0.0.1", "-b", "1-1",
                                                              "--terse", "--once"])
        self.driver().detach(3)
        self.assertEqual(self.run_command.call_args.args[0], ["usbip.exe", "detach", "-p", "3"])
        self.driver().forget(50123)
        self.assertEqual(self.run_command.call_args.args[0][-1], "--stop")

    def test_failures(self):
        for driver in (self.driver(1), self.driver(0, "no port"), self.driver(error=OSError()),
                       self.driver(error=subprocess.TimeoutExpired("usbip", 1))):
            with self.assertRaises(dualsense.DualSenseError):
                driver.attach(1)


class SoundGuardTests(unittest.TestCase):
    def test_only_a_new_device_that_took_over_is_undone(self):
        current = {(0, 0): "speakers", (0, 1): "speakers", (0, 2): "headset", (1, 0): "mic", (1, 1): None}
        restored = {}

        def restore(changes):
            restored.update(changes)
            current.update(changes)
        guard = dualsense.SoundGuard(lambda: (dict(current), {"speakers", "headset", "mic", "stream"}), restore)
        wanted = dict(current)
        known = {"speakers", "headset", "mic", "stream"}
        guard.check(wanted, known)
        self.assertEqual(restored, {})
        current[(0, 0)] = "stream"  # Sunshine's own change
        guard.check(wanted, known)
        self.assertEqual(restored, {})
        current.update({(0, 0): "dualsense", (0, 2): "dualsense", (1, 1): "dualsense mic"})
        guard.check(wanted, known)
        self.assertEqual(restored, {(0, 0): "stream", (0, 2): "headset"})

    def test_a_program_that_moves_only_the_calls_is_undone_once(self):
        known = {"game", "chat", "stream", "mic"}
        current = {(0, 0): "game", (0, 1): "game", (0, 2): "game", (1, 0): "mic", (1, 1): "mic", (1, 2): "mic"}
        restored = []

        def restore(changes):
            restored.append(changes)
            current.update(changes)
        guard = dualsense.SoundGuard(lambda: (dict(current), known | {"dualsense"}), restore)
        wanted = dict(current)
        current[(0, 2)] = "chat"  # what SteelSeries Sonar does about a new device
        guard.check(wanted, known)
        self.assertEqual(restored, [{(0, 2): "game"}])
        guard.check(wanted, known)
        current[(0, 2)] = "chat"  # it insists
        guard.check(wanted, known)
        guard.check(wanted, known)
        self.assertEqual((len(restored), current[(0, 2)]), (1, "chat"))

    def test_sunshine_moving_every_role_is_never_undone(self):
        known = {"game", "stream", "gone"}
        current = {(0, 0): "game", (0, 1): "game", (0, 2): "game"}
        restore = Mock()
        guard = dualsense.SoundGuard(lambda: (dict(current), known - {"gone"}), restore)
        wanted = dict(current)
        for role in range(3):  # in the order Sunshine uses, with a check in between each
            current[(0, role)] = "stream"
            guard.check(wanted, known)
        self.assertEqual(set(wanted.values()), {"stream"})
        guard.check(dict(current) | {(0, 2): "gone"}, known)  # the earlier device was unplugged
        restore.assert_not_called()

    def test_it_watches_for_a_while_and_stops(self):
        reads = []

        def read():
            reads.append(1)
            return {(0, 0): "new" if len(reads) > 1 else "old"}, {"old"}
        restore = Mock()
        guard = dualsense.SoundGuard(read, restore, seconds=5, pause=0.01)
        guard.begin()
        self.assertTrue(until(lambda: restore.called))
        guard.end()
        time.sleep(0.05)
        count = len(reads)
        time.sleep(0.05)
        self.assertEqual(len(reads), count)
        self.assertEqual(restore.call_args.args, ({(0, 0): "old"},))

    def test_unreadable_devices_do_not_stop_the_controller(self):
        with self.assertLogs(dualsense.LOGGER, "WARNING"):
            dualsense.SoundGuard(Mock(side_effect=RuntimeError("no audio")), Mock()).begin()


class PhoneSessionTests(unittest.TestCase):
    def test_states_merge_and_old_sound_is_dropped(self):
        session = dualsense.PhoneSession(lambda: None)
        session.output(virtual.ControllerOutput(rumble_low=1))
        session.output(virtual.ControllerOutput(rumble_low=2))
        for value in range(20):  # 200 ms of haptics: only the newest 100 ms stay
            session.sound(virtual.HAPTICS_KIND, array("h", [value] * 960))
        session.sound(virtual.SPEAKER_KIND, array("h", [7, 7]), True)
        state, messages = session.take()
        self.assertEqual(state.rumble_low, 2)
        self.assertEqual([message[2] for message in messages[:-1]], list(range(10, 20)))
        self.assertEqual(messages[-1], b"\x04\x01\x07\0\x07\0")
        self.assertEqual(session.take(), (None, []))

    def test_unwanted_sound_is_not_kept(self):
        session = dualsense.PhoneSession(lambda: None, haptics=False, speaker=False)
        session.sound(virtual.HAPTICS_KIND, array("h", [1, 1]))
        session.sound(virtual.SPEAKER_KIND, array("h", [1, 1]))
        self.assertEqual(session.take(), (None, []))


class FakeDriver:
    """usbip-win2's part: connects to the USB/IP server and configures the device like Windows."""

    def __init__(self, configure=True):
        self.configure, self.calls, self.clients = configure, [], []

    def attach(self, tcp_port):
        self.calls.append("attach")
        client = UsbIpClient(tcp_port)
        self.clients.append(client)
        assert client.attach() is not None
        if self.configure:
            client.control(0x00, 0x09, 1, 0)
        return len(self.clients)

    def detach(self, hub_port):
        self.calls.append("detach")
        self.clients[hub_port - 1].close()

    def forget(self, tcp_port):
        self.calls.append("forget")


class HostCase(unittest.TestCase):
    grace = 0.3

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.store = orbit_settings.SettingsStore(Path(folder.name) / "settings.json")
        self.driver = FakeDriver()
        self.state = READY
        self.host = self.make_host()

    def make_host(self, **options):
        host = dualsense.DualSenseHost(self.driver, lambda: self.state, Mock(), grace=self.grace, configure_seconds=1,
                                       store=lambda: self.store, **options)
        self.addCleanup(host.close)
        return host

    def session(self):
        return dualsense.PhoneSession(lambda: None)


class HostTests(HostCase):
    def test_a_missing_driver(self):
        self.state = dualsense.DriverState()
        with self.assertRaises(dualsense.DualSenseError) as caught:
            self.host.begin(self.session())
        self.assertEqual((caught.exception.code, caught.exception.close_code), ("driverMissing", 4001))
        self.assertEqual(self.driver.calls, [])

    def test_one_controller_from_plug_to_unplug(self):
        session = self.session()
        self.assertEqual(self.host.begin(session), "0.9.8.1")
        self.assertTrue(self.host.active and self.host.serves(session))
        self.assertIsInstance(self.store.get("dualsense")["port"], int)
        client = self.driver.clients[0]
        self.host.push(session, virtual.ControllerInput(sticks=(9, 9, 9, 9)))
        client.send(virtual.EP_HID_IN, True, length=64)
        self.assertEqual(client.answer(True)[3][1], 9)
        client.send(virtual.EP_HID_OUT, False, data=output_report(0x01, left_motor=5))
        client.answer(False)
        client.send(virtual.EP_AUDIO_OUT, False, data=sound(480), iso=[384] * 10)
        client.answer(False)
        state, messages = session.take()
        self.assertEqual((state.rumble_low, sorted(message[0] for message in messages)), (5 * 257, [3, 4]))
        self.host.end(session, clean=True)
        self.assertEqual(self.driver.calls, ["attach", "detach", "forget"])
        self.assertFalse(self.host.active)
        self.assertIsNone(self.store.get("dualsense"))

    def test_a_lost_connection_keeps_the_controller_for_a_moment(self):
        first, second = self.session(), self.session()
        self.host.begin(first)
        self.host.end(first, clean=False)
        self.assertNotIn("detach", self.driver.calls)
        self.host.begin(second)
        time.sleep(self.grace * 1.5)
        self.assertEqual(self.driver.calls.count("attach"), 1)
        self.assertTrue(self.host.serves(second))
        self.host.end(second, clean=False)
        self.assertTrue(until(lambda: "detach" in self.driver.calls))
        self.assertFalse(self.host.serves(second))

    def test_a_newer_phone_takes_over(self):
        first, second = self.session(), self.session()
        self.host.begin(first)
        self.host.begin(second)
        self.assertEqual(first.error.code, "replaced")
        self.host.end(first, clean=True)  # the older connection closing changes nothing
        self.assertTrue(self.host.serves(second))
        self.assertEqual(self.driver.calls, ["attach"])

    def test_windows_that_never_finishes(self):
        self.driver.configure = False
        session = self.session()
        with self.assertRaises(dualsense.DualSenseError):
            self.host.begin(session)
        self.assertEqual(self.driver.calls, ["attach", "detach", "forget"])
        self.assertFalse(self.host.active)
        self.driver.configure = True
        self.host.begin(session)
        self.assertTrue(self.host.serves(session))

    def test_a_controller_windows_dropped_is_plugged_in_again(self):
        session = self.session()
        self.host.begin(session)
        self.driver.clients[0].close()
        self.assertTrue(until(lambda: not self.host.serves(session)))
        self.host.end(session, clean=False)
        again = self.session()
        self.host.begin(again)
        self.assertTrue(self.host.serves(again))
        self.assertEqual(self.driver.calls.count("attach"), 2)

    def test_a_leftover_from_a_crash_is_forgotten_first(self):
        self.store.replace("dualsense", {"port": 50999})
        self.host.begin(self.session())
        self.assertEqual(self.driver.calls, ["forget", "attach"])

    def test_the_end_of_the_program(self):
        session = self.session()
        self.host.begin(session)
        self.host.close()
        self.assertEqual((session.error.code, self.driver.calls[-2:]), ("unplugged", ["detach", "forget"]))
        self.host.close()

    def test_removing_the_driver_waits_for_players_but_not_for_leftovers(self):
        session = self.session()
        self.host.begin(session)
        with self.assertRaises(webcam.InstallError):
            self.host.require_unused()
        self.host.end(session, clean=False)
        self.host.require_unused()
        self.assertIn("detach", self.driver.calls)


class FakeDeviceTree:
    """cfgmgr32 with one gamepad bus and the controllers on it."""

    BUS, FIRST = 100, 200

    def __init__(self, controllers=0, driver=True):
        self.controllers, self.name = controllers, "ROOT\\SYSTEM\\0002\0\0" if driver else "\0"

        class Function:  # ctypes functions carry argtypes and restype
            def __init__(self, body):
                self.body = body

            def __call__(self, *arguments):
                return self.body(*arguments)

        for name in ("CM_Get_Device_ID_List_SizeW", "CM_Get_Device_ID_ListW", "CM_Locate_DevNodeW", "CM_Get_Child",
                     "CM_Get_Sibling"):
            setattr(self, name, Function(getattr(self, name.lower())))

    def cm_get_device_id_list_sizew(self, size, service, flags):
        assert (service, flags) == ("ViGEmBus", 0x102)
        size._obj.value = len(self.name)
        return 0

    def cm_get_device_id_listw(self, service, names, size, flags):
        for index, character in enumerate(self.name):
            names[index] = character
        return 0

    def cm_locate_devnodew(self, node, name, flags):
        node._obj.value = self.BUS
        return 0 if name == "ROOT\\SYSTEM\\0002" else 13

    def cm_get_child(self, node, parent, flags):
        node._obj.value = self.FIRST
        return 0 if parent == self.BUS and self.controllers else 13

    def cm_get_sibling(self, node, before, flags):
        node._obj.value = before + 1
        return 0 if before + 1 < self.FIRST + self.controllers else 13


class LeftoverTests(unittest.TestCase):
    def test_controllers_on_sunshines_bus_are_counted(self):
        for controllers in (0, 1, 3):
            self.assertEqual(dualsense.software_gamepads(FakeDeviceTree(controllers)), controllers)
        self.assertEqual(dualsense.software_gamepads(FakeDeviceTree(2, driver=False)), 0)
        with self.assertLogs(dualsense.LOGGER, "ERROR"):
            self.assertEqual(dualsense.software_gamepads(object()), 0)

    def test_they_are_leftovers_only_when_surely_nobody_streams(self):
        self.assertEqual([dualsense.leftover_gamepads(lambda: streaming, lambda: 2) for streaming in (False, True, None)],
                         [2, 0, 0])
        streaming = Mock(return_value=False)
        self.assertEqual(dualsense.leftover_gamepads(streaming, lambda: 0), 0)
        streaming.assert_not_called()  # looking for a stream costs more than counting


def make_app(host, installer, state=lambda: READY, boot=False, windows=True, streaming=lambda: None, gamepads=lambda: 0):
    app = FastAPI()

    def verify(authorization: str = Header(None)):
        if authorization != f"Bearer {TOKEN}":
            raise HTTPException(status_code=401, detail="Invalid Orbit token")

    def require_https(request: Request):
        if request.url.scheme != "https":
            raise HTTPException(status_code=426, detail="Needs HTTPS")

    def require_windows():
        if not windows:
            raise HTTPException(status_code=501, detail="PC controls require Windows")
    app.include_router(dualsense.create_dualsense_router(
        verify, require_https, require_windows, lambda header: header == f"Bearer {TOKEN}", boot_mode=lambda: boot,
        host=host, installer=installer, state=state, warning=lambda: None, streaming=streaming, gamepads=gamepads))
    return app


def moment(buttons=0, x=128):
    return struct.pack("<BBI6B4H6hIBB", 1, 0, buttons, 0, 0, x, 128, 128, 128, 0, 0, 0, 0, 0, 0, 0, 0, 8192, 0, 0, 90, 0)


class SocketTests(HostCase):
    HEADERS = {"Authorization": f"Bearer {TOKEN}"}
    HELLO = {"version": 1, "haptics": True, "speaker": True}

    def client(self, **options):
        client = TestClient(make_app(self.host, dualsense.DriverInstaller(), **options), base_url="https://testserver")
        self.addCleanup(client.close)
        return client

    def connect(self, client=None, headers=None, path="wss://testserver/ws/dualsense"):
        return (client or self.client()).websocket_connect(path, headers=self.HEADERS if headers is None else headers)

    def refused(self, socket):
        answer = socket.receive_json()
        with self.assertRaises(WebSocketDisconnect) as caught:
            socket.receive_json()
        return answer["code"], caught.exception.code

    def test_only_with_the_token_in_the_header_and_over_tls(self):
        for headers, path in (({}, "wss://testserver/ws/dualsense"), ({"Authorization": "Bearer no"}, "wss://testserver/ws/dualsense"),
                              (self.HEADERS, f"wss://testserver/ws/dualsense?token={TOKEN}"),
                              (self.HEADERS, "ws://testserver/ws/dualsense")):
            with self.subTest(path=path, headers=bool(headers)), self.assertRaises(WebSocketDisconnect) as caught:
                with self.connect(headers=headers, path=path):
                    pass
            self.assertEqual(caught.exception.code, 1008)
        self.assertEqual(self.driver.calls, [])

    def test_the_hello_is_checked(self):
        for hello in ("nonsense", "[]", '{"version": 2}', '{"version": 1, "haptics": "yes"}', "x" * 2000):
            with self.subTest(hello=hello[:20]), self.connect() as socket:
                socket.send_text(hello)
                self.assertEqual(self.refused(socket), ("badHello", 1008))

    def test_reasons_it_cannot_start(self):
        with self.connect(self.client(boot=True)) as socket:
            self.assertEqual(self.refused(socket), ("unsupported", 4004))
        with self.connect(self.client(windows=False)) as socket:
            self.assertEqual(self.refused(socket), ("unsupported", 4004))
        self.state = dualsense.DriverState()
        with self.connect() as socket:
            socket.send_json(self.HELLO)
            self.assertEqual(self.refused(socket), ("driverMissing", 4001))

    def test_a_whole_game(self):
        with self.connect() as socket:
            socket.send_json(self.HELLO)
            self.assertEqual(socket.receive_json(), {"ready": True, "name": "DualSense Wireless Controller", "driver": "0.9.8.1"})
            first = socket.receive_bytes()
            self.assertEqual((first[0], len(first)), (2, 33))
            usb = self.driver.clients[0]
            socket.send_bytes(moment(virtual.BUTTONS["cross"], x=3))
            usb.send(virtual.EP_HID_IN, True, length=64)
            report = usb.answer(True)[3]
            self.assertEqual((report[1], report[8]), (3, 0x28))
            weapon = bytes([0x25, 0x04, 0x01, 0x07]) + bytes(7)
            usb.send(virtual.EP_HID_OUT, False, data=output_report(0x04, right_trigger=weapon))
            usb.answer(False)
            state = socket.receive_bytes()
            self.assertEqual((state[0], state[17:28]), (2, weapon))
            usb.send(virtual.EP_AUDIO_OUT, False, data=sound(480), iso=[384] * 10)
            usb.answer(False)
            messages = {}
            while len(messages) < 2:
                message = socket.receive_bytes()
                if message[0] in (3, 4):
                    messages[message[0]] = message
            self.assertEqual((len(messages[3]), messages[3][1], messages[4][1]), (2 + 1920, 0, 1))
        self.assertTrue(until(lambda: "detach" in self.driver.calls))  # closed with 1000: at once

    def test_a_silent_phone_lets_go_and_the_state_repeats(self):
        with patch.object(dualsense, "SILENT_SECONDS", 0.2), patch.object(dualsense, "TICK_SECONDS", 0.05), \
             patch.object(dualsense, "STATE_REPEAT_SECONDS", 0.1), self.connect() as socket:
            socket.send_json(self.HELLO)
            socket.receive_json()
            socket.send_bytes(moment(virtual.BUTTONS["cross"]))
            usb = self.driver.clients[0]
            usb.send(virtual.EP_HID_IN, True, length=64)
            self.assertEqual(usb.answer(True)[3][8] >> 4, 2)
            usb.send(virtual.EP_HID_IN, True, length=64)
            self.assertEqual(usb.answer(True)[3][8] >> 4, 0)
            self.assertEqual({socket.receive_bytes()[0] for _ in range(3)}, {2})

    def test_a_bad_message_and_an_unplugged_controller(self):
        with self.connect() as socket:
            socket.send_json(self.HELLO)
            socket.receive_json()
            socket.receive_bytes()
            socket.send_bytes(b"\x01\x02")
            self.assertEqual(self.refused(socket), ("badInput", 1003))
        with self.connect() as socket:
            socket.send_json(self.HELLO)
            socket.receive_json()
            socket.receive_bytes()
            self.driver.clients[-1].close()
            self.assertEqual(self.refused(socket), ("unplugged", 4003))


class RouteTests(HostCase):
    HEADERS = {"Authorization": f"Bearer {TOKEN}"}

    def client(self, installer=None, **options):
        client = TestClient(make_app(self.host, installer or dualsense.DriverInstaller(Mock(return_value="installed")), **options),
                            base_url="https://testserver", headers=self.HEADERS)
        self.addCleanup(client.close)
        return client

    def test_status(self):
        body = self.client().get("/api/dualsense").json()
        self.assertEqual({key: body[key] for key in ("supported", "installed", "ready", "needsRestart", "needsUpdate",
                                                     "active", "reason", "installing", "installStage")},
                         {"supported": True, "installed": True, "ready": True, "needsRestart": False, "needsUpdate": False,
                          "active": False, "reason": None, "installing": False, "installStage": None})
        body = self.client(boot=True).get("/api/dualsense").json()
        self.assertEqual((body["ready"], body["reason"]), (False, dualsense.NOT_SIGNED_IN))
        self.assertEqual(self.client(windows=False).get("/api/dualsense").status_code, 501)
        for streaming, leftover in ((False, 2), (True, 0), (None, 0)):
            client = self.client(streaming=lambda: streaming, gamepads=lambda: 2)
            self.assertEqual(client.get("/api/dualsense").json()["leftoverControllers"], leftover)

    def test_install_waits_joins_and_reports(self):
        self.assertEqual(self.client().post("/api/dualsense/install").json()["status"], "installed")
        self.assertEqual(self.client(boot=True).post("/api/dualsense/install").status_code, 409)
        gate = threading.Event()
        installer = dualsense.DriverInstaller(lambda progress: (progress("waitingForApproval"), gate.wait(5), "installed")[-1])
        client = self.client(installer)
        with patch.object(webcam, "INSTALL_WAIT_SECONDS", 0.05):
            answer = client.post("/api/dualsense/install")
            self.assertEqual((answer.status_code, answer.json()["status"], answer.json()["installing"],
                              answer.json()["installStage"]), (202, "waitingForApproval", True, "waitingForApproval"))
            self.assertEqual(client.post("/api/dualsense/uninstall").status_code, 409)
        gate.set()
        self.assertTrue(until(lambda: not client.get("/api/dualsense").json()["installing"]))

    def test_a_declined_prompt(self):
        client = self.client(dualsense.DriverInstaller(Mock(side_effect=webcam.InstallError(403, "Declined."))))
        answer = client.post("/api/dualsense/install")
        self.assertEqual((answer.status_code, answer.json()["detail"]), (403, "Declined."))
        self.assertEqual(client.get("/api/dualsense").json()["installError"], "Declined.")


if __name__ == "__main__":
    unittest.main()
