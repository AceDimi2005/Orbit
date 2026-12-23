"""The phone's DualSense as a wired DualSense on the PC: adaptive triggers and haptics in streamed games.

Sunshine gives games a virtual controller without a sound device, so games never send it haptics.
While a phone or Mac streams, Orbit plugs in its own software DualSense (orbit_virtual_dualsense.py)
and the controller in the user's hands talks to it over one WebSocket: buttons, sticks and motion go
to the PC; trigger effects, rumble, light, haptics and speaker sound come back.

Windows can plug in a software USB device only through a driver. Orbit uses usbip-win2 by Vadym
Hrynchyshyn (https://github.com/vadimgrn/usbip-win2, BSD-2-Clause), signed by Microsoft. It is not
part of Orbit: POST /api/dualsense/install downloads the release pinned below from its GitHub page,
checks its SHA-256, and runs it through ONE Windows administrator prompt. The elevated script checks
the hash again on bytes it read itself and runs a copy only administrators could have changed.
POST /api/dualsense/uninstall runs the driver's own uninstaller, also through one prompt.

HTTP contract (main token; HTTPS port only, 426 over HTTP; 501 when not Windows):

GET /api/dualsense -> 200
    {"supported": bool,      this Windows can run the driver
     "installed": bool, "version": "0.9.8.1" | null,
     "ready": bool,          the driver runs: a stream can use it now
     "needsRestart": bool,   installed, but Windows has to restart before the driver runs
     "needsUpdate": bool,    an older driver than Orbit needs
     "active": bool,         a phone's controller is plugged in now
     "leftoverControllers": int,  controllers Sunshine still shows Windows although nobody streams: it keeps
                             them for a device that comes back, and games may listen to one of them instead of the
                             DualSense. Ending Sunshine's session removes them. 0 while somebody streams.
     "reason": str | null,   plain-words reason it cannot be used now; null when ready
     "warning": str | null,  plain words about anti-cheat software on this PC that may object
     "installing": bool, "uninstalling": bool,
     "installStage": null | "preparing" | "downloading" | "waitingForApproval" | "installing" | "verifying",
     "installError": str | null,
     "driverName": "usbip-win2", "driverVersion": "0.9.8.1", "driverPage": "https://github.com/…"}

POST /api/dualsense/install, POST /api/dualsense/uninstall (no body). Wait up to 90 s, so give the
request a 120 s timeout:
    200 {"status": "installed" | "alreadyInstalled" | "uninstalled" | "notInstalled", ...the GET fields}
    202 {"status": "waitingForApproval", ...the GET fields}: still running; poll GET until
        "installing"/"uninstalling" is false, then read "ready"/"installError". Another POST joins it.
    403 the prompt was declined; 409 unsupported Windows, not signed in, a controller in use, or the
        other operation is running; 503 it failed. Errors are {"detail": "<plain sentence>"}.

WS /ws/dualsense (wss on the TLS port only; `Authorization: Bearer <main token>` header):
    client -> text hello {"version": 1, "haptics": bool, "speaker": bool} within 10 s
    agent  -> text {"ready": true, "name": "DualSense Wireless Controller", "driver": "0.9.8.1"}
              once Windows accepted the controller (usually 1-3 s)
    client -> binary input, 38 bytes little-endian (orbit_virtual_dualsense._INPUT): on every change
              and at least every 250 ms. After 1.5 s without one, every button is let go.
    agent  -> binary, first byte = kind:
              2  the controller's whole state, 33 bytes (_STATE): on change and every second
              3  haptics: [3, 0] + int16 little-endian stereo (left, right actuator), 48 kHz
              4  speaker: [4, flags] + int16 little-endian stereo, 48 kHz; flags 1 = a new sound starts
              Silence is not sent. When the network is slow, states are merged and old sound dropped.
    agent  -> text {"error": "<plain sentence>", "code": "<code>"} right before it closes:
              1008 badHello, 1003 badInput, 4001 driverMissing, 4002 replaced (a newer connection took
              over), 4003 unplugged, 4004 unsupported (not Windows, nobody signed in), 1011 internal.
    One controller at a time. Close with code 1000 to unplug it at once; after a lost connection it
    stays plugged in for 10 s with everything released, so a short dropout does not interrupt a game.
"""
import asyncio
import collections
import concurrent.futures
import ctypes
from dataclasses import dataclass
import hashlib
import json
import logging
import os
from pathlib import Path
import re
import subprocess
import sys
import threading
import time

from fastapi import APIRouter, Depends, HTTPException, Response, WebSocket, WebSocketDisconnect
from fastapi.responses import JSONResponse

import orbit_notify
import orbit_settings
import orbit_virtual_dualsense as virtual
import orbit_webcam
from orbit_webcam import InstallError, ps_quote

LOGGER = logging.getLogger("orbit.dualsense")

# The driver this version of Orbit installs --------------------------------------------------------

