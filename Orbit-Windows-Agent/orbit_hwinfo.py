"""HWiNFO as an optional sensor source: read-only snapshots of its shared memory (`Global\\HWiNFO_SENS_SM2`).

HWiNFO publishes every sensor it polls (temperatures, voltages, fans, power, clocks, usage, ...) in a
named file mapping when "Shared Memory Support" is on in its settings. Orbit only opens that mapping
for reading (`orbit_shared_memory.read_mapping`: no write access, no injection, no HWiNFO binaries or
SDK files shipped). The layout is the one the public readers use; this file is an independent
implementation of it, all little-endian and byte-packed:

  header (44 bytes, newer HWiNFO builds may append more; offsets below come from the header itself)
    u32 signature   0x53695748 (the bytes "HWiS"); HWiNFO writes another value when it closes the mapping
    u32 version     2 in current builds (1 in 6.x)
    u32 revision
    i64 poll_time   Unix time of HWiNFO's last polling pass (`__time64_t`)
    u32 sensor_offset, sensor_size, sensor_count
    u32 reading_offset, reading_size, reading_count
  sensor element (264 bytes; version 2 appends `char utfName[128]`, UTF-8)
    u32 id, u32 instance, char name_original[128], char name_user[128]      (ANSI)
  reading element (316 bytes; version 2 appends `char utfLabel[128]; char utfUnit[16]`, UTF-8)
    u32 type, u32 sensor_index, u32 id, char label_original[128], char label_user[128], char unit[16]
    f64 value, f64 min, f64 max, f64 avg
  reading type: 0 none, 1 temperature, 2 voltage, 3 fan, 4 current, 5 power, 6 clock, 7 usage, 8 other

Sizes and offsets always come from the header, so a longer element (a newer revision) still parses
and an unknown trailing part is ignored. A shorter element than the fields Orbit needs is refused.

Freshness. The free version of HWiNFO switches shared memory off after about 12 hours (Pro has no
limit), and a hung HWiNFO leaves the last values in place. A snapshot counts as live only when
HWiNFO's `poll_time` is recent (or, for a clock that disagrees with ours, when `poll_time` keeps
advancing between our reads). Anything else is reported as why it isn't live, never as old numbers.

Sensor source setting (`sensors.source` in settings.json): "auto" (HWiNFO when live, otherwise the
usual Afterburner / LibreHardwareMonitor / system sensors), "hwinfo" (only HWiNFO) or "builtin"
(never HWiNFO).
"""
import json
import logging
import math
import os
import re
import struct
import threading
import time
from dataclasses import dataclass, field

from fastapi import APIRouter, Body, Depends, HTTPException, Query

import orbit_settings

LOGGER = logging.getLogger("orbit.hwinfo")

MAPPING_NAME = "Global\\HWiNFO_SENS_SM2"
SIGNATURE = 0x53695748  # the bytes "HWiS" read as a little-endian u32
SIGNATURE_CLOSED_BYTES = (b"DEAD", b"DAED")  # ASCII "DEAD" or C multi-char 'DEAD' (little-endian)
SIGNATURE_CLOSED_VALUES = (0, 0xDEADDEAD, 0xDEADBEEF)
SOURCE_NAME = "HWiNFO"
SETTINGS_SECTION = "sensors"
SOURCE_CHOICES = ("auto", "hwinfo", "builtin")
DEFAULT_CHOICE = "auto"

_HEADER = struct.Struct("<IIIqIIIIII")
_SENSOR = struct.Struct("<II128s128s")
_READING = struct.Struct("<III128s128s16s4d")
_SENSOR_UTF_OFFSET = _SENSOR.size                       # char utfName[128]
_READING_UTF_LABEL_OFFSET = _READING.size               # char utfLabel[128]
_READING_UTF_UNIT_OFFSET = _READING.size + 128          # char utfUnit[16]
_MAX_SENSORS = 2048
_MAX_READINGS = 20000
_MAX_BYTES = 8 * 1024 * 1024
DEFAULT_MAX_AGE = 10.0  # seconds; HWiNFO polls every 2 s unless the user changed it
_FUTURE_TOLERANCE = 5.0

TYPE_NAMES = ("none", "temperature", "voltage", "fan", "current", "power", "clock", "usage", "other")
_NONE, _TEMP, _VOLT, _FAN, _CURRENT, _POWER, _CLOCK, _USAGE, _OTHER = range(9)

