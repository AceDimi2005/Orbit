"""Day / week / month summaries for the apps' Summary page, and the digests that point to it.

`HealthTracker` is one more energy-ledger tracker (see orbit_energy): every telemetry tick adds the
CPU and GPU temperature to today's row of `health_daily` (sums, counts and peaks, games or not), and
extends the PC's current "on" span in `on_spans` (a span ends when no tick came for `ON_GAP_SECONDS`,
so sleep and shutdowns split it). Alerts that reached the event log are counted per day
(`health_daily.alerts`, kinds in `ALERT_KINDS`) through an orbit_events dispatcher. Both tables live in
`ledger.sqlite3` next to energy_daily, game_daily and game_spans, are written with them every 60 s and
are kept as long (400 days).

`GET /api/summary?range=day|week|month[&date=YYYY-MM-DD]` (orbit_summary's route, main token, HTTPS only)
answers `range_summary()` for the period that contains `date` (default: the PC's today). Weeks start on
Monday. Without `range` the route keeps answering the monthly "Wrapped" summary (`?month=`).

    {"range": "week", "start": "2026-11-30", "end": "2026-12-06", "isCurrent": true, "hasData": true,
     "timeOnSeconds": 115200, "gamingSeconds": 40800, "sessions": 9,
     "games": [{"game": "cyberpunk2077", "name": "Cyberpunk 2077", "playSeconds": 30000}, ...],
     "energy": {"kWh": 14.2, "cost": 9.1, "currency": "RON", "isEstimate": true},
     "temperatures": {"cpu": {"peak": 88.0, "average": 61.2}, "gpu": {"peak": 79.0, "average": 58.4}},
     "alerts": 3,
     "days": [{"day": "2026-11-30", "onSeconds": 18000, "gamingSeconds": 7200}, ...],
     "timeline": [{"kind": "on"|"game", "start": "ISO", "end": "ISO", "name": "Cyberpunk 2077"}],
     "previous": {"start", "end", "timeOnSeconds", "gamingSeconds", "kWh"}}

`timeline` is only filled for `range=day` (spans clipped to that day). Temperatures fall back to the
game-only figures of game_daily for days recorded before this tracker existed.

Digests (`HealthTracker.periodic`, once a minute):
- `digest.firstDay` (passive): the morning (from 08:00) after `alerts.firstDay` was first turned on
  (orbit_alerts arms `alertsState.firstDayArmedDay`), a summary of that day. Given up after 3 days.
- `digest.weekly` (passive): Monday from 08:00 (or later until Wednesday when the PC was off) for the
  week that ended, when `alerts.weekly` is on and the PC was on for at least 10 minutes that week.
Both carry `data = {"range", "date"}`; their push link is `orbit://digest?range=…&date=…`.
"""
from datetime import date as Date, timedelta
import logging
import socket
import sqlite3
import threading
import time

import orbit_alerts
import orbit_energy
import orbit_events
import orbit_settings
from orbit_energy import _number, prettify_game_name
from orbit_not_games import history_filter

LOGGER = logging.getLogger("orbit.insights")

ON_GAP_SECONDS = 3 * 60
MIN_SESSION_SECONDS = 60
MAX_GAMES = 10
RANGES = ("day", "week", "month")
ALERT_KINDS = ("temperature.high", "temperature.sustained", "disk.low", "pc.unexpectedShutdown", "download.failed")
DIGEST_HOUR = 8
FIRST_DAY_GIVE_UP_DAYS = 3
WEEKLY_LAST_WEEKDAY = 2  # Monday 0 … Wednesday 2
WEEKLY_MIN_ON_SECONDS = 10 * 60
WEEKLY_SENT_META = "digestWeeklySent"

SCHEMA = """
CREATE TABLE IF NOT EXISTS health_daily (
    day TEXT PRIMARY KEY,
    cpu_temp_sum REAL NOT NULL DEFAULT 0, cpu_temp_count INTEGER NOT NULL DEFAULT 0, cpu_temp_peak REAL,
    gpu_temp_sum REAL NOT NULL DEFAULT 0, gpu_temp_count INTEGER NOT NULL DEFAULT 0, gpu_temp_peak REAL,
    alerts INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS on_spans (
    id INTEGER PRIMARY KEY, started_at REAL NOT NULL, ended_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS on_spans_ended ON on_spans(ended_at);
"""