DRIVER_NAME = "usbip-win2"
DRIVER_VERSION = "0.9.8.1"
DRIVER_PAGE = "https://github.com/vadimgrn/usbip-win2"
INSTALLER_NAME = f"USBip-{DRIVER_VERSION}-x64.exe"
INSTALLER_URL = f"{DRIVER_PAGE}/releases/download/v.{DRIVER_VERSION}/{INSTALLER_NAME}"
INSTALLER_BYTES = 26_083_632
INSTALLER_SHA256 = "38cad6d4432b52d5bb9409d9ad03b72fdffc4ada4cd3a48fbeca1a2752a8518a"
MINIMUM_VERSION = (0, 9, 8, 1)
MINIMUM_WINDOWS_BUILD = 18362  # Windows 10 1903
UNINSTALL_KEY = r"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{199505b0-b93d-4521-a8c7-897818e0205a}_is1"
SERVICES_KEY = r"SYSTEM\CurrentControlSet\Services"
# Present while the driver's virtual USB controller runs (userspace/libusbip in usbip-win2).
DEVICE_INTERFACE = "{b4030c06-dc5f-4fcc-87eb-e5515a0935c0}"
# /NORESTART: its installer would otherwise restart Windows. Compact: no driver debugging symbols.
INSTALLER_ARGUMENTS = "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /NOCLOSEAPPLICATIONS /TYPE=compact /TASKS=vcredist"
UNINSTALLER_ARGUMENTS = "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART"
INSTALLER_SECONDS = 300
ELEVATED_SECONDS = 480.0  # a restore point can take a minute on top of the installer
READY_SECONDS = 20.0
# Kernel anti-cheat known to block drivers like this one (FACEIT lists other USB-over-network drivers).
ANTI_CHEAT_SERVICES = {"FACEIT": "FACEIT Anti-Cheat"}

NOT_SIGNED_IN = "Sign in to Windows on the PC first. The DualSense works on the signed-in desktop."
UNSUPPORTED_WINDOWS = "The DualSense driver needs 64-bit Windows 10 version 1903 or newer on an Intel or AMD PC."
NOT_INSTALLED = "The DualSense driver is not installed on this PC."
NEEDS_UPDATE = "The DualSense driver on this PC is too old. Install the current one from Orbit."
NEEDS_RESTART = "Restart the PC to finish installing the DualSense driver."
IN_USE = "A controller is using the DualSense driver right now. End the stream, then try again."

HELLO_SECONDS = 10.0
MAX_HELLO_CHARS = 1024
CONFIGURE_SECONDS = 8.0
GRACE_SECONDS = 10.0
SILENT_SECONDS = 1.5
STATE_REPEAT_SECONDS = 1.0
TICK_SECONDS = 0.25
MAX_QUEUED_SOUND_SECONDS = 0.1
AUDIO_GUARD_SECONDS = 12.0

CLOSE_BAD_INPUT = 1003
CLOSE_POLICY = 1008
CLOSE_INTERNAL = 1011
CLOSE_DRIVER_MISSING, CLOSE_REPLACED, CLOSE_UNPLUGGED, CLOSE_UNSUPPORTED = 4001, 4002, 4003, 4004


class DualSenseError(Exception):
    def __init__(self, code, message, close_code):
        super().__init__(message)
        self.code, self.message, self.close_code = code, message, close_code


# The driver on this PC --------------------------------------------------------------------------------

@dataclass(frozen=True)
class DriverState:
    supported: bool = True
    installed: bool = False
    version: str | None = None
    current: bool = False
    present: bool = False  # Windows runs the driver's virtual USB controller

    @property
    def ready(self):
        return self.supported and self.installed and self.current and self.present

    @property
    def needs_update(self):
        return self.installed and not self.current

    @property
    def needs_restart(self):
        return self.installed and self.current and not self.present

    @property
    def reason(self):
        if not self.supported:
            return UNSUPPORTED_WINDOWS
        if not self.installed:
            return NOT_INSTALLED
        if self.needs_update:
            return NEEDS_UPDATE
        return NEEDS_RESTART if self.needs_restart else None


def version_numbers(text):
    match = re.match(r"\s*v?\.?(\d+(?:\.\d+)*)", text) if isinstance(text, str) else None
    return tuple(int(part) for part in match.group(1).split(".")) if match else ()


def driver_folder():
    return orbit_webcam.program_files() / "USBip"


def driver_program():
    return driver_folder() / "usbip.exe"


class _Guid(ctypes.Structure):
    _fields_ = [("a", ctypes.c_uint32), ("b", ctypes.c_uint16), ("c", ctypes.c_uint16), ("d", ctypes.c_ubyte * 8)]


def _device_present():
    """Whether the driver's device interface is there now (cfgmgr32, no administrator rights)."""
    try:
        import uuid
        guid = _Guid.from_buffer_copy(uuid.UUID(DEVICE_INTERFACE).bytes_le)
        size = ctypes.c_uint32(0)
        query = ctypes.WinDLL("cfgmgr32").CM_Get_Device_Interface_List_SizeW
        query.argtypes = [ctypes.POINTER(ctypes.c_uint32), ctypes.POINTER(_Guid), ctypes.c_wchar_p, ctypes.c_uint32]
        query.restype = ctypes.c_uint32
        return query(ctypes.byref(size), ctypes.byref(guid), None, 0) == 0 and size.value > 1  # 0: present ones only
    except Exception:
        LOGGER.exception("The DualSense driver's device could not be looked up")
        return False


def windows_supported():
    if orbit_webcam.native_machine() != "x64":
        return False
    version = getattr(sys, "getwindowsversion", None)
    return version is None or version().build >= MINIMUM_WINDOWS_BUILD


def driver_state(registry=None, present=None):
    supported = windows_supported()
    if not supported or not driver_program().is_file():
        return DriverState(supported=supported)
    version = orbit_webcam._read_value(registry or orbit_webcam.winreg, UNINSTALL_KEY, "DisplayVersion",
                                       orbit_webcam.KEY_WOW64_64KEY)
    version = version.strip() if isinstance(version, str) and version_numbers(version) else None
    current = version_numbers(version) >= MINIMUM_VERSION
    return DriverState(installed=True, version=version, current=current,
                       present=current and bool((present or _device_present)()))


# Controllers of earlier streams -------------------------------------------------------------------------