# The fields sensor_metrics() promises, so a HWiNFO result drops in where the other sources' go.
CPU_FIELDS = ("cpuTemp", "liquidTemp", "cpuPowerWatts", "cpuFanRPM", "cpuClockMHz", "cpuClockSource")
GPU_FIELDS = ("gpuTemp", "gpuUsage", "gpuPowerWatts", "gpuFanPercent", "vramUsedGB", "vramTotalGB")
RESULT_FIELDS = CPU_FIELDS + GPU_FIELDS + ("gpuSensorName", "gpuSensorSource", "sensorSource", "sensorStatus")

_READING_ID = re.compile(r"[0-9a-f]{1,8}:\d{1,10}:[0-9a-f]{1,8}")

STATES = ("live", "notRunning", "inactive", "stale", "error", "unavailable")

HELP_ENABLE = ("In HWiNFO, open Settings and turn on Shared Memory Support, then keep HWiNFO running "
               "(Sensors-only mode is fine).")
_MESSAGES = {
    "unavailable": "HWiNFO runs on Windows PCs only.",
    "notRunning": "HWiNFO isn't sharing its sensors. Start HWiNFO and turn on Shared Memory Support in its settings.",
    "inactive": ("HWiNFO switched shared memory off. The free version does that after about 12 hours: "
                 "turn Shared Memory Support off and on again in HWiNFO's settings, restart HWiNFO, or use HWiNFO Pro."),
    "stale": "HWiNFO stopped updating its sensors. Check that HWiNFO is still running and not paused.",
    "error": "HWiNFO's shared memory has a layout Orbit can't read.",
}


class HWiNFOError(ValueError):
    """The mapping is there but not usable; `code` is one of STATES."""

    def __init__(self, code, message):
        super().__init__(message)
        self.code = code


# --- Snapshot ------------------------------------------------------------------------------------

@dataclass(frozen=True)
class Sensor:
    index: int
    sensor_id: int
    instance: int
    name: str            # as shown (renamed by the user, UTF-8 when HWiNFO provides it)
    original: str        # HWiNFO's own English name; what the heuristics match
    kind: str            # cpu, gpu, drive, network, memory, other


@dataclass(frozen=True)
class Reading:
    type: int
    sensor_index: int
    reading_id: int
    label: str
    original: str
    unit: str
    value: float
    minimum: float | None
    maximum: float | None
    average: float | None

    @property
    def type_name(self):
        return TYPE_NAMES[self.type] if 0 <= self.type < len(TYPE_NAMES) else "other"


@dataclass(frozen=True)
class Snapshot:
    version: int
    revision: int
    poll_time: int
    polling_period_ms: int | None
    sensors: tuple
    readings: tuple


def _clean(blob, encoding):
    raw = bytes(blob).split(b"\0", 1)[0]
    return " ".join(raw.decode(encoding, errors="replace").split())


def _utf(data, offset, length, fallback):
    """The UTF-8 twin of an ANSI field when this HWiNFO version has one and it is valid."""
    if offset + length > len(data):
        return fallback
    raw = bytes(data[offset:offset + length]).split(b"\0", 1)[0]
    if not raw:
        return fallback
    try:
        text = " ".join(raw.decode("utf-8").split())
    except UnicodeDecodeError:
        return fallback
    return text or fallback


def _finite(value):
    return float(value) if isinstance(value, float) and math.isfinite(value) else None


def _sensor_kind(name):
    lowered = name.casefold()
    if lowered.startswith("cpu [#"):
        return "cpu"
    if re.match(r"^(?:[di])?gpu \[#", lowered):
        return "gpu"
    if lowered.startswith(("drive:", "s.m.a.r.t.:", "smart:")):
        return "drive"
    if lowered.startswith("network:"):
        return "network"
    if lowered.startswith("memory timings") or re.match(r"^(?:ddr\d+\s+)?dimm\b", lowered):
        return "memory"
    return "other"


def parse_snapshot(data, now=None):
    """One bounded snapshot. Raises HWiNFOError('inactive'|'error'|'stale') when it isn't usable.

    Freshness by wall clock only; `HWiNFOSource` adds the clock-skew tolerant check on top.
    """
    snapshot = _parse(data)
    now = time.time() if now is None else float(now)
    age = now - snapshot.poll_time
    if not -_FUTURE_TOLERANCE <= age <= max_age_for(snapshot):
        raise HWiNFOError("stale", _MESSAGES["stale"])
    return snapshot


