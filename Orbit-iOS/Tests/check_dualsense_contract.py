"""Check the DualSense on the PC (Shared/OrbitDualSenseSetup.swift, Shared/Streaming/OrbitDualSenseLink.swift and
MoonlightCore's relay) against the agent (orbit_dualsense.py, orbit_virtual_dualsense.py).

1. Runs the driver page's model against a scripted PC, and the reasons a connection ends (`--unit`).
2. With the agent's Python environment, serves the real router over loopback TLS. A fake usbip-win2 stands in for
   Windows (nothing on this Mac is touched) and the app connects through its pinned production client: a held button
   and a moving stick reach the PC's USB reports in time, a trigger effect and the game's haptics and speaker sound
   come back, closing unplugs at once; then a PC without the driver, one without this route, and the install answers.
"""
import json
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[2]
AGENT = ROOT / "Orbit-Windows-Agent"
APP = ROOT / "Orbit-iOS"
CORE = APP / "Packages/MoonlightCore/Sources/MoonlightCore"
sys.dont_write_bytecode = True


def compile_checks(directory):
    """The engine's DualSense files as a small MoonlightCore module, so its internal relay can be driven here."""
    directory = Path(directory)
    module, binary = directory / "module", directory / "dualsense-checks"
    (module / "CMoonlight").mkdir(parents=True)
    headers = CORE.parent / "CMoonlight/include"
    (module / "CMoonlight/module.modulemap").write_text(
        "module CMoonlight {\n" + "".join(f'  header "{headers / name}"\n' for name in ("Limelight.h", "OrbitMoonlightBridge.h")) + "  export *\n}\n")
    # Declared next to the stream session, which needs the whole engine.
    (module / "TouchEvent.swift").write_text("public enum MoonlightTouchEvent: UInt8, Sendable { case hover, down, up, move, cancel }\n")
    subprocess.run(["swiftc", "-parse-as-library", "-enable-testing", "-emit-module", "-emit-library", "-static", "-module-name", "MoonlightCore",
                    "-emit-module-path", str(module / "MoonlightCore.swiftmodule"), "-o", str(module / "libMoonlightCore.a"),
                    "-I", str(module / "CMoonlight"), str(module / "TouchEvent.swift"), *(str(CORE / name) for name in
                    ("DualSenseLink.swift", "ControllerEffects.swift", "StreamSettings.swift"))], check=True)
    subprocess.run(["swiftc", "-parse-as-library", "-I", str(module), "-L", str(module), "-lMoonlightCore", "-I", str(module / "CMoonlight"),
                    "-Xlinker", "-undefined", "-Xlinker", "dynamic_lookup",  # the streaming library itself is never called
                    str(APP / "Shared/OrbitStreamDisplay.swift"), str(APP / "Shared/OrbitStreamDisplayModels.swift"),
                    str(APP / "Shared/OrbitDualSenseSetup.swift"), str(APP / "Shared/Streaming/OrbitDualSenseLink.swift"),
                    str(APP / "Orbit/OrbitAPIClient.swift"), str(APP / "Shared/OrbitError.swift"),
                    str(APP / "Tests/OrbitDualSenseTests.swift"), "-o", str(binary)], check=True)
    return binary


class Server:
    def __init__(self, app, cert, key):
        import uvicorn
        with socket.socket() as probe:
            probe.bind(("127.0.0.1", 0))
            self.port = probe.getsockname()[1]
        self.server = uvicorn.Server(uvicorn.Config(app, host="127.0.0.1", port=self.port, lifespan="off", ssl_certfile=str(cert),
                                                    ssl_keyfile=str(key), access_log=False, log_level="error"))
        self.thread = threading.Thread(target=self.server.run, daemon=True)

    def __enter__(self):
        self.thread.start()
        for _ in range(400):
            if self.server.started:
                return self
            time.sleep(0.025)
        raise SystemExit("FAIL: the loopback TLS server did not start")

    def __exit__(self, *exc):
        self.server.should_exit = True
        self.thread.join(5)


def check(condition, label, detail=None):
    if not condition:
        raise SystemExit(f"FAIL: {label}" + (f"\n  {detail}" if detail is not None else ""))