GAMEPAD_BUS_SERVICE = "ViGEmBus"  # the driver behind Sunshine's controllers
CM_GETIDLIST_FILTER_SERVICE, CM_GETIDLIST_FILTER_PRESENT = 0x2, 0x100


def software_gamepads(cfgmgr=None):
    """How many controllers Sunshine's gamepad driver shows Windows now (no administrator rights)."""
    try:
        cfgmgr = cfgmgr or ctypes.WinDLL("cfgmgr32")
        number, text, flags = ctypes.c_uint32, ctypes.c_wchar_p, ctypes.c_uint32
        def call(name, *types):
            function = getattr(cfgmgr, name)
            function.argtypes, function.restype = list(types), ctypes.c_uint32
            return function
        list_size = call("CM_Get_Device_ID_List_SizeW", ctypes.POINTER(number), text, flags)
        list_buses = call("CM_Get_Device_ID_ListW", text, ctypes.c_void_p, number, flags)
        locate = call("CM_Locate_DevNodeW", ctypes.POINTER(number), text, flags)
        first_child = call("CM_Get_Child", ctypes.POINTER(number), number, flags)
        next_sibling = call("CM_Get_Sibling", ctypes.POINTER(number), number, flags)
        wanted, size = CM_GETIDLIST_FILTER_SERVICE | CM_GETIDLIST_FILTER_PRESENT, number(0)
        if list_size(ctypes.byref(size), GAMEPAD_BUS_SERVICE, wanted) != 0 or size.value < 2:
            return 0  # no such driver
        names = ctypes.create_unicode_buffer(size.value)
        if list_buses(GAMEPAD_BUS_SERVICE, names, size.value, wanted) != 0:
            return 0
        found = 0
        for bus in filter(None, names[:].split("\0")):
            parent, node = number(0), number(0)
            if locate(ctypes.byref(parent), bus, 0) != 0 or first_child(ctypes.byref(node), parent.value, 0) != 0:
                continue
            while found < 64:
                found += 1
                following = number(0)
                if next_sibling(ctypes.byref(following), node.value, 0) != 0:
                    break
                node = following
        return found
    except Exception:
        LOGGER.exception("Sunshine's controllers could not be counted")
        return 0


def leftover_gamepads(streaming, count=software_gamepads):
    """Those left from an earlier stream. `streaming()`: True, False, or None when nobody can tell."""
    found = count()
    return found if found and streaming() is False else 0


def anti_cheat_warning(registry=None):
    names = [name for service, name in ANTI_CHEAT_SERVICES.items()
             if orbit_webcam._read_value(registry or orbit_webcam.winreg, SERVICES_KEY + "\\" + service, "Type",
                                         orbit_webcam.KEY_WOW64_64KEY) is not None]
    if not names:
        return None
    return (f"{' and '.join(names)} is on this PC. It blocks some drivers of this kind, so its games may refuse to "
            "start while the DualSense driver is installed. You can remove the driver from here at any time.")


class UsbIpDriver:
    """Plugs a USB/IP device on this PC in and out with the driver's own command, usbip.exe."""

    LOCATION = ("-r", "127.0.0.1", "-b", virtual.BUSID)

    def __init__(self, program=driver_program, run=subprocess.run):
        self._program, self._run = program, run

    def _command(self, *arguments, timeout=15.0):
        flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
        try:
            done = self._run([str(self._program()), *arguments], capture_output=True, text=True, errors="replace",
                             stdin=subprocess.DEVNULL, timeout=timeout, creationflags=flags)
        except (OSError, subprocess.SubprocessError) as error:
            raise DualSenseError("internal", "The DualSense driver on the PC did not answer. Restart the PC and try "
                                             "again.", CLOSE_INTERNAL) from error
        if done.returncode != 0:
            LOGGER.warning("usbip %s failed (%s): %s", arguments, done.returncode, (done.stderr or done.stdout).strip()[:500])
        return done

    def attach(self, tcp_port):
        """The hub port Windows plugged the device into."""
        done = self._command("-t", str(tcp_port), "attach", *self.LOCATION, "--terse", "--once")
        match = re.search(r"^\s*(\d+)\s*$", done.stdout or "", re.MULTILINE)
        if done.returncode != 0 or not match:
            raise DualSenseError("internal", "Windows did not accept the virtual DualSense. Restart the PC and try "
                                             "again.", CLOSE_INTERNAL)
        return int(match.group(1))

    def detach(self, hub_port):
        self._command("detach", "-p", str(hub_port))

    def forget(self, tcp_port):
        """The driver keeps trying to reach a device that vanished (Orbit ended unexpectedly): stop that."""
        self._command("-t", str(tcp_port), "attach", *self.LOCATION, "--stop")


# Setup and removal --------------------------------------------------------------------------------------

def installer_cache():
    from orbit_tls import data_directory
    return data_directory() / "dualsense" / INSTALLER_NAME


def _is_the_installer(data):
    return len(data) == INSTALLER_BYTES and hashlib.sha256(data).hexdigest() == INSTALLER_SHA256


def download_installer(fetch=None):
    """The pinned installer's path in Orbit's data folder; downloaded only when it is not there yet."""
    path = installer_cache()
    try:
        if path.stat().st_size == INSTALLER_BYTES and _is_the_installer(path.read_bytes()):
            return path
    except OSError:
        pass
    if fetch is None:
        import orbit_updater
        fetch = orbit_updater._fetch_bytes
    try:
        data = fetch(INSTALLER_URL, timeout=60, accept="application/octet-stream")
    except Exception as error:
        LOGGER.warning("The DualSense driver could not be downloaded: %s", error)
        raise InstallError(503, "The PC could not download the DualSense driver from GitHub. Check its internet "
                                "connection and try again.") from error
    if not _is_the_installer(data):
        LOGGER.error("The downloaded DualSense driver has an unexpected size or hash (%d bytes)", len(data))
        raise InstallError(503, "The DualSense driver from GitHub is not the file Orbit expects, so nothing was "
                                "installed. Update Orbit PC Companion and try again.")
    orbit_webcam._write_atomically(path, data)
    return path


