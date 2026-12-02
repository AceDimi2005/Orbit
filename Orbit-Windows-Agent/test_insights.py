"""Day / week / month summaries (orbit_insights), the alert counter and the first-day / weekly digests."""
import calendar
from datetime import date
from pathlib import Path
import tempfile
import time
import unittest
from unittest.mock import patch

from fastapi.testclient import TestClient

import orbit_alerts
import orbit_energy as energy
import orbit_insights as insights
import orbit_settings
import orbit_summary as summary

TOKEN = "test-control-token-at-least-24-chars"


def utc(text):
    return calendar.timegm(time.strptime(text, "%Y-%m-%d %H:%M:%S"))


def utc_day(timestamp):
    return time.strftime("%Y-%m-%d", time.gmtime(timestamp))


def utc_day_start(day):
    return calendar.timegm(time.strptime(day, "%Y-%m-%d"))


def utc_hour(timestamp):
    return time.gmtime(timestamp).tm_hour


class Clock:
    def __init__(self, start):
        self.now = float(start)

    def __call__(self):
        return self.now


class FakeNames:
    def display_name(self, game, process_name=None):
        return {"eldenring": "ELDEN RING", "cyberpunk2077": "Cyberpunk 2077"}.get(game, game)


class InsightsCase(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.store = orbit_settings.SettingsStore(self.folder / "settings.json")
        orbit_settings.set_shared_store(self.store)
        self.addCleanup(orbit_settings.set_shared_store, None)
        self.wall = Clock(utc("2026-11-30 18:00:00"))  # a Monday
        self.mono = Clock(100)
        self.events = []
        ledger = energy.Ledger(self.folder / "ledger.sqlite3")
        self.digests = insights.Digests(ledger, day_of=utc_day, hour_of=utc_hour, emit=self.emit, store=self.store,
                                        hostname="GAMING-PC", price=lambda: {"pricePerKWh": 1.0, "currency": "RON"},
                                        day_start=utc_day_start, log_ready=lambda: True)
        self.health = insights.HealthTracker(ledger, day_of=utc_day, digests=self.digests)
        self.games = summary.GameTracker(ledger, names=FakeNames(), emit=self.emit, alerts_allow=lambda: True,
                                         day_of=utc_day, log_ready=lambda: True)
        self.runtime = energy.LedgerRuntime(ledger, [energy.EnergyTracker(ledger), self.games, self.health],
                                            price_provider=lambda: {"pricePerKWh": 1.0, "currency": "RON"},
                                            settings_provider=lambda: {"baseWatts": 100.0, "psuEfficiency": 1.0},
                                            clock=self.wall, monotonic=self.mono, day_of=utc_day)
        self.addCleanup(self.runtime.close)
        self.ledger = ledger

    def emit(self, kind, title, body, level="active", data=None, toast=True):
        event = {"id": len(self.events) + 1, "kind": kind, "title": title, "body": body, "level": level, "data": data,
                 "toast": toast}
        self.events.append(event)
        return event

    def run_for(self, seconds, step=5.0, game=None, **values):
        """Ticks every `step` seconds (the PC is on, optionally in a game)."""
        elapsed = 0.0
        while elapsed < seconds:
            self.mono.now += step
            self.wall.now += step
            snapshot = {"telemetryAvailable": True, "activeGameProcess": game, "activeGame": game and game[:-4]}
            snapshot.update(values)
            self.runtime.record(snapshot)
            elapsed += step

    def off_for(self, seconds):
        """The PC sleeps: no ticks, and monotonic time doesn't count it (like Windows' sleep)."""
        self.wall.now += seconds

    def summary(self, range_name, day):
        self.runtime.flush()
        return insights.range_summary(self.ledger, range_name, date.fromisoformat(day),
                                      {"pricePerKWh": 1.0, "currency": "RON"}, now=self.wall.now, day_of=utc_day,
                                      day_start=utc_day_start)


class PeriodTests(unittest.TestCase):
    def test_day_week_and_month(self):
        anchor = date(2026, 12, 2)  # a Wednesday
        self.assertEqual(insights.period("day", anchor), (anchor, anchor))
        self.assertEqual(insights.period("week", anchor), (date(2026, 11, 30), date(2026, 12, 6)))
        self.assertEqual(insights.period("month", anchor), (date(2026, 12, 1), date(2026, 12, 31)))
        self.assertEqual(insights.period("month", date(2026, 2, 10)), (date(2026, 2, 1), date(2026, 2, 28)))
        self.assertEqual(insights.period("week", date(2026, 11, 30)), (date(2026, 11, 30), date(2026, 12, 6)))

    def test_parse_day(self):
        self.assertEqual(insights.parse_day("2026-12-01"), date(2026, 12, 1))
        for bad in ("2026-13-01", "yesterday", None, "2026-1-1", 20261201):
            with self.subTest(bad=bad):
                self.assertIsNone(insights.parse_day(bad))


class RangeSummaryTests(InsightsCase):
    def test_day_summary_with_time_on_games_temperatures_and_timeline(self):
        self.run_for(30 * 60, cpuTemp=55, gpuTemp=50)
        self.run_for(60 * 60, game="eldenring.exe", cpuTemp=75, gpuTemp=80, cpuPowerWatts=100, gpuPowerWatts=200)
        self.run_for(10 * 60, cpuTemp=50, gpuTemp=45)
        self.off_for(2 * 3600)
        self.run_for(20 * 60, game="cyberpunk2077.exe", cpuTemp=85, gpuTemp=70)
        result = self.summary("day", "2026-11-30")
        self.assertEqual((result["start"], result["end"], result["range"]), ("2026-11-30", "2026-11-30", "day"))
        self.assertTrue(result["isCurrent"])
        self.assertTrue(result["hasData"])
        # Ticks are 5 s apart: the first one of each run only starts the clock.
        self.assertAlmostEqual(result["timeOnSeconds"], 120 * 60, delta=30)
        self.assertAlmostEqual(result["gamingSeconds"], 80 * 60, delta=30)
        self.assertEqual([game["name"] for game in result["games"]], ["ELDEN RING", "Cyberpunk 2077"])
        self.assertEqual(result["temperatures"]["cpu"]["peak"], 85.0)
        self.assertEqual(result["temperatures"]["gpu"]["peak"], 80.0)
        self.assertTrue(50 < result["temperatures"]["cpu"]["average"] < 85)
        self.assertEqual(result["sessions"], 2)
        self.assertGreater(result["energy"]["kWh"], 0)
        self.assertEqual(result["energy"]["currency"], "RON")
        kinds = [(item["kind"], item.get("name")) for item in result["timeline"]]
        # Two "on" spans (the sleep split them) and two games.
        self.assertEqual(sorted(kinds, key=str), sorted([("on", None), ("on", None), ("game", "ELDEN RING"),
                                                         ("game", "Cyberpunk 2077")], key=str))
        self.assertEqual(result["days"], [{"day": "2026-11-30", "onSeconds": result["timeOnSeconds"],
                                           "gamingSeconds": result["gamingSeconds"]}])

    def test_week_has_one_row_per_day_and_the_previous_week(self):
        self.wall.now = utc("2026-11-24 20:00:00")  # Tuesday of the week before
        self.run_for(3600, game="eldenring.exe", cpuTemp=60, gpuTemp=60)
        self.wall.now = utc("2026-12-01 20:00:00")
        self.run_for(1800, cpuTemp=60, gpuTemp=60)
        result = self.summary("week", "2026-12-02")
        self.assertEqual((result["start"], result["end"]), ("2026-11-30", "2026-12-06"))
        self.assertEqual(len(result["days"]), 7)
        self.assertEqual(result["days"][1]["day"], "2026-12-01")
        self.assertAlmostEqual(result["days"][1]["onSeconds"], 1800, delta=10)
        self.assertEqual(result["timeline"], [])  # only for a day
        self.assertEqual(result["previous"]["start"], "2026-11-23")
        self.assertAlmostEqual(result["previous"]["gamingSeconds"], 3600, delta=10)
        self.assertEqual(result["gamingSeconds"], 0)

    def test_empty_period(self):
        result = self.summary("month", "2026-06-15")
        self.assertFalse(result["hasData"])
        self.assertFalse(result["isCurrent"])
        self.assertEqual(len(result["days"]), 30)
        self.assertEqual(result["temperatures"], {"cpu": {"peak": None, "average": None},
                                                  "gpu": {"peak": None, "average": None}})
        self.assertEqual(result["alerts"], 0)

    def test_days_before_the_tracker_fall_back_to_game_temperatures(self):
        with self.ledger.transaction() as db:
            db.execute("""INSERT INTO game_daily (day, game, display_name, play_seconds, cpu_temp_sum, cpu_temp_count,
                          cpu_temp_peak, gpu_temp_sum, gpu_temp_count, gpu_temp_peak)
                          VALUES ('2026-10-05', 'eldenring', 'ELDEN RING', 600, 700, 10, 77, 600, 10, 66)""")
        result = self.summary("month", "2026-10-01")
        self.assertEqual(result["temperatures"]["cpu"], {"peak": 77.0, "average": 70.0})
        self.assertEqual(result["temperatures"]["gpu"], {"peak": 66.0, "average": 60.0})

    def test_alerts_are_counted_per_day(self):
        self.run_for(60)
        with patch.object(energy, "current_runtime", return_value=self.runtime):
            self.assertTrue(insights.count_alert({"kind": "temperature.high", "ts": "2026-11-30T18:01:00Z"}))
            self.assertTrue(insights.count_alert({"kind": "disk.low", "ts": "2026-11-30T18:02:00Z"}))
            self.assertFalse(insights.count_alert({"kind": "pc.online", "ts": "2026-11-30T18:02:00Z"}))
            self.assertFalse(insights.count_alert("not an event"))
        self.assertEqual(self.summary("day", "2026-11-30")["alerts"], 2)
        # A failed write keeps the count for the next flush.
        self.health.note_alert(utc("2026-11-30 19:00:00"))
        self.assertEqual(self.summary("day", "2026-11-30")["alerts"], 3)
        with patch.object(energy, "current_runtime", return_value=None):
            self.assertFalse(insights.count_alert({"kind": "disk.low", "ts": "2026-11-30T18:02:00Z"}))

    def test_on_span_continues_after_a_restart_of_orbit(self):
        self.run_for(600)
        self.runtime.flush()
        restarted = insights.HealthTracker(self.ledger, day_of=utc_day, digests=self.digests)
        restarted.add({}, 0, self.wall.now + 30, "2026-11-30")
        with self.ledger.transaction() as db:
            restarted.flush(db)
        restarted.flushed()
        rows = self.ledger.query("SELECT * FROM on_spans")
        self.assertEqual(len(rows), 1)
        self.assertAlmostEqual(rows[0]["ended_at"] - rows[0]["started_at"], 630, delta=10)


class DigestTests(InsightsCase):
    def arm(self, day="2026-11-30"):
        orbit_alerts.save_alerts({"firstDay": {"enabled": True}}, self.store, day_of=lambda _: day)

    def test_first_day_report_the_next_morning(self):
        self.arm()
        self.run_for(2 * 3600, game="eldenring.exe", cpuTemp=70, gpuTemp=74)
        self.assertEqual(self.digests.check(self.wall.now), [])  # same day
        self.wall.now = utc("2026-12-01 07:30:00")
        self.assertEqual(self.digests.check(self.wall.now), [])  # before 08:00
        self.wall.now = utc("2026-12-01 08:05:00")
        self.runtime.flush()
        events = self.digests.check(self.wall.now)
        self.assertEqual(len(events), 1)
        event = events[0]
        self.assertEqual((event["kind"], event["level"], event["toast"]), ("digest.firstDay", "passive", False))
        self.assertEqual(event["data"], {"range": "day", "date": "2026-11-30"})
        self.assertEqual(event["title"], "Your first day with Orbit")
        self.assertIn("GAMING-PC was on for 2 h", event["body"])
        self.assertIn("all of it ELDEN RING", event["body"])
        self.assertIn("GPU peaked at 74 °C", event["body"])
        self.assertEqual(self.digests.check(self.wall.now + 3600), [])  # once

    def test_first_day_report_is_skipped_when_off_or_too_late(self):
        self.arm()
        self.run_for(600)
        self.runtime.flush()
        self.wall.now = utc("2026-12-05 10:00:00")
        self.assertEqual(self.digests.check(self.wall.now), [])
        self.assertTrue(self.store.get("alertsState")["firstDaySent"])

    def test_first_day_report_needs_the_setting(self):
        self.arm()
        orbit_alerts.save_alerts({"firstDay": {"enabled": False}}, self.store)
        self.run_for(600)
        self.runtime.flush()
        self.wall.now = utc("2026-12-01 09:00:00")
        self.assertEqual(self.digests.check(self.wall.now), [])

    def test_weekly_summary_on_monday_morning_when_turned_on(self):
        self.wall.now = utc("2026-11-25 20:00:00")
        self.run_for(3600, game="cyberpunk2077.exe")
        self.runtime.flush()
        self.wall.now = utc("2026-11-30 09:00:00")
        self.assertEqual(self.digests.check(self.wall.now), [])  # off by default
        orbit_alerts.save_alerts({"weekly": {"enabled": True}}, self.store)
        self.wall.now = utc("2026-11-30 07:00:00")
        self.assertEqual(self.digests.check(self.wall.now), [])  # Monday before 08:00
        self.wall.now = utc("2026-11-30 08:30:00")
        events = self.digests.check(self.wall.now)
        self.assertEqual(len(events), 1)
        self.assertEqual(events[0]["kind"], "digest.weekly")
        self.assertEqual(events[0]["data"], {"range": "week", "date": "2026-11-23"})
        self.assertEqual(events[0]["title"], "Your week on GAMING-PC")
        self.assertIn("played 1 h (most: Cyberpunk 2077)", events[0]["body"])
        self.assertEqual(self.digests.check(self.wall.now + 60), [])
        self.assertEqual(self.ledger.meta(insights.WEEKLY_SENT_META), "2026-11-23")

    def test_weekly_summary_catches_up_until_wednesday_and_needs_time_on(self):
        orbit_alerts.save_alerts({"weekly": {"enabled": True}}, self.store)
        self.wall.now = utc("2026-11-25 20:00:00")
        self.run_for(120)  # 2 minutes: too little for a weekly summary
        self.runtime.flush()
        self.wall.now = utc("2026-12-02 06:00:00")  # Wednesday, any hour
        self.assertEqual(self.digests.check(self.wall.now), [])
        self.assertEqual(self.ledger.meta(insights.WEEKLY_SENT_META), "2026-11-23")
        self.wall.now = utc("2026-12-03 09:00:00")  # Thursday: too late for any week
        self.assertEqual(self.digests.check(self.wall.now), [])

    def test_the_runtime_runs_the_digests(self):
        self.arm()
        self.run_for(1200)
        self.wall.now = utc("2026-12-01 08:00:00")
        self.run_for(130)  # crosses a flush, then the periodic work
        self.assertEqual([event["kind"] for event in self.events], ["digest.firstDay"])


class RouteTests(InsightsCase):
    def test_range_route(self):
        import orbit_agent as agent
        self.run_for(600, game="eldenring.exe", cpuTemp=60)
        headers = {"Authorization": f"Bearer {TOKEN}"}
        with patch.object(agent, "API_TOKEN", TOKEN), \
             patch.object(energy, "current_runtime", return_value=self.runtime), \
             patch.object(energy, "current_price", return_value={"pricePerKWh": 1.0, "currency": "RON"}):
            client = TestClient(agent.app, base_url="https://testserver")
            self.addCleanup(client.close)
            self.assertEqual(client.get("/api/summary", params={"range": "day"}).status_code, 401)
            self.assertEqual(TestClient(agent.app).get("/api/summary", params={"range": "day"}, headers=headers).status_code, 426)
            response = client.get("/api/summary", params={"range": "day"}, headers=headers)
            self.assertEqual(response.status_code, 200)
            body = response.json()
            self.assertEqual(body["range"], "day")
            self.assertEqual(body["games"][0]["name"], "ELDEN RING")
            week = client.get("/api/summary", params={"range": "week", "date": "2026-11-23"}, headers=headers).json()
            self.assertEqual((week["start"], week["end"]), ("2026-11-23", "2026-11-29"))
            self.assertEqual(client.get("/api/summary", params={"range": "year"}, headers=headers).status_code, 422)
            self.assertEqual(client.get("/api/summary", params={"range": "day", "date": "2026-02-30"},
                                        headers=headers).status_code, 422)
            # Far dates are refused, not a 500 from date overflow.
            for far in ("9999-12-31", "0001-01-01", "1999-12-31", "2101-01-01"):
                for range_name in ("day", "week", "month"):
                    self.assertEqual(client.get("/api/summary", params={"range": range_name, "date": far},
                                                headers=headers).status_code, 422, (far, range_name))
            # Without range the monthly summary keeps its own shape.
            self.assertIn("month", client.get("/api/summary", headers=headers).json())
            self.assertIn("summaryRange", client.get("/api/capabilities", headers=headers).json()["features"])


if __name__ == "__main__":
    unittest.main()