def max_age_for(snapshot):
    period = snapshot.polling_period_ms
    if period:
        return min(120.0, max(DEFAULT_MAX_AGE, period * 3 / 1000.0 + 2))
    return DEFAULT_MAX_AGE


def _parse(data):
    if not isinstance(data, (bytes, bytearray, memoryview)) or len(data) < _HEADER.size:
        raise HWiNFOError("error", "HWiNFO's shared memory is incomplete.")
    if len(data) > _MAX_BYTES:
        raise HWiNFOError("error", "HWiNFO's shared memory is larger than Orbit reads.")
    (signature, version, revision, poll_time, sensor_offset, sensor_size, sensor_count,
     reading_offset, reading_size, reading_count) = _HEADER.unpack_from(data)
    if signature != SIGNATURE:
        closed = bytes(data[:4]) in SIGNATURE_CLOSED_BYTES or signature in SIGNATURE_CLOSED_VALUES
        raise HWiNFOError("inactive", _MESSAGES["inactive"]) if closed else HWiNFOError("error", _MESSAGES["error"])
    if version < 1:
        raise HWiNFOError("error", _MESSAGES["error"])
    if (sensor_count > _MAX_SENSORS or reading_count > _MAX_READINGS or
            (sensor_count and sensor_size < _SENSOR.size) or (reading_count and reading_size < _READING.size) or
            sensor_offset < _HEADER.size or reading_offset < _HEADER.size or
            sensor_offset + sensor_size * sensor_count > len(data) or
            reading_offset + reading_size * reading_count > len(data)):
        raise HWiNFOError("error", "HWiNFO's shared memory sizes are invalid or truncated.")
    if poll_time <= 0:
        raise HWiNFOError("stale", _MESSAGES["stale"])

    # Newer headers carry the polling period (ms) right after the classic 44 bytes. Only used to
    # tolerate a user's slower polling, and only when the value is plausible.
    period = None
    if min(sensor_offset, reading_offset) >= _HEADER.size + 4:
        candidate = struct.unpack_from("<I", data, _HEADER.size)[0]
        if 100 <= candidate <= 600_000:
            period = candidate

    utf_sensor = version >= 2 and sensor_size >= _SENSOR_UTF_OFFSET + 128
    utf_reading = version >= 2 and reading_size >= _READING_UTF_UNIT_OFFSET + 16
    sensors = []
    for index in range(sensor_count):
        offset = sensor_offset + index * sensor_size
        sensor_id, instance, original, user = _SENSOR.unpack_from(data, offset)
        original_text = _clean(original, "cp1252")
        name = _clean(user, "cp1252") or original_text
        if utf_sensor:
            name = _utf(data, offset + _SENSOR_UTF_OFFSET, 128, name)
        sensors.append(Sensor(index, sensor_id, instance, name or f"Sensor {index}",
                              original_text or name, _sensor_kind(original_text or name)))

    readings = []
    for index in range(reading_count):
        offset = reading_offset + index * reading_size
        kind, sensor_index, reading_id, original, user, unit, value, low, high, mean = _READING.unpack_from(data, offset)
        value = _finite(value)
        if value is None:
            continue
        original_text = _clean(original, "cp1252")
        label = _clean(user, "cp1252") or original_text
        unit_text = _clean(unit, "cp1252")
        if utf_reading:
            label = _utf(data, offset + _READING_UTF_LABEL_OFFSET, 128, label)
            unit_text = _utf(data, offset + _READING_UTF_UNIT_OFFSET, 16, unit_text)
        readings.append(Reading(kind if kind <= _OTHER else _OTHER, sensor_index, reading_id, label or original_text,
                                original_text or label, unit_text, value, _finite(low), _finite(high), _finite(mean)))
    return Snapshot(version, revision, int(poll_time), period, tuple(sensors), tuple(readings))


# --- Reading and freshness -----------------------------------------------------------------------

def _default_reader():
    from orbit_shared_memory import read_mapping
    return read_mapping(MAPPING_NAME)


@dataclass
class SourceState:
    code: str
    message: str
    snapshot: Snapshot | None = None
    poll_age: float | None = None

    @property
    def live(self):
        return self.code == "live" and self.snapshot is not None