def install_script(source, folder):
    """The one-line PowerShell script the setup's Windows prompt runs. Exit codes: 0 done; 13 the folder
    could not be created; 14 a folder is a link; 20 a file could not be read or written; 21 the hash did
    not match; 30 the installer did not finish in time; 50-59 the installer's own exit code + 50 (59 =
    other); 90 the script failed.

    Nothing the signed-in user can change is ever run: the bytes are hashed in memory, then written
    to a folder that belongs to administrators."""
    q = ps_quote
    folder = Path(folder)
    program = folder / INSTALLER_NAME
    link = orbit_webcam._is_link("$p")
    cleanup = f"Remove-Item -LiteralPath {q(folder)} -Recurse -Force -ErrorAction SilentlyContinue"
    return "; ".join([
        "trap { exit 90 }",
        "$step = 'orbit-dualsense-install'",
        f"if (Test-Path -LiteralPath {q(folder)}) {{ exit 13 }}",
        f"try {{ [void][IO.Directory]::CreateDirectory({q(folder)}) }} catch {{ exit 13 }}",
        f"foreach ($p in @({q(folder.parent)}, {q(folder)})) {{ if {link} {{ exit 14 }} }}",
        f"$b = $null; try {{ if ((Get-Item -LiteralPath {q(source)} -Force -ErrorAction Stop).Length -eq "
        f"{INSTALLER_BYTES}) {{ $b = [IO.File]::ReadAllBytes({q(source)}) }} }} catch {{ {cleanup}; exit 20 }}",
        f"if ($null -eq $b -or [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($b))"
        f".Replace('-', '') -ne '{INSTALLER_SHA256.upper()}') {{ {cleanup}; exit 21 }}",
        f"try {{ [IO.File]::WriteAllBytes({q(program)}, $b) }} catch {{ {cleanup}; exit 20 }}",
        # Windows makes at most one restore point a day and none when System Protection is off.
        "try { Checkpoint-Computer -Description 'Orbit DualSense driver' -RestorePointType DEVICE_DRIVER_INSTALL "
        "-ErrorAction Stop -WarningAction SilentlyContinue } catch { }",
        f"$i = Start-Process -FilePath {q(program)} -ArgumentList '{INSTALLER_ARGUMENTS}' -WindowStyle Hidden -PassThru",
        "[void]$i.Handle",
        f"if (-not $i.WaitForExit({INSTALLER_SECONDS * 1000})) {{ exit 30 }}",
        "$c = [int]$i.ExitCode",
        cleanup,
        "if ($c -eq 0) { exit 0 }",
        "if ($c -lt 0 -or $c -gt 9) { $c = 9 }",
        "exit (50 + $c)",
    ])


def uninstall_script(program):
    """Runs the driver's uninstaller. It hands over to a copy of itself, so this also waits until the
    driver's program is gone. Exit codes: 0 done; 30 not finished in time; 31 the driver is still
    there; 90 the script failed."""
    q = ps_quote
    uninstaller = Path(program).parent / "unins000.exe"
    return "; ".join([
        "trap { exit 90 }",
        "$step = 'orbit-dualsense-uninstall'",
        f"$i = Start-Process -FilePath {q(uninstaller)} -ArgumentList '{UNINSTALLER_ARGUMENTS}' -WindowStyle Hidden "
        "-PassThru",
        "[void]$i.Handle",
        f"if (-not $i.WaitForExit({INSTALLER_SECONDS * 1000})) {{ exit 30 }}",
        f"for ($n = 0; $n -lt 60; $n++) {{ if (-not (Test-Path -LiteralPath {q(program)})) {{ exit 0 }}; "
        "Start-Sleep -Milliseconds 500 }",
        "exit 31",
    ])


INSTALL_FAILURES = {
    13: "Windows could not create Orbit's folder in Program Files, so nothing was installed. Try again.",
    14: "Orbit's folder in Program Files is a link to another folder, so nothing was installed. Delete that link and "
        "try again.",
    20: "Windows could not copy the DualSense driver's installer. Try again.",
    21: "The DualSense driver's installer changed during setup, so nothing was installed. Try again.",
    30: "The DualSense driver's installer did not finish within 5 minutes. Restart the PC and look again.",
    90: "The DualSense driver setup script failed on the PC. Try again.",
}


def _wait_for(check, seconds, pause=1.0):
    deadline = time.monotonic() + seconds
    while True:
        value = check()
        if value or time.monotonic() >= deadline:
            return value
        time.sleep(pause)


def _layout():
    if not windows_supported():
        raise InstallError(409, UNSUPPORTED_WINDOWS)
    return orbit_webcam.platform_layout()


