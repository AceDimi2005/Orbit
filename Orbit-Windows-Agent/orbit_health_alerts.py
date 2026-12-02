"""PC health alerts: low disk space, a Windows update waiting for a restart, an unexpected shutdown.

All three only use data Windows already keeps; nothing is installed or scheduled.

- `disk.low` (active): a fixed drive has less than `alerts.disk.minFreeGB` free. Checked every
  10 minutes. One alert per drive until it has `DISK_REARM_GB` more than the threshold free again,
  and at most one per drive a day. Removable, network and optical drives are ignored.
- `windows.restartPending` (passive): Windows Update (or servicing) installed something that needs a
  restart: the registry keys `...\\WindowsUpdate\\Auto Update\\RebootRequired` or
  `...\\Component Based Servicing\\RebootPending` exist. Checked every 30 minutes, announced once per
  Windows boot (alerts state `restartPendingBoot`).
- `pc.unexpectedShutdown` (active): Windows logged that the previous shutdown was not clean (System
  log, Event Log 6008 or Kernel-Power 41) during this boot, for example after a power cut, a freeze
  that needed the power button, or a blue screen (BugCheck 1001 marks those). Checked once, a
  minute after the agent starts; the record id of the last one announced is kept (alerts state
  `unexpectedShutdownRecord`) so neither a restart of Orbit nor the boot-time instance repeats it.

Each family can be turned off from the phone (`alerts.disk`, `alerts.windowsUpdate`,
`alerts.crash`). Windows-only checks do nothing on other systems.
"""
import calendar
import logging
import os
import re
import socket
import subprocess
import threading
import time

import psutil

import orbit_alerts
import orbit_events
import orbit_settings

LOGGER = logging.getLogger("orbit.health")

DISK_INTERVAL_SECONDS = 10 * 60
UPDATE_INTERVAL_SECONDS = 30 * 60
CRASH_CHECK_DELAY_SECONDS = 60
TICK_SECONDS = 30
DISK_REARM_GB = 5.0
DISK_REPEAT_SECONDS = 24 * 60 * 60
GB = 1_000_000_000
# An unexpected-shutdown record is about this boot when Windows wrote it at most this long after
# the boot time (it is logged while Windows starts).
CRASH_RECORD_WINDOW_SECONDS = 30 * 60
WEVTUTIL_TIMEOUT = 15
REBOOT_KEYS = (
    r"SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired",
    r"SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending",
)
_SKIPPED_OPTS = ("cdrom", "remote", "removable", "ramdisk")


def _store(store=None):
    return store if store is not None else orbit_settings.shared_store()


def _state(store):
    try:
        state = _store(store).get(orbit_alerts.STATE_SECTION, {}) or {}
    except Exception:
        return {}
    return state if isinstance(state, dict) else {}


def _set_state(store, values):
    try:
        _store(store).update(orbit_alerts.STATE_SECTION, values)
        return True
    except Exception:
        LOGGER.warning("Could not save the health alert state", exc_info=True)
        return False


def _gb_text(value):
    gb = value / GB
    return f"{gb:.1f} GB" if gb < 100 else f"{gb:.0f} GB"


# -- Disk space -----------------------------------------------------------------------------------

def fixed_drives():
    """`[(label, mountpoint)]` of local fixed drives ("C:", "C:\\")."""
    drives = []
    try:
        partitions = psutil.disk_partitions(all=False)
    except Exception:
        LOGGER.debug("Could not list the drives", exc_info=True)
        return drives
    seen = set()
    for partition in partitions:
        opts = (partition.opts or "").lower()
        if any(word in opts for word in _SKIPPED_OPTS):
            continue
        mount = partition.mountpoint
        if not mount or mount in seen:
            continue
        seen.add(mount)
        label = mount.rstrip("\\/") if os.name == "nt" else mount
        drives.append((label or mount, mount))
    return drives


def disk_usage(mount):
    usage = psutil.disk_usage(mount)
    return int(usage.free), int(usage.total)