def ensure_schema(ledger):
    with ledger.transaction() as db:
        for statement in SCHEMA.split(";"):
            if statement.strip():
                db.execute(statement)


def local_day_start(day):
    """Unix time of local midnight at the start of `YYYY-MM-DD` (follows DST like the clock)."""
    return time.mktime(time.strptime(day, "%Y-%m-%d"))


def local_hour(timestamp):
    return time.localtime(timestamp).tm_hour


def _peak(current, value):
    if value is None:
        return current
    return value if current is None else max(current, value)


def _round(value, digits=1):
    return None if value is None else round(value, digits)


def format_duration(seconds):
    minutes = int(round(max(0, seconds) / 60.0))
    hours, minutes = divmod(minutes, 60)
    if hours and minutes:
        return f"{hours} h {minutes} min"
    return f"{hours} h" if hours else f"{minutes} min"


# -- Periods ------------------------------------------------------------------------------------

def parse_day(value):
    """A `YYYY-MM-DD` date in 2000-2100 (like orbit_energy.parse_month), else None. Far dates would overflow
    the week and month arithmetic and the local-time conversions."""
    try:
        day = Date.fromisoformat(value) if isinstance(value, str) and len(value) == 10 else None
    except ValueError:
        return None
    return day if day is not None and 2000 <= day.year <= 2100 else None


def period(range_name, anchor):
    """(first, last) dates of the day, Monday-to-Sunday week or month that contains `anchor`."""
    if range_name == "day":
        return anchor, anchor
    if range_name == "week":
        first = anchor - timedelta(days=anchor.weekday())
        return first, first + timedelta(days=6)
    first = anchor.replace(day=1)
    following = (first.replace(year=first.year + 1, month=1) if first.month == 12
                 else first.replace(month=first.month + 1))
    return first, following - timedelta(days=1)


def previous_anchor(range_name, first):
    return first - timedelta(days=1)


# -- Tracker --------------------------------------------------------------------------------------

class _HealthBucket:
    __slots__ = ("cpu_sum", "cpu_count", "cpu_peak", "gpu_sum", "gpu_count", "gpu_peak")

    def __init__(self):
        self.cpu_sum = self.gpu_sum = 0.0
        self.cpu_count = self.gpu_count = 0
        self.cpu_peak = self.gpu_peak = None


class _OnSpan:
    __slots__ = ("id", "started_at", "ended_at", "dirty")

    def __init__(self, identifier, started_at, ended_at, dirty=True):
        self.id = identifier
        self.started_at = started_at
        self.ended_at = ended_at
        self.dirty = dirty