def install_driver(progress=lambda stage: None, *, elevate=None, fetch=None, state=driver_state,
                   ready_seconds=READY_SECONDS):
    """Returns "installed" or "alreadyInstalled"; raises InstallError. Blocks while the prompt is open.
    "installed" can still need a restart of Windows: the status says so."""
    layout = _layout()
    progress("preparing")
    before = state()
    if before.installed and before.current:
        return "alreadyInstalled"
    progress("downloading")
    source = download_installer(fetch)
    folder = orbit_webcam.orbit_program_files() / f"Driver-{os.urandom(8).hex()}"
    progress("waitingForApproval")
    orbit_notify.notify("Approve the DualSense driver",
                        "Windows asks whether Windows PowerShell may make changes. Choose Yes to install the driver. USB "
                        "devices may disconnect for a few seconds. No prompt? Click the flashing shield in the taskbar.")
    code, timed_out = orbit_webcam._elevate(elevate, layout, install_script(source, folder), "installed",
                                            subject="DualSense driver", timeout=ELEVATED_SECONDS,
                                            approved=lambda: progress("installing"))
    progress("verifying")

    def settled():
        now = state()
        return now if now.ready else None
    after = (_wait_for(settled, ready_seconds) if code == 0 else None) or state()
    if after.installed and after.current:
        if code != 0:
            LOGGER.warning("The DualSense driver setup exited with %s, but the driver is installed", code)
        orbit_notify.notify("DualSense driver installed", NEEDS_RESTART if after.needs_restart else
                            "Streams from Orbit can now use your DualSense's adaptive triggers and haptics.")
        return "installed"
    LOGGER.warning("DualSense driver setup failed: exit %s, timed out %s, state %s", code, timed_out, after)
    if timed_out:
        raise InstallError(503, INSTALL_FAILURES[30])
    if isinstance(code, int) and 50 <= code <= 59:
        raise InstallError(503, f"The DualSense driver's installer stopped with error {code - 50}. Restart the PC and "
                                "try again. Anti-cheat or antivirus software can also block it.")
    raise InstallError(503, INSTALL_FAILURES.get(code, "The DualSense driver was not installed. Try again."))


def uninstall_driver(progress=lambda stage: None, *, elevate=None, state=driver_state, before_removal=None):
    """Returns "uninstalled" or "notInstalled"; raises InstallError. Blocks while the prompt is open."""
    layout = _layout()
    progress("preparing")
    if not state().installed:
        return "notInstalled"
    (before_removal or HOST.require_unused)()
    program = driver_program()
    if not (program.parent / "unins000.exe").is_file():
        raise InstallError(503, "The driver's uninstaller is missing. Remove USBip in Windows Settings → Apps.")
    progress("waitingForApproval")
    orbit_notify.notify("Approve removing the DualSense driver",
                        "Windows asks whether Windows PowerShell may make changes. Choose Yes to remove the driver. No "
                        "prompt on screen? Click the flashing shield in the taskbar.")
    code, timed_out = orbit_webcam._elevate(elevate, layout, uninstall_script(program), "removed",
                                            subject="DualSense driver", timeout=ELEVATED_SECONDS,
                                            approved=lambda: progress("installing"))
    progress("verifying")
    if state().installed:
        LOGGER.warning("DualSense driver removal failed: exit %s, timed out %s", code, timed_out)
        raise InstallError(503, "The DualSense driver is still on the PC. Restart the PC and try again, or remove USBip "
                                "in Windows Settings → Apps.")
    orbit_notify.notify("DualSense driver removed", "Streams use Sunshine's controller again.")
    return "uninstalled"


class DriverInstaller(orbit_webcam.Installer):
    name = "dualsense"
    busy = {"install": "The DualSense driver is being installed on the PC right now. Try again when that finishes.",
            "uninstall": "The DualSense driver is being removed from the PC right now. Try again when that finishes."}
    failed = {"install": "The DualSense driver setup failed on the PC. Try again; agent.log has the details.",
              "uninstall": "Removing the DualSense driver failed on the PC. Try again; agent.log has the details."}

    def _default_runner(self, operation):
        return install_driver if operation == "install" else uninstall_driver


# Windows' default sound devices ------------------------------------------------------------------------

class SoundGuard:
    """The virtual DualSense brings a sound device, and Windows may make a new one the default. That
    would send the PC's sound into the controller, and none into the stream. For a while after the
    controller is plugged in, this puts back the devices that were the default.

    Programs that manage the defaults react to a new device too: SteelSeries Sonar moved only the one
    for calls. That is put back once; a program that insists keeps its choice. Sunshine moves every
    role to one device, calls last, so its choice is never taken for that."""

    CALLS = 2  # ERole.eCommunications

    def __init__(self, read=None, restore=None, seconds=AUDIO_GUARD_SECONDS, pause=1.0):
        self._read, self._restore, self._seconds, self._pause = read, restore, seconds, pause
        self._stop = None
        self._put_back = set()

    def _functions(self):
        if self._read is None:
            import orbit_desktop
            self._read, self._restore = orbit_desktop.audio_defaults, orbit_desktop.restore_audio_defaults
        return self._read, self._restore

    def begin(self):
        """Before plugging in: remembers the defaults and every device that exists."""
        self.end()
        try:
            read, _ = self._functions()
            defaults, known = read()
        except Exception as error:
            LOGGER.warning("The default sound devices could not be read: %s", error)
            return
        self._stop, self._put_back = threading.Event(), set()
        threading.Thread(target=self._watch, args=(self._stop, dict(defaults), frozenset(known)),
                         name="orbit-dualsense-sound", daemon=True).start()

    def end(self):
        if self._stop is not None:
            self._stop.set()
            self._stop = None

    def _watch(self, stop, wanted, known):
        deadline = time.monotonic() + self._seconds
        while not stop.wait(self._pause) and time.monotonic() < deadline:
            try:
                self.check(wanted, known)
            except Exception as error:
                LOGGER.warning("The default sound devices could not be checked: %s", error)

    def check(self, wanted, known):
        read, restore = self._functions()
        defaults, active = read()
        before, changes = dict(wanted), {}
        for role, device in defaults.items():
            if device is None:
                continue
            flow, kind = role
            if device not in known:
                if wanted.get(role):
                    changes[role] = wanted[role]
            elif (kind == self.CALLS and role not in self._put_back and before.get(role) in active
                  and device not in (before[role], defaults.get((flow, 0)))):
                self._put_back.add(role)
                changes[role] = before[role]
            else:
                wanted[role] = device  # changed by the user or by Sunshine meanwhile: keep that
        if changes:
            restore(changes)