class DiskSpaceCheck:
    def __init__(self, *, drives=fixed_drives, usage=disk_usage, clock=time.monotonic, emit=None,
                 config=orbit_alerts.current_alerts):
        self._drives = drives
        self._usage = usage
        self._clock = clock
        self._emit = emit
        self._config = config
        self._disarmed = {}  # label -> monotonic time of the alert

    def check(self):
        """Returns the events it emitted."""
        alerts = self._config()
        disk = alerts.get("disk") or {}
        if not disk.get("enabled", True):
            self._disarmed.clear()
            return []
        threshold = float(disk.get("minFreeGB", 10)) * GB
        now = self._clock()
        emitted = []
        for label, mount in self._drives():
            try:
                free, total = self._usage(mount)
            except Exception:
                continue
            if total <= 0:
                continue
            # A drive smaller than twice the threshold (a small system or recovery partition) would
            # always be "almost full": only warn when it is below 5 % as well.
            if total < 2 * threshold and free >= total * 0.05:
                continue
            alerted_at = self._disarmed.get(label)
            if free >= threshold + DISK_REARM_GB * GB:
                self._disarmed.pop(label, None)
                continue
            if free >= threshold:
                continue
            # Still low a day later: one reminder a day.
            if alerted_at is not None and now - alerted_at < DISK_REPEAT_SECONDS:
                continue
            self._disarmed[label] = now
            event = self._send(label, free, total)
            if event is not None:
                emitted.append(event)
        return emitted

    def _send(self, label, free, total):
        body = (f"Only {_gb_text(free)} free of {_gb_text(total)}. Games, updates and recordings may fail to "
                f"save until you free some space.")
        try:
            return (self._emit or orbit_events.emit)(
                "disk.low", f"Drive {label} is almost full", body, level="active",
                data={"drive": label[:16], "freeBytes": free, "totalBytes": total})
        except Exception:
            LOGGER.exception("Could not record the low disk space alert")
            return None


# -- Windows update waiting for a restart ---------------------------------------------------------

def windows_restart_pending():
    """True when Windows Update or servicing waits for a restart; None when it cannot be read."""
    if os.name != "nt":
        return None
    try:
        import winreg
    except ImportError:
        return None
    for path in REBOOT_KEYS:
        try:
            with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, path, 0, winreg.KEY_READ | getattr(winreg, "KEY_WOW64_64KEY", 0)):
                return True
        except FileNotFoundError:
            continue
        except OSError:
            LOGGER.debug("Could not read %s", path, exc_info=True)
            continue
    return False


def _boot_time():
    try:
        return float(psutil.boot_time())
    except Exception:
        return None


class RestartPendingCheck:
    def __init__(self, *, pending=windows_restart_pending, boot_time=_boot_time, store=None, emit=None,
                 config=orbit_alerts.current_alerts):
        self._pending = pending
        self._boot_time = boot_time
        self._store = store
        self._emit = emit
        self._config = config

    def check(self):
        if not (self._config().get("windowsUpdate") or {}).get("enabled", True):
            return None
        if self._pending() is not True:
            return None
        boot = self._boot_time()
        announced = _state(self._store).get("restartPendingBoot")
        if boot is not None and isinstance(announced, (int, float)) and abs(float(announced) - boot) <= orbit_alerts.BOOT_TIME_TOLERANCE_SECONDS:
            return None
        if boot is None and announced:
            return None
        # Remember first: a failed emit is not repeated every 30 minutes.
        _set_state(self._store, {"restartPendingBoot": boot if boot is not None else time.time()})
        try:
            return (self._emit or orbit_events.emit)(
                "windows.restartPending", "Windows needs a restart",
                "Updates are installed and wait for a restart. Restart when you're done playing, or Windows may do it for you.",
                level="passive", data={})
        except Exception:
            LOGGER.exception("Could not record the restart pending alert")
            return None


# -- Unexpected shutdown --------------------------------------------------------------------------

_EVENT_ID = re.compile(r"<EventID[^>]*>(\d+)</EventID>")
_RECORD_ID = re.compile(r"<EventRecordID>(\d+)</EventRecordID>")
_SYSTEM_TIME = re.compile(r"SystemTime=['\"]([0-9T:\-\.]+)Z?['\"]")
_EVENT_SPLIT = re.compile(r"(?=<Event[ >])")
UNEXPECTED_QUERY = ("*[System[(EventID=6008 and Provider[@Name='EventLog']) or "
                    "(EventID=41 and Provider[@Name='Microsoft-Windows-Kernel-Power']) or "
                    "(EventID=1001 and Provider[@Name='Microsoft-Windows-WER-SystemErrorReporting'])]]")


def _parse_system_time(text):
    """`2026-12-01T07:12:03.5000000Z` (UTC) as Unix seconds."""
    main, _, fraction = text.rstrip("Z").partition(".")
    try:
        seconds = calendar.timegm(time.strptime(main, "%Y-%m-%dT%H:%M:%S"))
    except (ValueError, OverflowError):
        return None
    return seconds + (float("0." + fraction[:6]) if fraction.isdigit() else 0.0)