class HWiNFOSource:
    """Polls the mapping at most once per `min_interval` seconds and decides whether it is live.

    `reader()` returns the mapping's bytes or raises OSError (HWiNFO absent / not sharing). Clocks and
    the reader are injectable for tests.
    """

    def __init__(self, reader=None, clock=time.time, monotonic=time.monotonic, min_interval=1.0, platform_ok=None):
        self._reader = reader or _default_reader
        self._clock = clock
        self._monotonic = monotonic
        self._min_interval = min_interval
        self._platform_ok = (os.name == "nt") if platform_ok is None else platform_ok
        self._lock = threading.Lock()
        self._state = None
        self._checked = -math.inf
        self._last_poll_time = None
        self._last_change = None
        self._seen_change = False

    def poll(self, force=False):
        with self._lock:
            now = self._monotonic()
            if not force and self._state is not None and now - self._checked < self._min_interval:
                return self._state
            self._state = self._read(now)
            self._checked = now
            return self._state

    def _read(self, now):
        if not self._platform_ok:
            return SourceState("unavailable", _MESSAGES["unavailable"])
        try:
            data = self._reader()
        except OSError as error:
            self._forget()
            # A torn read (the producer was mid-update) says so in its message; the mapping exists.
            if "changed during reading" in str(error):
                return self._state if self._state is not None and self._state.live and now - self._checked < 15 else \
                    SourceState("error", "HWiNFO was updating its sensors while Orbit read them. Trying again.")
            return SourceState("notRunning", _MESSAGES["notRunning"])
        except Exception:
            LOGGER.exception("Reading HWiNFO's shared memory failed")
            return SourceState("error", _MESSAGES["error"])
        try:
            snapshot = _parse(data)
        except HWiNFOError as error:
            self._forget()
            return SourceState(error.code, str(error))
        wall_age = self._clock() - snapshot.poll_time
        if snapshot.poll_time != self._last_poll_time:
            if self._last_poll_time is not None:
                self._seen_change = True
            self._last_poll_time = snapshot.poll_time
            self._last_change = now
        limit = max_age_for(snapshot)
        fresh_by_clock = -_FUTURE_TOLERANCE <= wall_age <= limit
        # Our clock may disagree with the one that wrote poll_time (time zone, unsynchronised PCs):
        # a poll_time that keeps moving is just as alive.
        fresh_by_progress = self._seen_change and self._last_change is not None and now - self._last_change <= limit
        if not (fresh_by_clock or fresh_by_progress):
            return SourceState("stale", _MESSAGES["stale"], None, round(max(wall_age, 0), 1))
        return SourceState("live", "HWiNFO is sharing its sensors.", snapshot, round(max(wall_age, 0), 1))

    def _forget(self):
        self._last_poll_time = None
        self._last_change = None
        self._seen_change = False


_SOURCE = HWiNFOSource()


def source():
    return _SOURCE


def set_source(replacement):
    """Swaps the process-wide source (tests); None restores a real one."""
    global _SOURCE
    _SOURCE = replacement or HWiNFOSource()


# --- Setting -------------------------------------------------------------------------------------

def current_choice(store=None):
    """"auto", "hwinfo" or "builtin"; anything unreadable or unknown means "auto"."""
    try:
        section = (store or orbit_settings.shared_store()).get(SETTINGS_SECTION, {})
    except Exception:
        LOGGER.warning("Could not read the sensor source setting", exc_info=True)
        return DEFAULT_CHOICE
    value = section.get("source") if isinstance(section, dict) else None
    return value if value in SOURCE_CHOICES else DEFAULT_CHOICE


def save_choice(choice, store=None):
    if choice not in SOURCE_CHOICES:
        raise ValueError("Choose Automatic, HWiNFO or Standard sensors.")
    (store or orbit_settings.shared_store()).update(SETTINGS_SECTION, {"source": choice})
    return choice


# --- Mapping to Orbit's metrics ------------------------------------------------------------------

_SCALE = {"b": 1 / 1024 ** 3, "kb": 1 / 1024 ** 2, "mb": 1 / 1024, "gb": 1.0, "tb": 1024.0,
          "kib": 1 / 1024 ** 2, "mib": 1 / 1024, "gib": 1.0}


def _unit(reading):
    return reading.unit.casefold().replace("°", "").replace("º", "").replace(" ", "")


def _celsius(reading):
    unit = _unit(reading)
    if reading.type != _TEMP:
        return None
    if unit in ("c", ""):
        value = reading.value
    elif unit == "f":
        value = (reading.value - 32) * 5 / 9
    else:
        return None
    return value if -50 <= value <= 250 else None


