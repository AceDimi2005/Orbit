"""Plugs Orbit's software DualSense into this PC for about 20 seconds and checks it the way a game would.

    <agent venv>\\Scripts\\python.exe tools\\check_dualsense_on_pc.py [agent folder]

Uses its own settings file. Changes nothing else, needs no administrator rights and always unplugs at the end.
"""
import ctypes
import json
import logging
import math
from array import array
from ctypes import wintypes
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import time

AGENT = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).parents[1] / "Orbit-Windows-Agent").resolve()
sys.path.insert(0, str(AGENT))
sys.dont_write_bytecode = True
import orbit_desktop  # noqa: E402
import orbit_dualsense as dualsense  # noqa: E402
import orbit_settings  # noqa: E402
import orbit_virtual_dualsense as virtual  # noqa: E402

logging.basicConfig(level=logging.INFO, format="      %(relativeCreated)6d ms %(name)s: %(message)s")
results = []


def check(ok, what, detail=""):
    results.append(bool(ok))
    print(("PASS  " if ok else "FAIL  ") + what + (f"  [{detail}]" if detail != "" else ""), flush=True)
    return ok


# Windows' HID API ---------------------------------------------------------------------------------------

cfgmgr, kernel, hid, winmm = (ctypes.WinDLL(name, use_last_error=True) for name in ("cfgmgr32", "kernel32", "hid", "winmm"))
kernel.CreateFileW.restype = wintypes.HANDLE
kernel.CreateFileW.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, ctypes.c_void_p, wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE]
kernel.ReadFile.argtypes = kernel.WriteFile.argtypes = [wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(wintypes.DWORD), ctypes.c_void_p]
kernel.CloseHandle.argtypes = [wintypes.HANDLE]
hid.HidD_GetFeature.argtypes = [wintypes.HANDLE, ctypes.c_void_p, wintypes.ULONG]
hid.HidD_GetProductString.argtypes = [wintypes.HANDLE, ctypes.c_void_p, wintypes.ULONG]


def hid_paths():
    import uuid
    guid = dualsense._Guid.from_buffer_copy(uuid.UUID("{4d1e55b2-f16f-11cf-88cb-001111000030}").bytes_le)
    size = wintypes.ULONG(0)
    if cfgmgr.CM_Get_Device_Interface_List_SizeW(ctypes.byref(size), ctypes.byref(guid), None, 0) != 0:
        return []
    buffer = ctypes.create_unicode_buffer(size.value + 1)
    if cfgmgr.CM_Get_Device_Interface_ListW(ctypes.byref(guid), None, buffer, size, 0) != 0:
        return []
    return [path for path in buffer[:size.value].split("\0") if "vid_054c&pid_0ce6" in path.lower()]


def endpoints():
    """{id: name} of the active sound devices with the controller's name."""
    with orbit_desktop._AUDIO_LOCK, orbit_desktop._core_audio() as utilities:
        found = {}
        for flow in orbit_desktop.AUDIO_FLOWS.values():
            for device in utilities.GetAllDevices(data_flow=flow, device_state=1):
                name = getattr(device, "FriendlyName", None) or ""
                if "DualSense" in name or "Wireless Controller" in name:
                    found[device.id] = name
        return found


def until(condition, seconds):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        value = condition()
        if value:
            return value
        time.sleep(0.1)
    return condition()


# The game's sound, through winmm -------------------------------------------------------------------------

class WaveFormat(ctypes.Structure):
    _pack_ = 1
    _fields_ = [("tag", wintypes.WORD), ("channels", wintypes.WORD), ("rate", wintypes.DWORD), ("bytes_per_second", wintypes.DWORD),
                ("align", wintypes.WORD), ("bits", wintypes.WORD), ("size", wintypes.WORD), ("valid", wintypes.WORD),
                ("mask", wintypes.DWORD), ("format", ctypes.c_ubyte * 16)]


class WaveCaps(ctypes.Structure):
    _pack_ = 1
    _fields_ = [("mid", wintypes.WORD), ("pid", wintypes.WORD), ("version", wintypes.DWORD), ("name", ctypes.c_wchar * 32),
                ("formats", wintypes.DWORD), ("channels", wintypes.WORD), ("reserved", wintypes.WORD), ("support", wintypes.DWORD)]


class WaveHeader(ctypes.Structure):
    _fields_ = [("data", ctypes.c_void_p), ("length", wintypes.DWORD), ("recorded", wintypes.DWORD), ("user", ctypes.c_size_t),
                ("flags", wintypes.DWORD), ("loops", wintypes.DWORD), ("next", ctypes.c_void_p), ("reserved", ctypes.c_size_t)]