class HealthTracker:
    """Temperatures, on-time spans and alert counts per day (see the module docstring)."""

    def __init__(self, ledger, *, day_of=orbit_energy.local_day, digests=None):
        self.ledger = ledger
        self.day_of = day_of
        ensure_schema(ledger)
        self.digests = digests if digests is not None else Digests(ledger, day_of=day_of)
        self._pending = {}
        self._span = None
        self._ended = []
        self._assigned = []
        self._resumed = False
        self._alert_lock = threading.Lock()
        self._alerts = {}
        self._alerts_flushing = {}
        self._pruned_day = None

    def add(self, snapshot, dt, now, day, context=None):
        self._extend_on(now)
        if snapshot.get("telemetryAvailable") is False:
            return
        cpu = _number(snapshot.get("cpuTemp"), 1.0, 150.0)
        gpu = _number(snapshot.get("gpuTemp"), 1.0, 150.0)
        if cpu is None and gpu is None:
            return
        bucket = self._pending.get(day)
        if bucket is None:
            bucket = self._pending[day] = _HealthBucket()
        if cpu is not None:
            bucket.cpu_sum += cpu
            bucket.cpu_count += 1
            bucket.cpu_peak = _peak(bucket.cpu_peak, cpu)
        if gpu is not None:
            bucket.gpu_sum += gpu
            bucket.gpu_count += 1
            bucket.gpu_peak = _peak(bucket.gpu_peak, gpu)

    def _extend_on(self, now):
        span = self._span
        if span is None and not self._resumed:
            # After a restart of Orbit (or the boot instance's hand-over) the same "on" span continues.
            self._resumed = True
            rows = self.ledger.query("SELECT * FROM on_spans ORDER BY ended_at DESC, id DESC LIMIT 1")
            if rows and -ON_GAP_SECONDS <= now - rows[0]["ended_at"] <= ON_GAP_SECONDS:
                span = _OnSpan(rows[0]["id"], rows[0]["started_at"], rows[0]["ended_at"], dirty=False)
        if span is not None and 0 <= now - span.ended_at <= ON_GAP_SECONDS:
            span.ended_at = now
            span.dirty = True
        elif span is not None and now < span.ended_at:
            pass  # the clock went back a little: keep the span as it is
        else:
            if span is not None and span.dirty:
                self._ended.append(span)
            span = _OnSpan(None, now, now)
        self._span = span

    def note_alert(self, timestamp):
        day = self.day_of(timestamp)
        with self._alert_lock:
            self._alerts[day] = self._alerts.get(day, 0) + 1

    def flush(self, db):
        self._assigned = []
        for day, bucket in self._pending.items():
            row = db.execute("SELECT * FROM health_daily WHERE day = ?", (day,)).fetchone()
            if row is None:
                db.execute("""INSERT INTO health_daily (day, cpu_temp_sum, cpu_temp_count, cpu_temp_peak,
                              gpu_temp_sum, gpu_temp_count, gpu_temp_peak) VALUES (?, ?, ?, ?, ?, ?, ?)""",
                           (day, bucket.cpu_sum, bucket.cpu_count, bucket.cpu_peak, bucket.gpu_sum, bucket.gpu_count,
                            bucket.gpu_peak))
            else:
                db.execute("""UPDATE health_daily SET cpu_temp_sum = cpu_temp_sum + ?, cpu_temp_count = cpu_temp_count + ?,
                              cpu_temp_peak = ?, gpu_temp_sum = gpu_temp_sum + ?, gpu_temp_count = gpu_temp_count + ?,
                              gpu_temp_peak = ? WHERE day = ?""",
                           (bucket.cpu_sum, bucket.cpu_count, _peak(row["cpu_temp_peak"], bucket.cpu_peak),
                            bucket.gpu_sum, bucket.gpu_count, _peak(row["gpu_temp_peak"], bucket.gpu_peak), day))
        with self._alert_lock:
            self._alerts_flushing = dict(self._alerts)
        for day, count in self._alerts_flushing.items():
            db.execute("INSERT INTO health_daily (day, alerts) VALUES (?, ?) "
                       "ON CONFLICT(day) DO UPDATE SET alerts = alerts + excluded.alerts", (day, count))
        for span in self._ended + ([self._span] if self._span is not None else []):
            if not span.dirty:
                continue
            if span.id is None:
                cursor = db.execute("INSERT INTO on_spans (started_at, ended_at) VALUES (?, ?)",
                                    (span.started_at, span.ended_at))
                self._assigned.append((span, cursor.lastrowid))
            else:
                db.execute("UPDATE on_spans SET ended_at = MAX(ended_at, ?) WHERE id = ?", (span.ended_at, span.id))
                self._assigned.append((span, span.id))

    def flushed(self):
        for span, identifier in self._assigned:
            span.id = identifier
            span.dirty = False
        self._assigned = []
        self._ended = []
        self._pending.clear()
        with self._alert_lock:
            for day, count in self._alerts_flushing.items():
                left = self._alerts.get(day, 0) - count
                if left > 0:
                    self._alerts[day] = left
                else:
                    self._alerts.pop(day, None)
            self._alerts_flushing = {}

    def periodic(self, now):
        day = self.day_of(now)
        if day != self._pruned_day:
            self._pruned_day = day
            cutoff = now - orbit_energy.RETENTION_DAYS * 86400
            try:
                with self.ledger.transaction() as db:
                    db.execute("DELETE FROM health_daily WHERE day < ?", (time.strftime("%Y-%m-%d", time.gmtime(cutoff)),))
                    db.execute("DELETE FROM on_spans WHERE ended_at < ?", (cutoff,))
            except (sqlite3.Error, RuntimeError):
                LOGGER.warning("Could not remove old health rows", exc_info=True)
        self.digests.check(now)