def _norm(text):
    return " ".join(text.casefold().split())


def _first(rows, names, convert=lambda row: row.value):
    """The first reading whose label equals a name, trying names in priority order."""
    for name in names:
        for row in rows:
            if row.label_key == name:
                value = convert(row)
                if value is not None:
                    return value
    return None


def _first_size(sizes, names):
    for name in names:
        for row, scale in sizes:
            if row.label_key == name:
                return row.value * scale
    return None


@dataclass(frozen=True)
class _Row:
    reading: Reading
    sensor: Sensor | None
    label_key: str
    sensor_key: str

    def __getattr__(self, name):  # type, unit, value ... of the reading
        return getattr(self.reading, name)


def _rows(snapshot):
    by_index = {sensor.index: sensor for sensor in snapshot.sensors}
    rows = []
    for reading in snapshot.readings:
        sensor = by_index.get(reading.sensor_index)
        rows.append(_Row(reading, sensor, _norm(reading.original), _norm(sensor.original) if sensor else ""))
    return rows


def _adapter_rank(name):
    lowered = name.casefold()
    if lowered.startswith("igpu ["):
        return 2
    if "nvidia" in lowered:
        return 0
    if lowered.startswith("dgpu [") or any(token in lowered for token in ("radeon rx", "radeon pro", "radeon vii", "arc ", "instinct")):
        return 1
    return 2  # integrated (UHD, Iris, "Radeon Graphics", Vega)


def _gpu_name(sensor_name):
    return re.sub(r"^(?:[di])?gpu \[#\d+\]:\s*", "", sensor_name, flags=re.IGNORECASE).strip().rstrip(":").strip()


def _select_gpu(rows):
    """Rows of one display adapter (never a mix); lowest rank first, then lowest `[#n]`."""
    adapters = {}
    for row in rows:
        match = re.match(r"^(?:[di])?gpu \[#(\d+)\]", row.sensor_key)
        if match:
            adapters.setdefault(int(match[1]), []).append(row)
    if not adapters:
        return None, []
    index = min(adapters, key=lambda number: (_adapter_rank(adapters[number][0].sensor.original), number))
    return index, adapters[index]


def _select_cpu(rows):
    packages = {}
    for row in rows:
        match = re.match(r"^cpu \[#(\d+)\]", row.sensor_key)
        if match:
            packages.setdefault(int(match[1]), []).append(row)
    return packages[min(packages)] if packages else []