def play(seconds=2.0):
    """440 Hz on the speaker's channels, 160 Hz on the haptic ones. The winmm error, or None."""
    device = next((index for index in range(winmm.waveOutGetNumDevs())
                   if (caps := WaveCaps()) is not None and winmm.waveOutGetDevCapsW(ctypes.c_size_t(index), ctypes.byref(caps), ctypes.sizeof(caps)) == 0
                   and ("DualSense" in caps.name or "Wireless Controller" in caps.name)), None)
    if device is None:
        return "no winmm device with the controller's name"
    pcm = bytes.fromhex("0100000000001000800000aa00389b71")
    form = WaveFormat(0xFFFE, 4, 48000, 48000 * 8, 8, 16, 22, 16, 0x33, (ctypes.c_ubyte * 16)(*pcm))
    handle = wintypes.HANDLE()
    winmm.waveOutOpen.argtypes = [ctypes.POINTER(wintypes.HANDLE), wintypes.UINT, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_size_t, wintypes.DWORD]
    error = winmm.waveOutOpen(ctypes.byref(handle), device, ctypes.byref(form), 0, 0, 0)
    if error:
        return f"waveOutOpen {error}"
    samples = array("h")
    for frame in range(int(48000 * seconds)):
        voice, shake = int(8000 * math.sin(2 * math.pi * 440 * frame / 48000)), int(12000 * math.sin(2 * math.pi * 160 * frame / 48000))
        samples.extend((voice, voice, shake, shake))
    data = samples.tobytes()
    buffer = ctypes.create_string_buffer(data, len(data))
    header = WaveHeader(ctypes.cast(buffer, ctypes.c_void_p), len(data))
    for name in ("waveOutPrepareHeader", "waveOutWrite", "waveOutUnprepareHeader"):
        getattr(winmm, name).argtypes = [wintypes.HANDLE, ctypes.c_void_p, wintypes.UINT]
    winmm.waveOutClose.argtypes = [wintypes.HANDLE]
    winmm.waveOutPrepareHeader(handle, ctypes.byref(header), ctypes.sizeof(header))
    error = winmm.waveOutWrite(handle, ctypes.byref(header), ctypes.sizeof(header))
    deadline = time.monotonic() + seconds + 3
    while not error and not header.flags & 1 and time.monotonic() < deadline:
        time.sleep(0.02)
    winmm.waveOutUnprepareHeader(handle, ctypes.byref(header), ctypes.sizeof(header))
    winmm.waveOutClose(handle)
    return f"waveOutWrite {error}" if error else None


# -----------------------------------------------------------------------------------------------------------

def usbip_ports():
    done = subprocess.run([str(dualsense.driver_program()), "port"], capture_output=True, text=True, timeout=15,
                          creationflags=subprocess.CREATE_NO_WINDOW)
    return (done.stdout + done.stderr).strip()