def count_alert(event):
    """orbit_events dispatcher: counts the alerts of the day for the Summary page. Never raises."""
    try:
        if not isinstance(event, dict) or event.get("kind") not in ALERT_KINDS:
            return False
        runtime = orbit_energy.current_runtime()
        if runtime is None:
            return False
        tracker = next((item for item in runtime.trackers if isinstance(item, HealthTracker)), None)
        if tracker is None:
            return False
        try:
            timestamp = orbit_events.event_epoch(event)
        except (KeyError, TypeError, ValueError):
            timestamp = time.time()
        tracker.note_alert(timestamp)
        return True
    except Exception:
        LOGGER.debug("Could not count an alert", exc_info=True)
        return False


# -- Summaries -----------------------------------------------------------------------------------

def _iso(seconds):
    return orbit_energy.iso_utc(seconds)


def _totals(ledger, first, last, price):
    """Energy, on-time and play totals of [first, last] (date strings, inclusive)."""
    energy_rows = ledger.query("SELECT * FROM energy_daily WHERE day >= ? AND day <= ?", (first, last))
    currency, unit = orbit_energy._month_costing(energy_rows, price)
    on, wh, cost, costed = 0.0, 0.0, 0.0, False
    per_day_on = {}
    for row in energy_rows:
        on += row["seconds"]
        wh += row["wall_wh"]
        per_day_on[row["day"]] = per_day_on.get(row["day"], 0.0) + row["seconds"]
        value = orbit_energy.row_cost(row, currency, unit)
        if value is not None:
            cost += value
            costed = True
    play_rows = ledger.query(f"SELECT * FROM game_daily WHERE day >= ? AND day <= ? AND {history_filter()}", (first, last))
    return {"on": on, "wh": wh, "cost": cost if costed else (0.0 if currency else None), "currency": currency,
            "perDayOn": per_day_on, "playRows": play_rows}