def metrics_from(snapshot):
    """Orbit's sensor fields (the same ones Afterburner / LibreHardwareMonitor fill) from a live snapshot."""
    result = dict.fromkeys(RESULT_FIELDS)
    rows = _rows(snapshot)
    cpu = _select_cpu(rows)

    def kind(rows_, type_, unit=None):
        return [r for r in rows_ if r.type == type_ and (unit is None or _unit(r) == unit)]

    temperatures = kind(cpu, _TEMP)
    result["cpuTemp"] = _first(temperatures, ("cpu package", "cpu (tctl/tdie)", "cpu tctl/tdie", "cpu tdie",
                                              "cpu die (average)", "core max", "cpu (tctl)"), _celsius)
    if result["cpuTemp"] is None:
        cores = [v for r in temperatures if re.fullmatch(r"(?:cpu )?core #?\d+(?: \(.*\))?", r.label_key)
                 for v in [_celsius(r)] if v is not None]
        result["cpuTemp"] = max(cores) if cores else None
    result["cpuPowerWatts"] = _first(kind(cpu, _POWER, "w"), ("cpu package power", "cpu ppt", "package power",
                                                                 "cpu total power"))
    clocks = [r.value for r in kind(cpu, _CLOCK, "mhz") if re.fullmatch(r"core \d+ clock(?: \(.*\))?", r.label_key) and r.value > 0]
    if clocks:
        result["cpuClockMHz"] = round(sum(clocks) / len(clocks), 1)
        result["cpuClockSource"] = "HWiNFO · core average"
    else:
        for name, source_text in (("average effective clock", "HWiNFO · effective average"),
                                  ("cpu clock", "HWiNFO · CPU clock"), ("core clock", "HWiNFO · CPU clock")):
            value = _first(kind(cpu, _CLOCK, "mhz"), (name,))
            if value:
                result["cpuClockMHz"] = round(value, 1)
                result["cpuClockSource"] = source_text
                break
    others = [r for r in rows if r.sensor is None or r.sensor.kind != "gpu"]
    # A CPU fan comes from the board's own sensor chip: "CPU", "CPU Fan", "CPU_FAN". Not CPU_OPT, not a pump.
    fans = [r for r in kind(others, _FAN, "rpm") if re.fullmatch(r"cpu(?:[ _]?fan)?(?: ?#?1)?", r.label_key)]
    result["cpuFanRPM"] = fans[0].value if fans else None
    liquids = [v for r in kind(others, _TEMP) if re.search(r"liquid|coolant|water", r.label_key)
               for v in [_celsius(r)] if v is not None]
    result["liquidTemp"] = liquids[0] if liquids else None

    _, gpu = _select_gpu(rows)
    if gpu:
        result["gpuSensorName"] = _gpu_name(gpu[0].sensor.name) or None
        result["gpuSensorSource"] = SOURCE_NAME
        result["gpuTemp"] = _first(kind(gpu, _TEMP), ("gpu temperature", "gpu core temperature", "gpu edge temperature"), _celsius)
        usage = _first(kind(gpu, _USAGE, "%"), ("gpu core load", "gpu utilization", "gpu d3d usage"))
        result["gpuUsage"] = usage if usage is not None and 0 <= usage <= 100 else None
        result["gpuPowerWatts"] = _first(kind(gpu, _POWER, "w"), ("total board power (tbp)", "total board power",
                                                                   "total graphics power (tgp)", "total graphics power",
                                                                   "gpu card power", "gpu power", "gpu chip power",
                                                                   "gpu asic power", "gpu ppt (sustained)"))
        fan = _first(kind(gpu, _FAN, "%") + kind(gpu, _USAGE, "%") + kind(gpu, _OTHER, "%"),
                     ("gpu fan", "gpu fan1", "gpu fan 1", "gpu fan pwm"))
        result["gpuFanPercent"] = fan if fan is not None and 0 <= fan <= 100 else None
        sizes = [(row, _SCALE[_unit(row)]) for row in gpu if _unit(row) in _SCALE]
        used = _first_size(sizes, ("gpu memory allocated", "gpu d3d memory dedicated", "gpu memory usage"))
        result["vramUsedGB"] = round(used, 2) if used is not None else None
        total = _first_size(sizes, ("gpu memory total", "gpu memory size"))
        result["vramTotalGB"] = round(total, 2) if total is not None else None

    present = sum(result[key] is not None for key in CPU_FIELDS[:-1] + GPU_FIELDS)
    result["sensorSource"] = SOURCE_NAME
    result["sensorStatus"] = ("HWiNFO sensors connected." if result["cpuTemp"] is not None else
                              "HWiNFO connected, but no CPU temperature reading was found in it."
                              if present else "HWiNFO connected, but it exposes none of the readings Orbit shows on the PC page.")
    return result


