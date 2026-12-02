"""PC health alerts: low disk space, Windows update waiting for a restart, unexpected shutdown."""
import calendar
from pathlib import Path
import tempfile
import time
import unittest
from unittest.mock import MagicMock, patch

import orbit_alerts
import orbit_health_alerts as health
import orbit_settings

GB = health.GB


class Clock:
    def __init__(self, now=1000.0):
        self.now = now

    def __call__(self):
        return self.now


def recorder():
    events = []

    def emit(kind, title, body, level="active", data=None, toast=True):
        event = {"id": len(events) + 1, "kind": kind, "title": title, "body": body, "level": level, "data": data}
        events.append(event)
        return event
    return events, emit


class StoreCase(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.store = orbit_settings.SettingsStore(Path(folder.name) / "settings.json")
        orbit_settings.set_shared_store(self.store)
        self.addCleanup(orbit_settings.set_shared_store, None)
        self.events, self.emit = recorder()


class DiskSpaceTests(StoreCase):
    def setUp(self):
        super().setUp()
        self.clock = Clock()
        self.free = {"C:\\": 50 * GB, "D:\\": 900 * GB}
        self.check = health.DiskSpaceCheck(drives=lambda: [("C:", "C:\\"), ("D:", "D:\\")],
                                           usage=lambda mount: (self.free[mount], 1000 * GB),
                                           clock=self.clock, emit=self.emit,
                                           config=lambda: orbit_alerts.current_alerts(self.store))

    def test_alerts_once_per_drive_until_space_comes_back(self):
        self.assertEqual(self.check.check(), [])
        self.free["C:\\"] = 7.4 * GB
        emitted = self.check.check()
        self.assertEqual(len(emitted), 1)
        self.assertEqual(emitted[0]["kind"], "disk.low")
        self.assertEqual(emitted[0]["title"], "Drive C: is almost full")
        self.assertIn("Only 7.4 GB free of 1000 GB", emitted[0]["body"])
        self.assertEqual(emitted[0]["data"]["drive"], "C:")
        self.assertEqual(emitted[0]["level"], "active")
        self.clock.now += 3600
        self.assertEqual(self.check.check(), [])
        # Just above the threshold isn't enough to re-arm; threshold + 5 GB is.
        self.free["C:\\"] = 12 * GB
        self.check.check()
        self.free["C:\\"] = 8 * GB
        self.assertEqual(self.check.check(), [])
        self.free["C:\\"] = 16 * GB
        self.check.check()
        self.free["C:\\"] = 8 * GB
        self.assertEqual(len(self.check.check()), 1)

    def test_a_daily_reminder_while_still_low(self):
        self.free["C:\\"] = 2 * GB
        self.assertEqual(len(self.check.check()), 1)
        self.clock.now += health.DISK_REPEAT_SECONDS + 1
        self.assertEqual(len(self.check.check()), 1)

    def test_threshold_and_switch_come_from_the_alert_settings(self):
        orbit_alerts.save_alerts({"disk": {"minFreeGB": 60}}, self.store)
        self.assertEqual([event["data"]["drive"] for event in self.check.check()], ["C:"])
        orbit_alerts.save_alerts({"disk": {"enabled": False}}, self.store)
        self.free["D:\\"] = 1 * GB
        self.assertEqual(self.check.check(), [])

    def test_small_partitions_only_warn_when_nearly_full(self):
        check = health.DiskSpaceCheck(drives=lambda: [("E:", "E:\\")], usage=lambda mount: (3 * GB, 16 * GB),
                                      clock=self.clock, emit=self.emit, config=lambda: orbit_alerts.DEFAULT_ALERTS)
        self.assertEqual(check.check(), [])
        check = health.DiskSpaceCheck(drives=lambda: [("E:", "E:\\")], usage=lambda mount: (0.5 * GB, 16 * GB),
                                      clock=self.clock, emit=self.emit, config=lambda: orbit_alerts.DEFAULT_ALERTS)
        self.assertEqual(len(check.check()), 1)

    def test_unreadable_drives_are_skipped(self):
        def usage(mount):
            raise PermissionError("not ready")
        check = health.DiskSpaceCheck(drives=lambda: [("C:", "C:\\")], usage=usage, clock=self.clock, emit=self.emit,
                                      config=lambda: orbit_alerts.DEFAULT_ALERTS)
        self.assertEqual(check.check(), [])

    def test_fixed_drives_skip_removable_and_network(self):
        partitions = [MagicMock(mountpoint="C:\\", opts="rw,fixed"), MagicMock(mountpoint="E:\\", opts="rw,removable"),
                      MagicMock(mountpoint="Z:\\", opts="rw,remote"), MagicMock(mountpoint="F:\\", opts="ro,cdrom")]
        with patch.object(health.psutil, "disk_partitions", return_value=partitions), \
             patch.object(health.os, "name", "nt"):
            self.assertEqual(health.fixed_drives(), [("C:", "C:\\")])


class RestartPendingTests(StoreCase):
    def test_once_per_boot(self):
        pending = {"value": False}
        boot = {"value": 5000.0}
        check = health.RestartPendingCheck(pending=lambda: pending["value"], boot_time=lambda: boot["value"],
                                           store=self.store, emit=self.emit,
                                           config=lambda: orbit_alerts.current_alerts(self.store))
        self.assertIsNone(check.check())
        pending["value"] = True
        event = check.check()
        self.assertEqual((event["kind"], event["level"]), ("windows.restartPending", "passive"))
        self.assertEqual(event["title"], "Windows needs a restart")
        self.assertIsNone(check.check())
        boot["value"] = 9000.0  # restarted, and another update waits again
        self.assertIsNotNone(check.check())
        orbit_alerts.save_alerts({"windowsUpdate": {"enabled": False}}, self.store)
        boot["value"] = 15000.0
        self.assertIsNone(check.check())

    def test_unknown_is_quiet(self):
        check = health.RestartPendingCheck(pending=lambda: None, boot_time=lambda: 1.0, store=self.store, emit=self.emit,
                                           config=lambda: orbit_alerts.DEFAULT_ALERTS)
        self.assertIsNone(check.check())

    def test_not_windows(self):
        if health.os.name != "nt":
            self.assertIsNone(health.windows_restart_pending())


SAMPLE = """<Events><Event xmlns='http://schemas.microsoft.com/win/2004/08/events/event'><System>
<Provider Name='Microsoft-Windows-Kernel-Power' Guid='{331c3b3a-2005-44c2-ac5e-77220c37d6b4}'/>
<EventID>41</EventID><Version>8</Version><Level>1</Level>
<TimeCreated SystemTime='2026-12-01T07:12:03.5000000Z'/><EventRecordID>48211</EventRecordID>
</System></Event><Event xmlns='http://schemas.microsoft.com/win/2004/08/events/event'><System>
<Provider Name='EventLog'/><EventID Qualifiers='32768'>6008</EventID>
<TimeCreated SystemTime='2026-12-01T07:12:10.1000000Z'/><EventRecordID>48215</EventRecordID>
</System></Event><Event><System><Provider Name='Microsoft-Windows-Kernel-Power'/><EventID>41</EventID>
<TimeCreated SystemTime='2026-10-01T07:00:00.0000000Z'/><EventRecordID>100</EventRecordID></System></Event></Events>"""


class UnexpectedShutdownTests(StoreCase):
    boot = calendar.timegm(time.strptime("2026-12-01 07:11:30", "%Y-%m-%d %H:%M:%S"))

    def test_parse_wevtutil_xml(self):
        events = health.parse_wevtutil_events(SAMPLE)
        self.assertEqual([(event["id"], event["record"]) for event in events], [(41, 48211), (6008, 48215), (41, 100)])
        self.assertAlmostEqual(events[0]["time"], self.boot + 33.5, places=3)
        self.assertEqual(health.parse_wevtutil_events(""), [])
        self.assertEqual(health.parse_wevtutil_events("<Event><EventID>41</EventID></Event>"), [])

    def make(self, records, **kwargs):
        return health.UnexpectedShutdownCheck(query=lambda: records, boot_time=lambda: self.boot, store=self.store,
                                              emit=self.emit, config=lambda: orbit_alerts.current_alerts(self.store),
                                              hostname="GAMING-PC", **kwargs)

    def test_announced_once_for_this_boot(self):
        check = self.make(health.parse_wevtutil_events(SAMPLE))
        event = check.check()
        self.assertEqual(event["kind"], "pc.unexpectedShutdown")
        self.assertEqual(event["title"], "GAMING-PC shut down unexpectedly")
        self.assertEqual(event["data"], {"blueScreen": False})
        self.assertEqual(self.store.get("alertsState")["unexpectedShutdownRecord"], 48215)
        # A restart of Orbit (or the boot-time instance) doesn't repeat it.
        self.assertIsNone(self.make(health.parse_wevtutil_events(SAMPLE)).check())

    def test_blue_screen_wording(self):
        records = health.parse_wevtutil_events(SAMPLE) + [{"id": 1001, "record": 48230, "time": self.boot + 90}]
        event = self.make(records).check()
        self.assertEqual(event["title"], "GAMING-PC restarted after a crash")
        self.assertTrue(event["data"]["blueScreen"])

    def test_records_of_an_older_boot_are_ignored(self):
        old = [{"id": 41, "record": 100, "time": self.boot - 86400}]
        self.assertIsNone(self.make(old).check())
        self.assertEqual(self.events, [])

    def test_turned_off(self):
        orbit_alerts.save_alerts({"crash": {"enabled": False}}, self.store)
        self.assertIsNone(self.make(health.parse_wevtutil_events(SAMPLE)).check())

    def test_query_is_empty_off_windows(self):
        if health.os.name != "nt":
            self.assertEqual(health.query_unexpected_shutdowns(), [])


class WatcherTests(unittest.TestCase):
    def test_schedules(self):
        clock = Clock(0.0)
        disk, restart, crash = MagicMock(), MagicMock(), MagicMock()
        watcher = health.HealthWatcher(disk=disk, restart=restart, crash=crash, clock=clock)
        watcher.step()
        self.assertEqual((disk.check.call_count, restart.check.call_count, crash.check.call_count), (0, 0, 0))
        clock.now = 61
        watcher.step()
        self.assertEqual((disk.check.call_count, crash.check.call_count), (1, 1))
        clock.now = 400
        watcher.step()
        self.assertEqual(restart.check.call_count, 1)
        clock.now = 10_000
        watcher.step()
        # The crash check runs once; the others keep their intervals.
        self.assertEqual((disk.check.call_count, restart.check.call_count, crash.check.call_count), (2, 2, 1))

    def test_a_failing_check_does_not_stop_the_others(self):
        clock = Clock(1000.0)
        disk = MagicMock()
        disk.check.side_effect = RuntimeError("boom")
        restart, crash = MagicMock(), MagicMock()
        watcher = health.HealthWatcher(disk=disk, restart=restart, crash=crash, clock=clock)
        with self.assertLogs("orbit.health", "ERROR"):
            for clock.now in (1100.0, 2000.0):
                watcher.step()
        self.assertTrue(crash.check.called)
        self.assertTrue(restart.check.called)


if __name__ == "__main__":
    unittest.main()