# The controller ----------------------------------------------------------------------------------------------

class PhoneSession:
    """What goes back to one phone. USB threads fill it, the socket's sender empties it: states are
    merged into the newest one, and sound that waited too long is dropped."""

    def __init__(self, wake, haptics=True, speaker=True):
        self._wake, self.haptics, self.speaker = wake, haptics, speaker
        self._lock = threading.Lock()
        self._output = None
        self._sound = collections.deque()
        self._queued = {virtual.HAPTICS_KIND: 0, virtual.SPEAKER_KIND: 0}
        self.error = None

    def output(self, state):
        with self._lock:
            self._output = state
        self._wake()

    def sound(self, kind, samples, starts=False):
        if not (self.haptics if kind == virtual.HAPTICS_KIND else self.speaker):
            return
        frames = len(samples) // 2
        with self._lock:
            self._sound.append((kind, virtual.SPEAKER_RESTARTS if starts else 0, samples))
            self._queued[kind] += frames
            while self._queued[kind] > MAX_QUEUED_SOUND_SECONDS * 48000 and self._queued[kind] > frames:
                oldest = next(item for item in self._sound if item[0] == kind)
                self._sound.remove(oldest)
                self._queued[kind] -= len(oldest[2]) // 2
        self._wake()

    def ended(self, error):
        self.error = self.error or error
        self._wake()

    def take(self):
        """(newest state or None, sound messages) since the last call."""
        with self._lock:
            state, self._output = self._output, None
            sound, self._sound = self._sound, collections.deque()
            self._queued = dict.fromkeys(self._queued, 0)
        return state, [virtual.sound_message(*item) for item in sound]


class _FineTimer:
    """Windows wakes threads every 15.6 ms unless a program asks for better; USB sound needs 1 ms."""

    def __init__(self):
        self._active = False

    def _call(self, name):
        try:
            getattr(ctypes.WinDLL("winmm"), name)(1)
        except Exception:
            pass  # not Windows

    def begin(self):
        if not self._active:
            self._active = True
            self._call("timeBeginPeriod")

    def end(self):
        if self._active:
            self._active = False
            self._call("timeEndPeriod")


SETTINGS_SECTION = "dualsense"


class DualSenseHost:
    """Owns the one virtual controller: plugs it in for a phone, hands it over to a newer one, and
    keeps it plugged in briefly when a connection is lost. `begin`, `end` and `close` block while
    Windows works, so call them on a worker thread."""

    def __init__(self, driver=None, state=driver_state, sound_guard=None, grace=GRACE_SECONDS,
                 configure_seconds=CONFIGURE_SECONDS, store=orbit_settings.shared_store):
        self._driver, self._state = driver or UsbIpDriver(), state
        self._sound_guard = sound_guard or SoundGuard()
        self._grace, self._configure_seconds, self._store = grace, configure_seconds, store
        self._operation = threading.Lock()  # plugging in and out, one at a time
        self._lock = threading.Lock()
        self._session = None
        self._timer = None
        self._device = self._server = self._hub_port = None
        self._fine_timer = _FineTimer()

    # For the phone's socket

    def begin(self, session):
        """Makes `session` the controller's owner, with the controller plugged in. DualSenseError."""
        state = self._state()
        if not state.ready:
            raise DualSenseError("driverMissing", state.reason or NOT_INSTALLED, CLOSE_DRIVER_MISSING)
        with self._operation:
            with self._lock:
                previous, self._session = self._session, session
                self._cancel_timer()
                device = self._device
            if previous is not None:
                previous.ended(DualSenseError("replaced", "Another device took over the DualSense on this PC.",
                                              CLOSE_REPLACED))
            try:
                if device is None or not device.configured.is_set():
                    self._unplug()
                    self._plug_in()
                else:
                    device.release_all()
            except BaseException:
                with self._lock:
                    if self._session is session:
                        self._session = None
                raise
            session.output(self._device.output)
        return state.version

    def push(self, session, moment):
        device = self._device_of(session)
        if device is not None:
            device.push_input(moment)

    def release(self, session):
        device = self._device_of(session)
        if device is not None:
            device.release_all()

    def serves(self, session):
        """False once Windows no longer has the controller."""
        device = self._device_of(session)
        return device is not None and device.configured.is_set()

    def end(self, session, clean):
        with self._lock:
            if self._session is not session:
                return
            self._session = None
            device = self._device
            if not clean and device is not None:
                self._cancel_timer()
                self._timer = threading.Timer(self._grace, self._unplug_if_unused)
                self._timer.daemon = True
                self._timer.start()
        if device is not None:
            device.release_all()
        if clean:
            self._unplug_if_unused()

    # For the status, the setup and the end of the program

    @property
    def active(self):
        with self._lock:
            return self._session is not None and self._device is not None

    def require_unused(self):
        """Before the driver is removed: refuses while a phone plays, unplugs a leftover controller."""
        if self.active:
            raise InstallError(409, IN_USE)
        self._unplug_if_unused()

    def close(self):
        with self._lock:
            session, self._session = self._session, None
            self._cancel_timer()
        if session is not None:
            session.ended(DualSenseError("unplugged", "Orbit PC Companion is closing.", CLOSE_UNPLUGGED))
        with self._operation:
            self._unplug()

    # Plugging in and out

    def _device_of(self, session):
        with self._lock:
            return self._device if self._session is session else None

    def _cancel_timer(self):
        if self._timer is not None:
            self._timer.cancel()
            self._timer = None

    def _unplug_if_unused(self):
        with self._operation:
            with self._lock:
                if self._session is not None:
                    return
                self._cancel_timer()
            self._unplug()

    def _remember_port(self, port):
        try:
            if port is None:
                self._store().remove(SETTINGS_SECTION)
            else:
                self._store().replace(SETTINGS_SECTION, {"port": port})
        except Exception:
            LOGGER.exception("The DualSense connection could not be remembered")

    def _forget_leftover(self):
        saved = self._store().get(SETTINGS_SECTION)
        port = saved.get("port") if isinstance(saved, dict) else None
        if isinstance(port, int) and 0 < port < 65536:
            self._driver.forget(port)
            self._remember_port(None)

    def _plug_in(self):
        self._forget_leftover()
        device = virtual.VirtualDualSense(self._on_output, self._on_haptics, self._on_speaker)
        server = virtual.UsbIpServer(device)
        with self._lock:
            self._device, self._server = device, server
        self._sound_guard.begin()
        self._fine_timer.begin()
        self._remember_port(server.port)
        try:
            self._hub_port = self._driver.attach(server.port)
            if not device.configured.wait(self._configure_seconds):
                raise DualSenseError("internal", "Windows did not finish setting up the virtual DualSense. Try again, or "
                                                 "restart the PC.", CLOSE_INTERNAL)
        except BaseException:
            self._unplug()
            raise
        LOGGER.info("Virtual DualSense plugged in (USB port %s)", self._hub_port)

    def _unplug(self):
        with self._lock:
            device, server, hub_port = self._device, self._server, self._hub_port
            self._device = self._server = self._hub_port = None
        if server is None:
            return
        self._sound_guard.end()
        try:
            if hub_port is not None:
                self._driver.detach(hub_port)
        except DualSenseError as error:
            LOGGER.warning("The virtual DualSense was not unplugged cleanly: %s", error.message)
        server.close()
        device.close()
        try:  # without this the driver may keep looking for it
            self._driver.forget(server.port)
            self._remember_port(None)
        except DualSenseError:
            pass
        self._fine_timer.end()
        LOGGER.info("Virtual DualSense unplugged")

    # From the game, on USB threads

    def _current(self):
        with self._lock:
            return self._session

    def _on_output(self, state):
        session = self._current()
        if session is not None:
            session.output(state)

    def _on_haptics(self, samples):
        session = self._current()
        if session is not None:
            session.sound(virtual.HAPTICS_KIND, samples)

    def _on_speaker(self, samples, starts):
        session = self._current()
        if session is not None:
            session.sound(virtual.SPEAKER_KIND, samples, starts)