def summary_from(snapshot):
    """Extra readings that have no field in /api/status: shown on the sensors screen and by tools."""
    rows = _rows(snapshot)
    cpu = _select_cpu(rows)
    _, gpu = _select_gpu(rows)
    others = [r for r in rows if r.sensor is None or r.sensor.kind not in ("gpu", "cpu")]
    out = {}
    usage = _first([r for r in cpu if r.type == _USAGE and _unit(r) == "%"], ("total cpu usage", "cpu usage"))
    out["cpuUsage"] = usage if usage is not None and 0 <= usage <= 100 else None
    out["gpuHotspotTemp"] = _first([r for r in gpu if r.type == _TEMP],
                                   ("gpu hot spot temperature", "gpu hotspot temperature", "gpu junction temperature"), _celsius)
    out["gpuMemoryTemp"] = _first([r for r in gpu if r.type == _TEMP],
                                  ("gpu memory junction temperature", "gpu memory temperature"), _celsius)
    out["gpuFanRPM"] = _first([r for r in gpu if r.type == _FAN and _unit(r) == "rpm"], ("gpu fan", "gpu fan1", "gpu fan 1"))
    out["motherboardTemp"] = _first([r for r in others if r.type == _TEMP and r.sensor is not None and r.sensor.kind == "other"],
                                    ("motherboard", "mainboard", "system", "system 1", "mb temperature"), _celsius)
    drives = []
    for sensor in snapshot.sensors:
        if sensor.kind != "drive":
            continue
        temps = [(r, _celsius(r)) for r in rows if r.sensor is sensor and r.type == _TEMP and _celsius(r) is not None]
        if not temps:
            continue
        main = next((v for r, v in temps if r.label_key == "drive temperature"), temps[0][1])
        drives.append({"name": re.sub(r"^(?:drive|s\.m\.a\.r\.t\.|smart):\s*", "", sensor.name, flags=re.IGNORECASE),
                       "temperature": round(main, 1)})
    out["driveTemps"] = drives
    wanted = {"vcore": "vcore", "cpu core voltage": "vcore", "+12v": "12V", "12v": "12V", "+5v": "5V", "5v": "5V",
              "+3.3v": "3.3V", "3.3v": "3.3V", "3vcc": "3.3V", "dram": "dram", "dimm": "dram", "vdimm": "dram"}
    voltages = {}
    for row in others:
        key = wanted.get(row.label_key)
        if key and row.type == _VOLT and key not in voltages and _unit(row) == "v":
            voltages[key] = round(row.value, 3)
    if "vcore" not in voltages:
        vcore = _first([r for r in cpu if r.type == _VOLT and _unit(r) == "v"],
                       ("vcore", "cpu core voltage", "cpu core voltage (svi2 tfn)",
                        "cpu vddcr_vdd voltage (svi3 tfn)"))
        if vcore is not None:
            voltages["vcore"] = round(vcore, 3)
    out["voltages"] = voltages
    out["fans"] = [{"name": r.reading.label, "rpm": round(r.value)} for r in rows
                   if r.type == _FAN and _unit(r) == "rpm"][:16]
    return out


# --- Everything for /api/sensors -----------------------------------------------------------------

def _round(value):
    return None if value is None else round(value, 3)


def groups_from(snapshot):
    """Sensors in HWiNFO's own order, each with its readings (empty sensors left out)."""
    by_sensor = {}
    for reading in snapshot.readings:
        by_sensor.setdefault(reading.sensor_index, []).append(reading)
    groups = []
    for sensor in snapshot.sensors:
        readings = by_sensor.get(sensor.index)
        if not readings:
            continue
        groups.append({
            "id": f"{sensor.sensor_id:x}:{sensor.instance}", "name": sensor.name, "kind": sensor.kind,
            "readings": [{"id": f"{sensor.sensor_id:x}:{sensor.instance}:{r.reading_id:x}", "label": r.label,
                          "type": r.type_name, "unit": r.unit, "value": _round(r.value), "min": _round(r.minimum),
                          "max": _round(r.maximum), "avg": _round(r.average)} for r in readings]})
    return groups


MAX_READING_IDS = 64


def readings_from(snapshot, ids):
    """Only the readings with these IDs (the ones `groups_from` gives), in the order asked, each with its sensor's
    name and kind. Phones poll the few readings pinned to their PC page this way instead of every sensor."""
    wanted = list(dict.fromkeys(ids))
    remaining, found = set(wanted), {}
    sensors = {sensor.index: sensor for sensor in snapshot.sensors}
    for r in snapshot.readings:
        sensor = sensors.get(r.sensor_index)
        if sensor is None:
            continue
        identity = f"{sensor.sensor_id:x}:{sensor.instance}:{r.reading_id:x}"
        if identity in remaining:
            remaining.discard(identity)
            found[identity] = {"id": identity, "label": r.label, "type": r.type_name, "unit": r.unit,
                               "value": _round(r.value), "min": _round(r.minimum), "max": _round(r.maximum),
                               "avg": _round(r.average), "sensor": sensor.name, "kind": sensor.kind}
            if not remaining:
                break
    return [found[identity] for identity in wanted if identity in found]


_FPS_NAMES = re.compile(r"^frame ?rate\b")
_FPS_SKIP = re.compile(r"\b(?:min|max|minimum|maximum|low|1%|0\.1%|limit|target)\b|1% low|0\.1%")


def game_fps(snapshot):
    """The running game's frame rate as HWiNFO reports it (from its PresentMon support or from RTSS), or None.
    Presented frames before displayed ones; averages before single values; never a "1% low"."""
    best = None
    for r in snapshot.readings:
        label = _norm(r.original)
        if _unit(r) != "fps" or not _FPS_NAMES.match(label) or _FPS_SKIP.search(label) or not 0 < r.value <= 1000:
            continue
        rank = (0 if "present" in label else 1 if "display" in label else 2, 0 if "avg" in label or "average" in label else 1)
        if best is None or rank < best[0]:
            best = (rank, r.value)
    return round(best[1], 1) if best else None