def session_run(host, full):
    heard = {"states": [], virtual.HAPTICS_KIND: [], virtual.SPEAKER_KIND: []}
    session = dualsense.PhoneSession(lambda: None)
    stop = threading.Event()

    def phone():
        """What the app does: takes what comes back, and sends the controller at 125 Hz."""
        step = 0
        while not stop.wait(0.008):
            state, sounds = session.take()
            if state is not None:
                heard["states"].append(state)
            for message in sounds:
                heard[message[0]].append((time.monotonic(), message[2:]))
            step += 1
            host.push(session, virtual.ControllerInput(buttons=virtual.BUTTONS["cross"], r2=200, sticks=(step % 256, 128, 128, 128),
                                                       gyro=(100, -200, 300), motion_time=int(time.monotonic() * 1e6) % 2 ** 32, battery=80, battery_state=0))
    started = time.monotonic()
    host.begin(session)
    check(True, "Windows accepted the controller", f"{time.monotonic() - started:.2f} s, hub port {host._hub_port}")
    thread = threading.Thread(target=phone, daemon=True)
    thread.start()
    try:
        paths = until(hid_paths, 8)
        if not check(paths, "a DualSense HID device appears", f"{time.monotonic() - started:.2f} s after the start; {len(paths)}: {paths[:1]}"):
            return
        if not full:
            return
        handle = kernel.CreateFileW(paths[0], 0xC0000000, 3, None, 3, 0, None)
        if not check(handle not in (None, wintypes.HANDLE(-1).value), "a program can open it", ctypes.get_last_error()):
            return
        name = ctypes.create_unicode_buffer(128)
        hid.HidD_GetProductString(handle, name, 256)
        check(name.value == virtual.PRODUCT_NAME, "its name", name.value)
        for report, length in ((0x05, 41), (0x09, 20), (0x20, 64)):
            buffer = (ctypes.c_ubyte * 64)(report)
            ok = hid.HidD_GetFeature(handle, buffer, 64)
            check(ok and any(buffer[1:length]), f"feature report 0x{report:02x}", ctypes.get_last_error() if not ok else "")
        reports, count, began = [], wintypes.DWORD(0), time.monotonic()
        while len(reports) < 200 and time.monotonic() - began < 5:
            buffer = (ctypes.c_ubyte * 64)()
            if not kernel.ReadFile(handle, buffer, 64, ctypes.byref(count), None):
                break
            reports.append(bytes(buffer))
        took = time.monotonic() - began
        last = reports[-1] if reports else bytes(64)
        check(len(reports) == 200 and last[0] == 1 and last[8] == 0x28 and last[6] == 200, "a game reads Cross and R2 from it",
              f"{len(reports) / took:.0f} reports/s, {last[:12].hex()}")
        check(len({report[1] for report in reports}) > 20, "the stick moves smoothly", len({report[1] for report in reports}))
        out = bytearray(48)
        out[0], out[1], out[2] = 0x02, 0x04 | 0x03, 0x04
        out[3], out[4] = 40, 60
        out[11:22] = bytes([0x25, 0x04, 0x01, 0x07]) + bytes(7)
        out[45:48] = bytes((10, 20, 30))
        heard["states"].clear()
        ok = kernel.WriteFile(handle, (ctypes.c_ubyte * 48)(*out), 48, ctypes.byref(count), None)
        encoded = until(lambda: next((state.encode() for state in heard["states"] if state.encode()[17] == 0x25), None), 2)
        check(ok and encoded and encoded[17:28] == bytes(out[11:22]), "its trigger effect, rumble and light reach the phone",
              encoded.hex() if encoded else ctypes.get_last_error())
        kernel.CloseHandle(handle)

        found = until(endpoints, 6)
        check(found, "it has sound devices", found)
        heard[virtual.HAPTICS_KIND].clear(), heard[virtual.SPEAKER_KIND].clear()
        time.sleep(0.5)
        began = time.monotonic()
        error = play()
        time.sleep(0.3)
        check(error is None, "a program plays four channels to it", error or "")
        for kind, label, hertz in ((virtual.HAPTICS_KIND, "haptics", 160), (virtual.SPEAKER_KIND, "speaker sound", 440)):
            messages = heard[kind]
            samples = array("h")
            for _, body in messages:
                samples.frombytes(body)
            left = samples[0::2]
            # Whole waves only: Windows adds a last bit of noise to silence. A lost piece would show as a jump.
            waves, low = 0, False
            for value in left:
                if value < -1000:
                    low = True
                elif value > 1000 and low:
                    waves, low = waves + 1, False
            duration, volume = len(left) / 48000, 12000 if kind == virtual.HAPTICS_KIND else 8000
            jump = max((abs(b - a) for a, b in zip(left, left[1:])), default=0) / (2 * math.pi * hertz / 48000 * volume)
            gaps = [b[0] - a[0] for a, b in zip(messages, messages[1:])]
            check(1.95 < duration < 2.2 and abs(waves - 2 * hertz) <= 2 and jump < 1.1, f"the {label} reach the phone",
                  f"{duration:.2f} s, {waves} of {2 * hertz} waves, peak {max(left, default=0)}, steepest step {jump:.2f} of the sine's, first after "
                  f"{(messages[0][0] - began) * 1000 if messages else -1:.0f} ms, longest gap {max(gaps, default=0) * 1000:.0f} ms, {len(messages)} messages")
        check(host.serves(session), "it is still plugged in")
    finally:
        stop.set()
        thread.join(1)
        host.end(session, clean=True)


def main():
    state = dualsense.driver_state()
    print("driver:", state, "| warning:", dualsense.anti_cheat_warning())
    if not check(state.ready, "the driver is ready", state.reason or state.version):
        return
    check(not hid_paths(), "no DualSense is connected before the test", hid_paths())
    check(not usbip_ports(), "usbip has nothing plugged in", usbip_ports())
    before, _ = orbit_desktop.audio_defaults()
    with tempfile.TemporaryDirectory() as folder:
        store = orbit_settings.SettingsStore(Path(folder) / "settings.json")
        host = dualsense.DualSenseHost(store=lambda: store)
        try:
            session_run(host, full=True)
            check(until(lambda: not hid_paths(), 8), "it is gone after the stream", hid_paths())
            check(not usbip_ports(), "usbip has nothing plugged in again", usbip_ports())
            session_run(host, full=False)
        except dualsense.DualSenseError as error:
            check(False, "plugging in", f"{error.code}: {error.message}")
        finally:
            host.close()
    check(until(lambda: not hid_paths() and not endpoints(), 8), "nothing is left", (hid_paths(), endpoints(), usbip_ports()))
    after, _ = orbit_desktop.audio_defaults()
    check(before == after, "Windows' default sound devices are the same", "" if before == after else (before, after))


if __name__ == "__main__":
    try:
        main()
    finally:
        print(f"\n{sum(results)} of {len(results)} passed", flush=True)