# HTTP and WebSocket -----------------------------------------------------------------------------------------------

def parse_hello(text):
    """(haptics, speaker) from the phone's first message; ValueError with a sentence otherwise."""
    if not isinstance(text, str) or len(text) > MAX_HELLO_CHARS:
        raise ValueError("Send a short JSON hello first.")
    try:
        hello = json.loads(text)
    except ValueError:
        hello = None
    if not isinstance(hello, dict) or hello.get("version") != 1:
        raise ValueError("This Orbit app and PC Companion do not match. Update both.")
    haptics, speaker = hello.get("haptics", True), hello.get("speaker", True)
    if not isinstance(haptics, bool) or not isinstance(speaker, bool):
        raise ValueError("haptics and speaker must be true or false.")
    return haptics, speaker


async def handle_dualsense_socket(websocket, *, authorized, host, boot_mode=lambda: False, require_windows=None):
    """`WS /ws/dualsense` (see the module docstring)."""
    if (any(name.lower() in orbit_webcam._TOKEN_QUERY_NAMES for name in websocket.query_params.keys())
            or not authorized(websocket.headers.get("authorization")) or websocket.url.scheme != "wss"):
        await websocket.close(code=CLOSE_POLICY)  # tokens never travel in URLs, input never in the clear
        return
    await websocket.accept()
    loop = asyncio.get_running_loop()

    async def fail(code, message, close_code):
        try:
            await websocket.send_text(json.dumps({"error": message, "code": code}, ensure_ascii=False))
            await websocket.close(code=close_code, reason=code)
        except Exception:
            pass  # the phone is gone already

    try:
        if require_windows is not None:
            require_windows()
    except HTTPException as error:
        return await fail("unsupported", str(error.detail), CLOSE_UNSUPPORTED)
    if boot_mode():
        return await fail("unsupported", NOT_SIGNED_IN, CLOSE_UNSUPPORTED)
    try:
        message = await asyncio.wait_for(websocket.receive(), HELLO_SECONDS)
        if message.get("type") == "websocket.disconnect":
            return
        haptics, speaker = parse_hello(message.get("text"))
    except asyncio.TimeoutError:
        return await fail("badHello", "Send a short JSON hello first.", CLOSE_POLICY)
    except ValueError as error:
        return await fail("badHello", str(error), CLOSE_POLICY)

    signal = asyncio.Event()

    def wake():
        try:
            loop.call_soon_threadsafe(signal.set)
        except RuntimeError:
            pass  # the connection's loop is gone already
    session = PhoneSession(wake, haptics, speaker)

    def leave(clean):
        """On its own thread: Windows takes a moment, and a closing connection cannot wait for it."""
        threading.Thread(target=host.end, args=(session, clean), name="orbit-dualsense-end", daemon=True).start()
    begin = asyncio.ensure_future(asyncio.to_thread(host.begin, session))
    try:
        version = await asyncio.shield(begin)
    except DualSenseError as error:
        return await fail(error.code, error.message, error.close_code)
    except asyncio.CancelledError:
        begin.add_done_callback(lambda done: done.cancelled() or done.exception() or leave(True))
        raise
    except Exception:
        LOGGER.exception("The virtual DualSense could not be started")
        return await fail("internal", "The virtual DualSense could not be started on the PC.", CLOSE_INTERNAL)

    clean = False
    heard = {"at": loop.time(), "silent": False}

    async def send_loop():
        latest, sent_at = None, 0.0
        while True:
            try:
                await asyncio.wait_for(signal.wait(), TICK_SECONDS)
            except asyncio.TimeoutError:
                pass
            signal.clear()
            if session.error is not None:
                return await fail(session.error.code, session.error.message, session.error.close_code)
            if not host.serves(session):
                return await fail("unplugged", "Windows unplugged the virtual DualSense.", CLOSE_UNPLUGGED)
            now = loop.time()
            if not heard["silent"] and now - heard["at"] > SILENT_SECONDS:
                heard["silent"] = True
                host.release(session)
            state, sounds = session.take()
            latest = state or latest
            if latest is not None and (state is not None or now - sent_at >= STATE_REPEAT_SECONDS):
                sent_at = now
                await websocket.send_bytes(latest.encode())
            for sound in sounds:
                await websocket.send_bytes(sound)

    async def receive_loop():
        nonlocal clean
        while True:
            message = await websocket.receive()
            if message.get("type") == "websocket.disconnect":
                clean = message.get("code") == 1000
                return
            data = message.get("bytes")
            if data is None:
                continue  # text after the hello is reserved
            try:
                moment = virtual.ControllerInput.parse(data)
            except ValueError as error:
                clean = True
                return await fail("badInput", str(error), CLOSE_BAD_INPUT)
            heard.update(at=loop.time(), silent=False)
            host.push(session, moment)

    tasks = []
    try:
        await websocket.send_text(json.dumps({"ready": True, "name": virtual.PRODUCT_NAME, "driver": version}))
        tasks = [asyncio.create_task(send_loop()), asyncio.create_task(receive_loop())]
        done, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
        for task in done:
            error = task.exception()
            if error is not None and not isinstance(error, (RuntimeError, WebSocketDisconnect, OSError)):
                LOGGER.error("The DualSense connection ended unexpectedly", exc_info=error)
    except (RuntimeError, WebSocketDisconnect, OSError):
        pass  # the phone left before the first message
    finally:
        for task in tasks:
            task.add_done_callback(lambda done: done.cancelled() or done.exception())  # already dealt with
            task.cancel()
        leave(clean)