def source_status(state, choice, active_name=None):
    """What the Settings screen shows: the setting, the source in use and why HWiNFO is or isn't live."""
    live = state.live
    if choice == "builtin":
        active = "builtin"
    elif live:
        active = "hwinfo"
    else:
        active = "builtin" if choice == "auto" else "none"
    if active == "hwinfo":
        resolved_name = SOURCE_NAME
    elif active == "none":
        resolved_name = None
    else:
        resolved_name = None if active_name == SOURCE_NAME else active_name
    snapshot = state.snapshot
    return {
        "setting": choice, "active": active, "activeName": resolved_name,
        "hwinfo": {"available": live, "state": state.code, "message": state.message,
                   "help": HELP_ENABLE if not live else None,
                   "pollAgeSeconds": state.poll_age, "version": snapshot.version if snapshot else None,
                   "revision": snapshot.revision if snapshot else None,
                   "sensorCount": len(snapshot.sensors) if snapshot else 0,
                   "readingCount": len(snapshot.readings) if snapshot else 0}}


def sensors_payload(state, choice, active_name=None, timestamp=None):
    snapshot = state.snapshot if state.live else None
    return {"source": source_status(state, choice, active_name),
            "groups": groups_from(snapshot) if snapshot else [],
            "summary": summary_from(snapshot) if snapshot else {},
            "updatedAt": timestamp}


def create_sensors_router(verify_token, require_https, store_provider=None, active_name=None, timestamp=None):
    """`GET /api/sensors`, `GET /api/sensors/readings?ids=`, `GET` and `PUT /api/sensors/source` behind the main token and HTTPS.

    `active_name()` gives the sensor source the status currently reports (for example "HWiNFO" or
    "MSI Afterburner"); `source()` is looked up per request so tests can swap it.
    """
    router = APIRouter(prefix="/api/sensors", tags=["Sensors"], dependencies=[Depends(verify_token), Depends(require_https)])

    def store():
        return store_provider() if store_provider is not None else None

    def name():
        return active_name() if active_name is not None else None

    @router.get("")
    def get_sensors():
        return sensors_payload(source().poll(), current_choice(store()), name(), timestamp() if timestamp else None)

    @router.get("/readings")
    def get_readings(ids: str = Query(..., min_length=1, max_length=4096)):
        wanted = [part.strip() for part in ids.split(",") if part.strip()]
        if not wanted or len(wanted) > MAX_READING_IDS or not all(_READING_ID.fullmatch(part) for part in wanted):
            raise HTTPException(422, f"Send up to {MAX_READING_IDS} reading IDs from /api/sensors, separated by commas.")
        state = source().poll()
        return {"available": state.live, "state": state.code, "message": state.message,
                "readings": readings_from(state.snapshot, wanted) if state.live else [],
                "updatedAt": timestamp() if timestamp else None}

    @router.get("/source")
    def get_source():
        return source_status(source().poll(), current_choice(store()), name())

    @router.put("/source")
    def put_source(body: dict = Body(...)):
        choice = body.get("source") if isinstance(body, dict) else None
        if choice not in SOURCE_CHOICES:
            raise HTTPException(422, "Send {\"source\": \"auto\"}, {\"source\": \"hwinfo\"} or {\"source\": \"builtin\"}.")
        try:
            save_choice(choice, store())
        except (OSError, ValueError) as error:
            LOGGER.warning("Could not save the sensor source setting", exc_info=True)
            raise HTTPException(503, "The PC could not save this setting. Try again in a moment.") from error
        return source_status(source().poll(force=True), choice, name())

    return router


def diagnose():
    """For check_monitoring and `python orbit_hwinfo.py`: what a real PC reports, without any server."""
    state = source().poll(force=True)
    report = source_status(state, current_choice())
    if state.live:
        report["metrics"] = metrics_from(state.snapshot)
        report["summary"] = summary_from(state.snapshot)
        report["groups"] = [{"name": g["name"], "kind": g["kind"], "readings": len(g["readings"])} for g in groups_from(state.snapshot)]
    return report


if __name__ == "__main__":
    print(json.dumps(diagnose(), indent=2, ensure_ascii=True, allow_nan=False))