def range_summary(ledger, range_name, anchor, price, *, now, day_of=orbit_energy.local_day,
                  day_start=local_day_start):
    """The `GET /api/summary?range=` object (flush the ledger first). `anchor` is a date."""
    if range_name not in RANGES:
        raise ValueError("range must be day, week or month.")
    ensure_schema(ledger)
    first, last = period(range_name, anchor)
    first_text, last_text = first.isoformat(), last.isoformat()
    totals = _totals(ledger, first_text, last_text, price)

    games, per_day_play = {}, {}
    cpu_peak_games = gpu_peak_games = None
    for row in totals["playRows"]:
        game = games.setdefault(row["game"], {"name": None, "play": 0.0})
        game["name"] = row["display_name"] or game["name"]
        game["play"] += row["play_seconds"]
        per_day_play[row["day"]] = per_day_play.get(row["day"], 0.0) + row["play_seconds"]
        cpu_peak_games = _peak(cpu_peak_games, row["cpu_temp_peak"])
        gpu_peak_games = _peak(gpu_peak_games, row["gpu_temp_peak"])
    game_list = [{"game": key, "name": value["name"] or prettify_game_name(key), "playSeconds": int(round(value["play"]))}
                 for key, value in games.items() if value["play"] >= 1]
    game_list.sort(key=lambda item: (-item["playSeconds"], item["name"]))
    gaming = sum(item["playSeconds"] for item in game_list)

    health = ledger.query("SELECT * FROM health_daily WHERE day >= ? AND day <= ?", (first_text, last_text))
    temperatures = {}
    for sensor, peak_fallback, avg_rows in (("cpu", cpu_peak_games, "cpu"), ("gpu", gpu_peak_games, "gpu")):
        total = sum(row[f"{sensor}_temp_sum"] for row in health)
        count = sum(row[f"{sensor}_temp_count"] for row in health)
        peak = None
        for row in health:
            peak = _peak(peak, row[f"{sensor}_temp_peak"])
        if count == 0:
            # Days before the tracker existed: what games recorded.
            total = sum(row[f"{sensor}_temp_sum"] for row in totals["playRows"])
            count = sum(row[f"{sensor}_temp_count"] for row in totals["playRows"])
            peak = peak_fallback
        temperatures[sensor] = {"peak": _round(peak), "average": _round(total / count) if count else None}
    alerts = sum(row["alerts"] or 0 for row in health)

    start_at = day_start(first_text)
    end_at = day_start((last + timedelta(days=1)).isoformat())
    spans = ledger.query(f"""SELECT * FROM game_spans WHERE ended_at >= ? AND started_at < ? AND {history_filter()}
                             ORDER BY started_at""", (start_at, end_at))
    sessions = sum(1 for row in spans if row["ended_at"] - row["started_at"] >= MIN_SESSION_SECONDS
                   and start_at <= row["started_at"] < end_at)

    timeline = []
    if range_name == "day":
        clip_end = min(end_at, now)
        on_rows = ledger.query("SELECT * FROM on_spans WHERE ended_at >= ? AND started_at < ? ORDER BY started_at",
                               (start_at, end_at))
        for kind, rows in (("on", on_rows), ("game", spans)):
            for row in rows:
                begin, finish = max(row["started_at"], start_at), min(row["ended_at"], clip_end)
                if finish - begin < (MIN_SESSION_SECONDS if kind == "game" else 1):
                    continue
                item = {"kind": kind, "start": _iso(begin), "end": _iso(finish)}
                if kind == "game":
                    item["name"] = row["display_name"] or prettify_game_name(row["game"])
                timeline.append(item)
        timeline.sort(key=lambda item: (item["start"], item["kind"] != "on"))

    days = []
    cursor = first
    while cursor <= last:
        key = cursor.isoformat()
        days.append({"day": key, "onSeconds": int(round(totals["perDayOn"].get(key, 0.0))),
                     "gamingSeconds": int(round(per_day_play.get(key, 0.0)))})
        cursor += timedelta(days=1)

    previous_first, previous_last = period(range_name, previous_anchor(range_name, first))
    previous = _totals(ledger, previous_first.isoformat(), previous_last.isoformat(), price)
    previous_play = sum(row["play_seconds"] for row in previous["playRows"])

    today = day_of(now)
    on_seconds = int(round(totals["on"]))
    return {
        "range": range_name,
        "start": first_text,
        "end": last_text,
        "isCurrent": first_text <= today <= last_text,
        "hasData": on_seconds > 0 or gaming > 0,
        "timeOnSeconds": on_seconds,
        "gamingSeconds": gaming,
        "sessions": sessions,
        "games": game_list[:MAX_GAMES],
        "energy": {"kWh": round(totals["wh"] / 1000.0, 3), "cost": _round(totals["cost"], 2),
                   "currency": totals["currency"], "isEstimate": True},
        "temperatures": temperatures,
        "alerts": int(alerts),
        "days": days,
        "timeline": timeline,
        "previous": {"start": previous_first.isoformat(), "end": previous_last.isoformat(),
                     "timeOnSeconds": int(round(previous["on"])), "gamingSeconds": int(round(previous_play)),
                     "kWh": round(previous["wh"] / 1000.0, 3)},
    }


# -- Digests ---------------------------------------------------------------------------------------

def digest_link(range_name, day):
    return f"orbit://digest?range={range_name}&date={day}"