HOST = DualSenseHost()
INSTALLER = DriverInstaller()


def status_payload(host, installer, boot_mode=False, state=driver_state, warning=anti_cheat_warning,
                   leftovers=lambda: 0):
    """`GET /api/dualsense` (see the module docstring)."""
    driver = state()
    reason = NOT_SIGNED_IN if boot_mode else driver.reason
    return {"supported": driver.supported, "installed": driver.installed, "version": driver.version,
            "ready": driver.ready and not boot_mode, "needsRestart": driver.needs_restart,
            "needsUpdate": driver.needs_update, "active": host.active, "reason": reason, "warning": warning(),
            "leftoverControllers": leftovers(),
            "installing": installer.installing, "uninstalling": installer.uninstalling, "installStage": installer.stage,
            "installError": installer.last_error, "driverName": DRIVER_NAME, "driverVersion": DRIVER_VERSION,
            "driverPage": DRIVER_PAGE}


def create_dualsense_router(verify_control, require_https, require_windows, authorized, boot_mode=lambda: False,
                            host=None, installer=None, state=driver_state, warning=anti_cheat_warning,
                            streaming=lambda: None, gamepads=software_gamepads):
    """`GET /api/dualsense`, `POST /api/dualsense/install`, `POST /api/dualsense/uninstall`, `WS /ws/dualsense`."""
    controller, setup = host or HOST, installer or INSTALLER
    router = APIRouter()
    guards = [Depends(verify_control), Depends(require_https)]

    def payload():
        return status_payload(controller, setup, bool(boot_mode()), state, warning,
                              lambda: leftover_gamepads(streaming, gamepads))

    def run(operation, response):
        require_windows()
        response.headers["Cache-Control"] = "no-store"
        if boot_mode():
            raise HTTPException(status_code=409, detail=NOT_SIGNED_IN)
        try:
            result = setup.start(operation).result(timeout=orbit_webcam.INSTALL_WAIT_SECONDS)
        except concurrent.futures.TimeoutError:
            return JSONResponse(status_code=202, headers={"Cache-Control": "no-store"},
                                content={"status": "waitingForApproval", **payload()})
        except InstallError as error:
            raise HTTPException(status_code=error.status, detail=error.message) from error
        return {"status": result, **payload()}

    @router.get("/api/dualsense", dependencies=guards)
    def dualsense_status(response: Response):
        require_windows()
        response.headers["Cache-Control"] = "no-store"
        return payload()

    @router.post("/api/dualsense/install", dependencies=guards)
    def dualsense_install(response: Response):
        return run("install", response)

    @router.post("/api/dualsense/uninstall", dependencies=guards)
    def dualsense_uninstall(response: Response):
        return run("uninstall", response)

    @router.websocket("/ws/dualsense")
    async def dualsense_socket(websocket: WebSocket):
        await handle_dualsense_socket(websocket, authorized=authorized, host=controller, boot_mode=boot_mode,
                                      require_windows=require_windows)

    return router