def agent_round_trip(binary, directory):
    sys.path.insert(0, str(AGENT))
    try:
        from cryptography import x509
        from unittest.mock import Mock, patch
        from fastapi import FastAPI
        import orbit_dualsense as dualsense
        import orbit_settings
        import orbit_virtual_dualsense as virtual
        import orbit_webcam
        from orbit_tls import ensure_tls_identity
        import test_dualsense as fakes
    except Exception as error:  # agent dependencies missing
        print(f"SKIP: agent round trip ({type(error).__name__}: {error}); run with the agent's Python environment")
        return
    directory, token = Path(directory), fakes.TOKEN
    with patch("orbit_tls.local_names", return_value=[x509.DNSName("dualsense-check.invalid")]):
        cert, key, fingerprint = ensure_tls_identity(directory / "tls")
    store = orbit_settings.SettingsStore(directory / "settings.json")
    driver = fakes.FakeDriver()
    pc = {"state": fakes.READY}
    host = dualsense.DualSenseHost(driver, lambda: pc["state"], Mock(), grace=5, configure_seconds=2, store=lambda: store)
    arrivals = []
    push = host.push

    def timed_push(session, moment):
        arrivals.append((time.monotonic(), moment))
        push(session, moment)
    host.push = timed_push

    def start(port, *command):
        return subprocess.Popen([str(binary), "--live", str(port), token, fingerprint, *command], stdout=subprocess.PIPE, text=True)

    def finish(process):
        output, _ = process.communicate(timeout=30)
        try:
            return json.loads(output)
        except json.JSONDecodeError:
            raise SystemExit(f"FAIL: the app printed {output!r}")

    def until(condition, seconds=5.0):
        deadline = time.monotonic() + seconds
        while not condition() and time.monotonic() < deadline:
            time.sleep(0.01)
        return condition()

    app = fakes.make_app(host, dualsense.DriverInstaller(Mock(return_value="installed")), state=lambda: pc["state"])
    try:
        with Server(app, cert, key) as server:
            port = server.port
            status = finish(start(port, "status"))
            check(status.get("ready") and status["installed"] and not status["active"] and status["driver"] == "usbip-win2", "the status", status)

            game = start(port, "play", "3")
            check(until(lambda: driver.clients and len(arrivals) > 5), "the controller is plugged in and its input arrives")
            usb = driver.clients[0]
            usb.send(virtual.EP_HID_IN, True, length=64)
            report = usb.answer(True)[3]
            check(report[0] == 1 and report[8] == 0x28, "Cross is held in the USB report", report[:12].hex())
            check(finish(start(port, "status"))["active"], "the PC says a controller is in use")
            weapon = bytes([0x25, 0x04, 0x01, 0x07]) + bytes(7)
            usb.send(virtual.EP_HID_OUT, False, data=fakes.output_report(0x04, right_trigger=weapon))
            usb.answer(False)
            for _ in range(10):  # 100 ms of sound: speaker 1000/-1000, haptics 2000/-2000
                usb.send(virtual.EP_AUDIO_OUT, False, data=fakes.sound(480), iso=[384] * 10)
                usb.answer(False)
            played = finish(game)
            check(played["statuses"] == ["connecting", "wired"], "connected and stayed", played)
            check(played["effects"] == ["weapon 2-8 1.00"], "the trigger effect came back once", played)
            check(played["haptics"] == 4800 and played["first"] == [2000, -2000, 2000, -2000], "the haptics came back whole", played)
            check(played["speaker"] == 4800 and played["restarts"] == 1, "the speaker sound came back whole", played)
            check(until(lambda: "detach" in driver.calls, 2), "closing the stream unplugs the controller at once", driver.calls)

            # 125 messages a second, none of them held back on the way (Nagle's algorithm would).
            times = [at for at, _ in arrivals]
            gaps = sorted(b - a for a, b in zip(times, times[1:]))
            offsets = sorted((at * 1e6 - moment.motion_time) % 2**32 / 1000 for at, moment in arrivals)
            middle, late = offsets[len(offsets) // 2], offsets[int(len(offsets) * 0.99)]
            check(len(times) > 300, "about 125 messages a second", len(times))
            check(middle < 5 and late < 40, "input arrives in time", f"median {middle:.2f} ms, 99 % {late:.2f} ms, longest gap {gaps[-1] * 1000:.1f} ms")
            print(f"  input: {len(times)} messages, {middle:.2f} ms median, {late:.2f} ms at 99 %; plugged in after {played['wiredAfter']:.2f} s")

            pc["state"] = dualsense.DriverState()
            refused = finish(start(port, "play"))
            check(refused["statuses"] == ["connecting", "fallback"] and refused["reason"] == dualsense.NOT_INSTALLED and refused["decidedAfter"] < 1.5,
                  "without the driver the controller goes through Sunshine at once", refused)
            installed = finish(start(port, "install"))
            check(installed["installed"] is False and installed["reason"] == dualsense.NOT_INSTALLED, "an install answer carries the status", installed)

        declined = fakes.make_app(host, dualsense.DriverInstaller(Mock(side_effect=orbit_webcam.InstallError(403, "Declined."))))
        with Server(declined, cert, key) as server:
            answer = finish(start(server.port, "install"))
            check(answer == {"error": "Declined.", "status": 403}, "a declined prompt", answer)
        with Server(FastAPI(), cert, key) as server:
            older = finish(start(server.port, "play"))
            check(older["statuses"] == ["connecting", "fallback"] and older["reason"] is None and older["decidedAfter"] < 1.5, "an agent without the route", older)
            check(finish(start(server.port, "status"))["status"] == 404, "an agent without the route has no status")
    finally:
        host.close()
    print("PASS: a DualSense plays over the app's pinned connection as a wired one: buttons, sticks, trigger effect, haptics, speaker, "
          "unplugging, no driver, a declined prompt and an older agent")


def main():
    with tempfile.TemporaryDirectory(prefix="orbit-dualsense-check-") as directory:
        binary = compile_checks(directory)
        subprocess.run([str(binary), "--unit"], check=True, timeout=60)
        agent_round_trip(binary, directory)


if __name__ == "__main__":
    main()