class Digests:
    """The first-day report and the weekly summary (see the module docstring)."""

    def __init__(self, ledger, *, day_of=orbit_energy.local_day, hour_of=local_hour, emit=None, store=None,
                 config=orbit_alerts.current_alerts, hostname=None, price=None, day_start=local_day_start,
                 log_ready=None):
        self.ledger = ledger
        self.day_of = day_of
        self.hour_of = hour_of
        self._emit = emit
        self._store = store
        self._config = config
        self._hostname = hostname
        self._price = price
        self._day_start = day_start
        self._log_ready = log_ready or (lambda: orbit_events.current_log() is not None)

    def _settings(self):
        return self._store if self._store is not None else orbit_settings.shared_store()

    def _summary(self, range_name, anchor, now):
        price = self._price() if self._price is not None else orbit_energy.current_price(self._store)
        return range_summary(self.ledger, range_name, anchor, price, now=now, day_of=self.day_of,
                             day_start=self._day_start)

    def _send(self, kind, title, body, range_name, day):
        try:
            return (self._emit or orbit_events.emit)(kind, title, body, level="passive",
                                                     data={"range": range_name, "date": day}, toast=False)
        except Exception:
            LOGGER.exception("Could not record the %s digest", kind)
            return None

    def check(self, now):
        """Returns the events it emitted (normally none)."""
        emitted = []
        try:
            config = self._config()
        except Exception:
            return emitted
        if not self._log_ready():
            return emitted
        for check in (self._first_day, self._weekly):
            try:
                event = check(now, config)
            except (sqlite3.Error, RuntimeError):
                LOGGER.warning("A digest check could not read the ledger", exc_info=True)
                event = None
            if event is not None:
                emitted.append(event)
        return emitted

    def _first_day(self, now, config):
        settings = self._settings()
        try:
            state = settings.get(orbit_alerts.STATE_SECTION, {}) or {}
        except Exception:
            return None
        armed = parse_day(state.get("firstDayArmedDay")) if isinstance(state, dict) else None
        if armed is None or state.get("firstDaySent"):
            return None
        today = parse_day(self.day_of(now))
        if today is None or today <= armed:
            return None
        if (today - armed).days > FIRST_DAY_GIVE_UP_DAYS:
            settings.update(orbit_alerts.STATE_SECTION, {"firstDaySent": True})
            return None
        if self.hour_of(now) < DIGEST_HOUR and (today - armed).days == 1:
            return None
        if not (config.get("firstDay") or {}).get("enabled"):
            return None
        summary = self._summary("day", armed, now)
        settings.update(orbit_alerts.STATE_SECTION, {"firstDaySent": True})
        if not summary["hasData"]:
            return None
        name = self._hostname or socket.gethostname()
        parts = [f"{name} was on for {format_duration(summary['timeOnSeconds'])}."]
        if summary["games"]:
            top = summary["games"][0]["name"]
            parts.append(f"You played {format_duration(summary['gamingSeconds'])}"
                         + (f", most of it {top}." if len(summary["games"]) > 1 else f", all of it {top}."))
        gpu = summary["temperatures"]["gpu"]["peak"]
        cpu = summary["temperatures"]["cpu"]["peak"]
        if gpu is not None or cpu is not None:
            parts.append(f"{'GPU' if gpu is not None else 'CPU'} peaked at {gpu if gpu is not None else cpu:.0f} °C.")
        return self._send("digest.firstDay", "Your first day with Orbit", " ".join(parts), "day", armed.isoformat())

    def _weekly(self, now, config):
        if not (config.get("weekly") or {}).get("enabled"):
            return None
        today = parse_day(self.day_of(now))
        if today is None or today.weekday() > WEEKLY_LAST_WEEKDAY:
            return None
        if today.weekday() == 0 and self.hour_of(now) < DIGEST_HOUR:
            return None
        week_start = (today - timedelta(days=today.weekday() + 7))
        sent = self.ledger.meta(WEEKLY_SENT_META)
        if sent is not None and sent >= week_start.isoformat():
            return None
        summary = self._summary("week", week_start, now)
        # Remember first: a crash right after must not announce the week twice.
        self.ledger.set_meta(WEEKLY_SENT_META, week_start.isoformat())
        if summary["timeOnSeconds"] < WEEKLY_MIN_ON_SECONDS:
            return None
        name = self._hostname or socket.gethostname()
        parts = [f"On for {format_duration(summary['timeOnSeconds'])}"]
        if summary["gamingSeconds"] >= 60:
            text = f"played {format_duration(summary['gamingSeconds'])}"
            if summary["games"]:
                text += f" (most: {summary['games'][0]['name']})"
            parts.append(text)
        if summary["alerts"]:
            parts.append(f"{summary['alerts']} alert{'s' if summary['alerts'] != 1 else ''}")
        body = " · ".join(parts) + ". Open Orbit for the whole week."
        return self._send("digest.weekly", f"Your week on {name}", body, "week", week_start.isoformat())