def parse_wevtutil_events(xml):
    """`[{"id": 41, "record": 12345, "time": epoch}]` from `wevtutil qe ... /f:xml` output."""
    events = []
    for chunk in _EVENT_SPLIT.split(xml or ""):
        event_id, record, when = _EVENT_ID.search(chunk), _RECORD_ID.search(chunk), _SYSTEM_TIME.search(chunk)
        if not (event_id and record and when):
            continue
        timestamp = _parse_system_time(when.group(1))
        if timestamp is None:
            continue
        events.append({"id": int(event_id.group(1)), "record": int(record.group(1)), "time": timestamp})
    return events


def query_unexpected_shutdowns():
    """The newest unexpected-shutdown records of the System log (Windows only)."""
    if os.name != "nt":
        return []
    flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
    try:
        result = subprocess.run(["wevtutil", "qe", "System", f"/q:{UNEXPECTED_QUERY}", "/rd:true", "/c:6", "/f:xml"],
                                capture_output=True, text=True, timeout=WEVTUTIL_TIMEOUT, creationflags=flags,
                                encoding="utf-8", errors="replace")
    except (OSError, subprocess.SubprocessError):
        LOGGER.debug("Could not read the System event log", exc_info=True)
        return []
    if result.returncode != 0:
        return []
    return parse_wevtutil_events(result.stdout)


class UnexpectedShutdownCheck:
    def __init__(self, *, query=query_unexpected_shutdowns, boot_time=_boot_time, store=None, emit=None,
                 config=orbit_alerts.current_alerts, hostname=None):
        self._query = query
        self._boot_time = boot_time
        self._store = store
        self._emit = emit
        self._config = config
        self._hostname = hostname

    def check(self):
        if not (self._config().get("crash") or {}).get("enabled", True):
            return None
        boot = self._boot_time()
        if boot is None:
            return None
        records = [record for record in self._query()
                   if boot - 60 <= record["time"] <= boot + CRASH_RECORD_WINDOW_SECONDS]
        unexpected = [record for record in records if record["id"] in (41, 6008)]
        if not unexpected:
            return None
        newest = max(unexpected, key=lambda record: record["record"])
        last = _state(self._store).get("unexpectedShutdownRecord")
        if isinstance(last, int) and last >= newest["record"]:
            return None
        if not _set_state(self._store, {"unexpectedShutdownRecord": newest["record"]}):
            return None
        blue_screen = any(record["id"] == 1001 for record in records)
        name = self._hostname or socket.gethostname()
        if blue_screen:
            title = f"{name} restarted after a crash"
            body = "Windows stopped with an error (a blue screen) and restarted. It's running again now."
        else:
            title = f"{name} shut down unexpectedly"
            body = ("Windows says the last shutdown wasn't clean: a power cut, a freeze or the power button held down. "
                    "It's running again now.")
        try:
            return (self._emit or orbit_events.emit)(
                "pc.unexpectedShutdown", title, body, level="active", data={"blueScreen": blue_screen})
        except Exception:
            LOGGER.exception("Could not record the unexpected shutdown alert")
            return None


# -- Worker ---------------------------------------------------------------------------------------

class HealthWatcher:
    """Runs the three checks on their own schedules in one background thread."""

    def __init__(self, *, disk=None, restart=None, crash=None, clock=time.monotonic):
        self.disk = disk or DiskSpaceCheck()
        self.restart = restart or RestartPendingCheck()
        self.crash = crash or UnexpectedShutdownCheck()
        self._clock = clock
        started = clock()
        self._next = {"disk": started + 2 * TICK_SECONDS, "restart": started + 5 * 60,
                      "crash": started + CRASH_CHECK_DELAY_SECONDS}
        self._thread = None

    def step(self):
        now = self._clock()
        for name, check, interval in (("crash", self.crash, None), ("disk", self.disk, DISK_INTERVAL_SECONDS),
                                      ("restart", self.restart, UPDATE_INTERVAL_SECONDS)):
            due = self._next.get(name)
            if due is None or now < due:
                continue
            self._next[name] = None if interval is None else now + interval
            try:
                check.check()
            except Exception:
                LOGGER.exception("The %s health check failed", name)

    def run(self, stop_event, interval=TICK_SECONDS):
        while not stop_event.wait(interval):
            self.step()

    def start(self, stop_event):
        self._thread = threading.Thread(target=self.run, args=(stop_event,), name="orbit-health", daemon=True)
        self._thread.start()
        return self._thread
