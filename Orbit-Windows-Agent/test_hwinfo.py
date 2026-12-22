"""HWiNFO shared memory: parsing, mapping to Orbit's metrics, freshness, fallback and the endpoints.

Every byte buffer below is built from the documented layout (see orbit_hwinfo's docstring), so nothing
needs Windows or HWiNFO. Clocks are fixed.
"""
import struct
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from fastapi import FastAPI, Header, HTTPException, Request
from fastapi.testclient import TestClient

import orbit_hardware as hardware
import orbit_hwinfo as hwinfo
import orbit_settings

NOW = 1_800_000_000
TOKEN = "test-control-token-at-least-24-chars"
TEMP, VOLT, FAN, CURRENT, POWER, CLOCK, USAGE, OTHER = 1, 2, 3, 4, 5, 6, 7, 8


def text(value, size):
    return value.encode("cp1252").ljust(size, b"\0")[:size]


def build(sensors, readings, poll_time=NOW, version=2, revision=1, header_extra=b"", signature=hwinfo.SIGNATURE,
          sensor_extra=0, reading_extra=0, utf=True, trailing=0):
    """`sensors`: [(id, instance, name)]. `readings`: [(type, sensor_index, id, label, unit, value)]."""
    header_size = 44 + len(header_extra)
    sensor_size = 264 + (128 if version >= 2 and utf else 0) + sensor_extra
    reading_size = 316 + (144 if version >= 2 and utf else 0) + reading_extra
    sensor_offset = header_size
    reading_offset = sensor_offset + sensor_size * len(sensors)
    out = bytearray(struct.pack("<IIIqIIIIII", signature, version, revision, poll_time, sensor_offset, sensor_size,
                                len(sensors), reading_offset, reading_size, len(readings)))
    out += header_extra
    for sensor_id, instance, name in sensors:
        item = struct.pack("<II", sensor_id, instance) + text(name, 128) + text(name + " (user)", 128)
        if version >= 2 and utf:
            item += text(name + " (user)", 128)
        out += item.ljust(sensor_size, b"\0")
    for kind, sensor_index, reading_id, label, unit, value in readings:
        item = (struct.pack("<III", kind, sensor_index, reading_id) + text(label, 128) + text(label + " (user)", 128)
                + text(unit, 16) + struct.pack("<4d", value, value - 1, value + 1, value))
        if version >= 2 and utf:
            item += text(label + " (user)", 128) + text(unit, 16)
        out += item.ljust(reading_size, b"\0")
    return bytes(out) + b"\0" * trailing


SENSORS = [
    (0xF0000000, 0, "CPU [#0]: Intel Core i7-13700K"),
    (0xF0000001, 0, "CPU [#0]: Intel Core i7-13700K: Enhanced"),
    (0x50000000, 0, "GPU [#0]: Intel UHD Graphics 770"),
    (0x50000001, 1, "GPU [#1]: NVIDIA GeForce RTX 4080"),
    (0x70000000, 0, "ASUS ROG STRIX Z790-E (Nuvoton NCT6798D)"),
    (0x80000000, 0, "Drive: Samsung SSD 980 PRO 1TB (S5GXNF0T)"),
    (0x80000001, 1, "Drive: WDC WD40EZAZ"),
]
READINGS = [
    # CPU
    (TEMP, 0, 1, "Core 0", "°C", 50.0), (TEMP, 0, 2, "Core 1", "°C", 61.0),
    (TEMP, 0, 3, "CPU Package", "°C", 58.0), (TEMP, 0, 4, "Core Max", "°C", 61.0),
    (TEMP, 0, 5, "Core 0 Distance to TjMAX", "°C", 42.0),
    (CLOCK, 0, 6, "Core 0 Clock (perf #1/2)", "MHz", 5400.0), (CLOCK, 0, 7, "Core 1 Clock (perf #2/2)", "MHz", 5200.0),
    (CLOCK, 0, 8, "Core 0 T0 Effective Clock", "MHz", 800.0),
    (USAGE, 0, 9, "Total CPU Usage", "%", 12.5),
    (POWER, 1, 10, "CPU Package Power", "W", 95.5), (POWER, 1, 11, "IA Cores Power", "W", 80.0),
    # iGPU (must lose against the NVIDIA card) and the NVIDIA card
    (TEMP, 2, 20, "GPU Temperature", "°C", 40.0),
    (TEMP, 3, 30, "GPU Temperature", "°C", 66.0), (TEMP, 3, 31, "GPU Hot Spot Temperature", "°C", 78.0),
    (TEMP, 3, 32, "GPU Memory Junction Temperature", "°C", 82.0),
    (USAGE, 3, 33, "GPU Core Load", "%", 97.0), (USAGE, 3, 34, "GPU Fan", "%", 55.0),
    (POWER, 3, 35, "GPU Power", "W", 301.5),
    (OTHER, 3, 36, "GPU Memory Allocated", "MB", 8192.0),
    # Board: socket "CPU" temperature must not become the CPU die temperature
    (TEMP, 4, 40, "CPU", "°C", 33.0), (TEMP, 4, 41, "Motherboard", "°C", 36.0), (TEMP, 4, 42, "Coolant Temperature", "°C", 29.5),
    (FAN, 4, 43, "CPU", "RPM", 1450.0), (FAN, 4, 44, "CPU_OPT", "RPM", 900.0), (FAN, 4, 45, "Chassis1", "RPM", 700.0),
    (VOLT, 4, 46, "Vcore", "V", 1.215), (VOLT, 4, 47, "+12V", "V", 12.096), (VOLT, 4, 48, "+5V", "V", 5.04),
    (VOLT, 4, 49, "+3.3V", "V", 3.312),
    # Drives
    (TEMP, 5, 50, "Drive Temperature", "°C", 41.0), (TEMP, 5, 51, "Drive Temperature 2", "°C", 47.0),
    (TEMP, 6, 52, "Drive Temperature", "°C", 35.0),
]


def snapshot(**kwargs):
    return hwinfo._parse(build(SENSORS, READINGS, **kwargs))


class ParsingTests(unittest.TestCase):
    def test_struct_sizes_match_the_documented_layout(self):
        self.assertEqual(hwinfo._HEADER.size, 44)
        self.assertEqual(hwinfo._SENSOR.size, 264)
        self.assertEqual(hwinfo._READING.size, 316)

    def test_parses_a_version_2_snapshot(self):
        snap = snapshot()
        self.assertEqual((snap.version, snap.revision, snap.poll_time), (2, 1, NOW))
        self.assertEqual(len(snap.sensors), 7)
        self.assertEqual(len(snap.readings), len(READINGS))
        self.assertEqual(snap.sensors[1].kind, "cpu")
        self.assertEqual(snap.sensors[3].kind, "gpu")
        self.assertEqual(snap.sensors[5].kind, "drive")
        self.assertEqual(snap.sensors[4].kind, "other")
        # Display names come from the UTF-8 twin; the original English name stays for matching.
        self.assertEqual(snap.sensors[4].name, "ASUS ROG STRIX Z790-E (Nuvoton NCT6798D) (user)")
        self.assertEqual(snap.sensors[4].original, "ASUS ROG STRIX Z790-E (Nuvoton NCT6798D)")
        first = snap.readings[0]
        self.assertEqual((first.type_name, first.unit, first.value, first.minimum, first.maximum), ("temperature", "°C", 50.0, 49.0, 51.0))

    def test_version_1_without_utf_fields_and_ansi_degree_sign(self):
        snap = hwinfo._parse(build(SENSORS[:1], READINGS[:3], version=1))
        self.assertEqual(snap.readings[2].unit, "°C")
        self.assertEqual(snap.readings[2].label, "CPU Package (user)")

    def test_longer_elements_and_a_longer_header_are_tolerated(self):
        snap = hwinfo._parse(build(SENSORS, READINGS, sensor_extra=24, reading_extra=40, header_extra=struct.pack("<I", 2000),
                                   trailing=64))
        self.assertEqual(len(snap.readings), len(READINGS))
        self.assertEqual(snap.readings[-1].value, 35.0)
        self.assertEqual(snap.polling_period_ms, 2000)

    def test_implausible_polling_period_is_ignored(self):
        snap = hwinfo._parse(build(SENSORS, READINGS, header_extra=struct.pack("<I", 7)))
        self.assertIsNone(snap.polling_period_ms)

    def test_non_finite_values_and_unknown_types_are_handled(self):
        data = build(SENSORS[:1], [(TEMP, 0, 1, "A", "°C", float("nan")), (99, 0, 2, "B", "x", 1.0),
                                   (TEMP, 0, 3, "C", "°C", float("inf")), (TEMP, 7, 4, "Orphan", "°C", 1.0)])
        snap = hwinfo._parse(data)
        self.assertEqual([r.label for r in snap.readings], ["B (user)", "Orphan (user)"])
        self.assertEqual(snap.readings[0].type_name, "other")
        groups = hwinfo.groups_from(snap)  # the orphan reading has no sensor: it is left out, no crash
        self.assertEqual([[r["label"] for r in g["readings"]] for g in groups], [["B (user)"]])

    def test_bad_buffers_are_refused_with_a_reason(self):
        good = build(SENSORS, READINGS)
        cases = {
            "tiny": (b"\0" * 10, "error"),
            "bad signature": (build(SENSORS, READINGS, signature=0x12345678), "error"),
            "closed": (build(SENSORS, READINGS, signature=0xDEADDEAD), "inactive"),
            "closed deadbeef": (build(SENSORS, READINGS, signature=0xDEADBEEF), "inactive"),
            "closed text": (b"DEAD" + good[4:], "inactive"),
            "closed c multichar": (b"DAED" + good[4:], "inactive"),
            "zeroed": (b"\0" * 4096, "inactive"),
            "truncated": (good[:-100], "error"),
            "no poll time": (build(SENSORS, READINGS, poll_time=0), "stale"),
        }
        for name, (data, code) in cases.items():
            with self.subTest(name), self.assertRaises(hwinfo.HWiNFOError) as raised:
                hwinfo._parse(data)
            self.assertEqual(raised.exception.code, code)

    def test_element_smaller_than_the_documented_fields_is_refused(self):
        data = bytearray(build(SENSORS, READINGS))
        struct.pack_into("<I", data, 36, 200)  # reading_size, shorter than the documented fields
        with self.assertRaises(hwinfo.HWiNFOError):
            hwinfo._parse(bytes(data))

    def test_absurd_counts_and_offsets_are_refused(self):
        for index, value in ((28, 5_000_000), (40, 1_000_000), (32, 10 ** 9)):
            data = bytearray(build(SENSORS, READINGS))
            struct.pack_into("<I", data, index, value)
            with self.subTest(index), self.assertRaises(hwinfo.HWiNFOError):
                hwinfo._parse(bytes(data))

    def test_wall_clock_staleness(self):
        data = build(SENSORS, READINGS, poll_time=NOW)
        self.assertEqual(len(hwinfo.parse_snapshot(data, now=NOW + 3).readings), len(READINGS))
        self.assertEqual(len(hwinfo.parse_snapshot(data, now=NOW - 2).readings), len(READINGS))
        for now in (NOW + 60, NOW - 60):
            with self.subTest(now=now), self.assertRaises(hwinfo.HWiNFOError) as raised:
                hwinfo.parse_snapshot(data, now=now)
            self.assertEqual(raised.exception.code, "stale")

    def test_slow_polling_period_widens_the_window(self):
        data = build(SENSORS, READINGS, header_extra=struct.pack("<I", 10_000))
        self.assertEqual(len(hwinfo.parse_snapshot(data, now=NOW + 30).readings), len(READINGS))


class MappingTests(unittest.TestCase):
    def setUp(self):
        self.snap = snapshot()
        self.metrics = hwinfo.metrics_from(self.snap)
        self.summary = hwinfo.summary_from(self.snap)

    def test_cpu_metrics(self):
        m = self.metrics
        self.assertEqual(m["cpuTemp"], 58.0)  # CPU Package, not the 33 °C socket sensor, not Core Max
        self.assertEqual(m["cpuPowerWatts"], 95.5)
        self.assertEqual(m["cpuClockMHz"], 5300.0)  # reported core clocks, not the effective ones
        self.assertEqual(m["cpuClockSource"], "HWiNFO · core average")
        self.assertEqual(m["cpuFanRPM"], 1450.0)  # board "CPU", not CPU_OPT
        self.assertEqual(m["liquidTemp"], 29.5)
        self.assertEqual(m["sensorSource"], "HWiNFO")
        self.assertEqual(m["sensorStatus"], "HWiNFO sensors connected.")

    def test_gpu_metrics_come_from_one_discrete_adapter(self):
        m = self.metrics
        self.assertEqual(m["gpuSensorName"], "NVIDIA GeForce RTX 4080 (user)")
        self.assertEqual(m["gpuSensorSource"], "HWiNFO")
        self.assertEqual(m["gpuTemp"], 66.0)  # the iGPU's 40 °C lost
        self.assertEqual(m["gpuUsage"], 97.0)
        self.assertEqual(m["gpuPowerWatts"], 301.5)
        self.assertEqual(m["gpuFanPercent"], 55.0)
        self.assertEqual(m["vramUsedGB"], 8.0)
        self.assertIsNone(m["vramTotalGB"])  # HWiNFO has no total; nothing is invented

    def test_extra_summary(self):
        s = self.summary
        self.assertEqual(s["cpuUsage"], 12.5)
        self.assertEqual(s["gpuHotspotTemp"], 78.0)
        self.assertEqual(s["gpuMemoryTemp"], 82.0)
        self.assertEqual(s["motherboardTemp"], 36.0)
        self.assertEqual(s["voltages"], {"vcore": 1.215, "12V": 12.096, "5V": 5.04, "3.3V": 3.312})
        self.assertEqual(s["driveTemps"], [{"name": "Samsung SSD 980 PRO 1TB (S5GXNF0T) (user)", "temperature": 41.0},
                                           {"name": "WDC WD40EZAZ (user)", "temperature": 35.0}])
        self.assertEqual([f["rpm"] for f in s["fans"]], [1450, 900, 700])

    def test_cpu_temperature_falls_back_to_the_hottest_core(self):
        readings = [r for r in READINGS if r[3] not in ("CPU Package", "Core Max")]
        metrics = hwinfo.metrics_from(hwinfo._parse(build(SENSORS, readings)))
        self.assertEqual(metrics["cpuTemp"], 61.0)  # "Distance to TjMAX" (42) is not a temperature of the CPU

    def test_amd_labels(self):
        sensors = [(1, 0, "CPU [#0]: AMD Ryzen 9 7950X"), (2, 0, "GPU [#0]: AMD Radeon RX 7900 XTX")]
        readings = [(TEMP, 0, 1, "CPU (Tctl/Tdie)", "°C", 71.0), (POWER, 0, 2, "CPU PPT", "W", 140.0),
                    (CLOCK, 0, 3, "Core 0 Clock (perf #1/1)", "MHz", 5000.0),
                    (TEMP, 1, 4, "GPU Temperature", "°C", 60.0), (USAGE, 1, 5, "GPU Utilization", "%", 50.0),
                    (POWER, 1, 6, "GPU ASIC Power", "W", 200.0), (POWER, 1, 7, "GPU Card Power", "W", 260.0)]
        m = hwinfo.metrics_from(hwinfo._parse(build(sensors, readings)))
        self.assertEqual((m["cpuTemp"], m["cpuPowerWatts"], m["cpuClockMHz"]), (71.0, 140.0, 5000.0))
        self.assertEqual((m["gpuTemp"], m["gpuUsage"], m["gpuPowerWatts"]), (60.0, 50.0, 260.0))

    def test_hwinfo_v8_dgpu_igpu_tbp_pwm_dimm_and_cpu_vcore(self):
        sensors = [
            (1, 0, "CPU [#0]: AMD Ryzen 9 7900X: Enhanced"),
            (2, 0, "DDR5 DIMM [#1]: G.Skill F5-6000"),
            (3, 0, "iGPU [#0]: AMD Radeon 610M"),
            (4, 1, "dGPU [#1]: AMD Radeon RX 7800 XT"),
        ]
        readings = [
            (TEMP, 0, 1, "CPU (Tctl/Tdie)", "°C", 53.0),
            (VOLT, 0, 2, "CPU VDDCR_VDD Voltage (SVI3 TFN)", "V", 1.22),
            (TEMP, 1, 3, "DIMM Temperature", "°C", 38.0),
            (TEMP, 2, 4, "GPU Temperature", "°C", 46.0),
            (TEMP, 3, 5, "GPU Temperature", "°C", 41.0),
            (TEMP, 3, 6, "GPU Hot Spot Temperature", "°C", 51.0),
            (POWER, 3, 7, "Total Graphics Power (TGP)", "W", 29.5),
            (POWER, 3, 8, "Total Board Power (TBP)", "W", 50.9),
            (USAGE, 3, 9, "GPU Utilization", "%", 12.0),
            (OTHER, 3, 10, "GPU Fan PWM", "%", 35.0),
            (OTHER, 3, 11, "GPU D3D Memory Dedicated", "MB", 1024.0),
        ]
        snap = hwinfo._parse(build(sensors, readings))
        self.assertEqual([s.kind for s in snap.sensors], ["cpu", "memory", "gpu", "gpu"])
        m = hwinfo.metrics_from(snap)
        self.assertEqual(m["gpuSensorName"], "AMD Radeon RX 7800 XT (user)")
        self.assertEqual((m["gpuTemp"], m["gpuPowerWatts"], m["gpuUsage"], m["gpuFanPercent"], m["vramUsedGB"]),
                         (41.0, 50.9, 12.0, 35.0, 1.0))
        s = hwinfo.summary_from(snap)
        self.assertEqual(s["gpuHotspotTemp"], 51.0)
        self.assertEqual(s["voltages"], {"vcore": 1.22})

    def test_fahrenheit_is_converted_and_out_of_range_values_dropped(self):
        sensors = [(1, 0, "CPU [#0]: X")]
        m = hwinfo.metrics_from(hwinfo._parse(build(sensors, [(TEMP, 0, 1, "CPU Package", "°F", 140.0)])))
        self.assertAlmostEqual(m["cpuTemp"], 60.0)
        m = hwinfo.metrics_from(hwinfo._parse(build(sensors, [(TEMP, 0, 1, "CPU Package", "°C", 999.0)])))
        self.assertIsNone(m["cpuTemp"])

    def test_nothing_recognisable_still_reports_the_source(self):
        m = hwinfo.metrics_from(hwinfo._parse(build([(1, 0, "Something")], [(OTHER, 0, 1, "Thing", "", 1.0)])))
        self.assertEqual(m["sensorSource"], "HWiNFO")
        self.assertIn("none of the readings", m["sensorStatus"])
        self.assertTrue(all(m[key] is None for key in hwinfo.CPU_FIELDS + hwinfo.GPU_FIELDS))

    def test_groups(self):
        groups = hwinfo.groups_from(self.snap)
        self.assertEqual([g["kind"] for g in groups], ["cpu", "cpu", "gpu", "gpu", "other", "drive", "drive"])
        cpu = groups[0]
        self.assertEqual(cpu["id"], "f0000000:0")
        reading = cpu["readings"][2]
        self.assertEqual(reading, {"id": "f0000000:0:3", "label": "CPU Package (user)", "type": "temperature",
                                   "unit": "°C", "value": 58.0, "min": 57.0, "max": 59.0, "avg": 58.0})
        ids = [r["id"] for g in groups for r in g["readings"]]
        self.assertEqual(len(ids), len(set(ids)))


class FakeMapping:
    def __init__(self, data=None, error=None):
        self.data, self.error = data, error

    def __call__(self):
        if self.error is not None:
            raise self.error
        return self.data


class SourceTests(unittest.TestCase):
    def make(self, mapping, clock):
        self.mono = [100.0]
        return hwinfo.HWiNFOSource(reader=mapping, clock=lambda: clock[0], monotonic=lambda: self.mono[0],
                                   min_interval=1.0, platform_ok=True)

    def test_live_then_cached_within_the_interval(self):
        clock = [NOW + 1]
        calls = []
        mapping = FakeMapping(build(SENSORS, READINGS))
        source = self.make(lambda: calls.append(1) or mapping.data, clock)
        first = source.poll()
        self.assertTrue(first.live)
        self.assertEqual(first.poll_age, 1.0)
        self.assertIs(source.poll(), first)
        self.assertEqual(len(calls), 1)
        self.mono[0] += 1.5
        source.poll()
        self.assertEqual(len(calls), 2)
        source.poll(force=True)
        self.assertEqual(len(calls), 3)

    def test_not_running_unavailable_and_errors(self):
        clock = [NOW]
        state = self.make(FakeMapping(error=OSError("no mapping")), clock).poll()
        self.assertEqual(state.code, "notRunning")
        self.assertIn("Shared Memory Support", state.message)
        other = hwinfo.HWiNFOSource(reader=FakeMapping(b""), platform_ok=False)
        self.assertEqual(other.poll().code, "unavailable")
        self.assertEqual(self.make(FakeMapping(error=RuntimeError("boom")), clock).poll().code, "error")
        self.assertEqual(self.make(FakeMapping(b"\0" * 64), clock).poll().code, "inactive")
        self.assertEqual(self.make(FakeMapping(b"HWiS" + b"\0" * 80), clock).poll().code, "error")

    def test_expired_free_version_is_reported_as_inactive_with_help(self):
        clock = [NOW]
        mapping = FakeMapping(build(SENSORS, READINGS))
        source = self.make(lambda: mapping.data, clock)
        self.assertTrue(source.poll().live)
        mapping.data = build(SENSORS, READINGS, signature=0xDEADDEAD)
        self.mono[0] += 2
        state = source.poll()
        self.assertEqual(state.code, "inactive")
        self.assertIn("12 hours", state.message)
        self.assertIsNone(state.snapshot)

    def test_frozen_poll_time_becomes_stale(self):
        clock = [NOW]
        source = self.make(FakeMapping(build(SENSORS, READINGS, poll_time=NOW)), clock)
        self.assertTrue(source.poll().live)
        clock[0] = NOW + 40
        self.mono[0] += 40
        state = source.poll()
        self.assertEqual(state.code, "stale")
        self.assertIsNone(state.snapshot)

    def test_advancing_poll_time_is_live_even_when_clocks_disagree(self):
        clock = [NOW]
        mapping = FakeMapping(build(SENSORS, READINGS, poll_time=NOW + 7200))  # two hours ahead of this PC
        source = self.make(lambda: mapping.data, clock)
        self.assertEqual(source.poll().code, "stale")      # one sample can't prove it is moving
        self.mono[0] += 2
        mapping.data = build(SENSORS, READINGS, poll_time=NOW + 7202)
        self.assertTrue(source.poll().live)                  # it moved: alive
        self.mono[0] += 2
        self.assertTrue(source.poll().live)                  # unchanged for 2 s: still within the window
        self.mono[0] += 30
        self.assertEqual(source.poll().code, "stale")        # frozen for 30 s

    def test_torn_read_keeps_the_last_good_state_briefly(self):
        clock = [NOW]
        mapping = FakeMapping(build(SENSORS, READINGS))
        source = self.make(lambda: mapping.data if mapping.error is None else (_ for _ in ()).throw(mapping.error), clock)
        good = source.poll()
        self.assertTrue(good.live)
        mapping.error = OSError("Monitoring data changed during reading; waiting for a complete sample")
        self.mono[0] += 2
        self.assertIs(source.poll(), good)
        self.mono[0] += 30
        self.assertEqual(source.poll().code, "error")


class StoreCase(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.store = orbit_settings.SettingsStore(Path(folder.name) / "settings.json")
        orbit_settings.set_shared_store(self.store)
        self.addCleanup(orbit_settings.set_shared_store, None)
        self.addCleanup(hwinfo.set_source, None)


class SettingTests(StoreCase):
    def test_default_is_automatic_and_junk_falls_back(self):
        self.assertEqual(hwinfo.current_choice(), "auto")
        self.store.replace("sensors", {"source": "spreadsheet"})
        self.assertEqual(hwinfo.current_choice(), "auto")
        self.store.replace("sensors", "nonsense")
        self.assertEqual(hwinfo.current_choice(), "auto")
        for choice in hwinfo.SOURCE_CHOICES:
            hwinfo.save_choice(choice)
            self.assertEqual(hwinfo.current_choice(), choice)
        with self.assertRaises(ValueError):
            hwinfo.save_choice("everything")


def live_source():
    return hwinfo.HWiNFOSource(reader=lambda: build(SENSORS, READINGS), clock=lambda: NOW + 1, platform_ok=True)


def dead_source(error=None):
    def reader():
        raise error or OSError("no mapping")
    return hwinfo.HWiNFOSource(reader=reader, clock=lambda: NOW, platform_ok=True)


class RoutingTests(StoreCase):
    """sensor_metrics(): which source answers for each setting."""
    LEGACY = {"cpuTemp": 55.0, "sensorSource": "MSI Afterburner", "sensorStatus": "Legacy"}

    def read(self, source):
        hwinfo.set_source(source)
        legacy = dict.fromkeys(hardware.SENSOR_FIELDS + hardware.GPU_SENSOR_FIELDS + ("sensorSource", "sensorStatus", "gpuSensorName"))
        legacy.update(self.LEGACY)
        with patch.object(hardware.os, "name", "nt"), \
             patch("orbit_afterburner.afterburner_metrics", return_value=legacy), \
             patch.object(hardware, "_platform_sensor_metrics", return_value=dict(legacy)):
            return hardware.sensor_metrics()

    def test_automatic_uses_hwinfo_while_live(self):
        result = self.read(live_source())
        self.assertEqual(result["sensorSource"], "HWiNFO")
        self.assertEqual(result["cpuTemp"], 58.0)
        self.assertEqual(result["gpuSensorSource"], "HWiNFO")

    def test_automatic_falls_back_to_the_usual_sources(self):
        for source in (dead_source(), dead_source(RuntimeError("boom"))):
            self.assertEqual(self.read(source)["sensorSource"], "MSI Afterburner")

    def test_stale_data_falls_back_too(self):
        stale = hwinfo.HWiNFOSource(reader=lambda: build(SENSORS, READINGS, poll_time=NOW - 3600), clock=lambda: NOW, platform_ok=True)
        self.assertEqual(self.read(stale)["sensorSource"], "MSI Afterburner")

    def test_builtin_never_asks_hwinfo(self):
        hwinfo.save_choice("builtin")
        calls = []
        source = hwinfo.HWiNFOSource(reader=lambda: calls.append(1) or build(SENSORS, READINGS), clock=lambda: NOW, platform_ok=True)
        self.assertEqual(self.read(source)["sensorSource"], "MSI Afterburner")
        self.assertEqual(calls, [])

    def test_hwinfo_only_does_not_fall_back_and_says_why(self):
        hwinfo.save_choice("hwinfo")
        result = self.read(dead_source())
        self.assertIsNone(result["sensorSource"])
        self.assertIsNone(result["cpuTemp"])
        self.assertIn("Shared Memory Support", result["sensorStatus"])
        self.assertEqual(self.read(live_source())["sensorSource"], "HWiNFO")

    def test_a_broken_hwinfo_module_never_breaks_the_other_sources(self):
        with patch.object(hardware, "hwinfo_sensor_metrics", side_effect=RuntimeError("boom")):
            hwinfo.set_source(live_source())
            legacy = dict.fromkeys(hardware.SENSOR_FIELDS + hardware.GPU_SENSOR_FIELDS + ("sensorSource", "sensorStatus"))
            legacy["sensorSource"] = "MSI Afterburner"
            with patch.object(hardware.os, "name", "nt"), patch("orbit_afterburner.afterburner_metrics", return_value=legacy), \
                 patch.object(hardware, "_platform_sensor_metrics", return_value=dict(legacy)):
                self.assertEqual(hardware.sensor_metrics()["sensorSource"], "MSI Afterburner")

    def test_not_windows_ignores_hwinfo(self):
        hwinfo.set_source(live_source())
        with patch.object(hardware.os, "name", "posix"):
            self.assertIsNone(hardware.hwinfo_sensor_metrics())


def route_app(active_name=lambda: "HWiNFO"):
    app = FastAPI()

    def verify(authorization: str = Header(None)):
        if authorization != f"Bearer {TOKEN}":
            raise HTTPException(401, "Invalid Orbit token")

    def encrypted(request: Request):
        if request.url.scheme != "https":
            raise HTTPException(426, "Encrypted connection needed")

    app.include_router(hwinfo.create_sensors_router(verify, encrypted, active_name=active_name, timestamp=lambda: "2026-12-02T10:00:00+00:00"))
    return app


class EndpointTests(StoreCase):
    HEADERS = {"Authorization": f"Bearer {TOKEN}"}

    def setUp(self):
        super().setUp()
        self.client = TestClient(route_app(), base_url="https://pc.local")

    def test_sensors_while_live(self):
        hwinfo.set_source(live_source())
        body = self.client.get("/api/sensors", headers=self.HEADERS).json()
        self.assertEqual(body["updatedAt"], "2026-12-02T10:00:00+00:00")
        self.assertEqual(body["source"]["setting"], "auto")
        self.assertEqual(body["source"]["active"], "hwinfo")
        self.assertEqual(body["source"]["activeName"], "HWiNFO")
        self.assertTrue(body["source"]["hwinfo"]["available"])
        self.assertEqual(body["source"]["hwinfo"]["readingCount"], len(READINGS))
        self.assertEqual(len(body["groups"]), 7)
        self.assertEqual(body["summary"]["gpuHotspotTemp"], 78.0)

    def test_sensors_when_hwinfo_is_not_sharing(self):
        hwinfo.set_source(dead_source())
        response = self.client.get("/api/sensors", headers=self.HEADERS)
        self.assertEqual(response.status_code, 200)
        body = response.json()
        self.assertEqual(body["groups"], [])
        self.assertEqual(body["source"]["active"], "builtin")
        self.assertEqual(body["source"]["hwinfo"]["state"], "notRunning")
        self.assertIn("Shared Memory Support", body["source"]["hwinfo"]["help"])

    def test_responses_are_strict_json_even_with_odd_numbers(self):
        hwinfo.set_source(hwinfo.HWiNFOSource(
            reader=lambda: build(SENSORS[:1], [(TEMP, 0, 1, "CPU Package", "°C", 1e308)]), clock=lambda: NOW, platform_ok=True))
        self.assertEqual(self.client.get("/api/sensors", headers=self.HEADERS).status_code, 200)

    def test_only_the_asked_readings_in_the_order_asked(self):
        hwinfo.set_source(live_source())
        body = self.client.get("/api/sensors/readings?ids=70000000:0:2b,50000001:1:1f,ffff:0:1,70000000:0:2b", headers=self.HEADERS).json()
        self.assertEqual((body["available"], body["state"]), (True, "live"))
        self.assertEqual([(r["id"], r["value"], r["unit"], r["type"]) for r in body["readings"]],
                         [("70000000:0:2b", 1450.0, "RPM", "fan"), ("50000001:1:1f", 78.0, "°C", "temperature")])
        self.assertEqual((body["readings"][1]["kind"], body["readings"][1]["min"], body["readings"][1]["max"]), ("gpu", 77.0, 79.0))
        self.assertIn("RTX 4080", body["readings"][1]["sensor"])
        # The IDs are the ones the full list gives.
        everything = self.client.get("/api/sensors", headers=self.HEADERS).json()
        listed = {r["id"]: r["label"] for group in everything["groups"] for r in group["readings"]}
        self.assertEqual(listed["50000001:1:1f"], body["readings"][1]["label"])

    def test_readings_while_hwinfo_is_not_sharing(self):
        hwinfo.set_source(dead_source())
        body = self.client.get("/api/sensors/readings?ids=70000000:0:2b", headers=self.HEADERS).json()
        self.assertEqual((body["available"], body["state"], body["readings"]), (False, "notRunning", []))

    def test_bad_reading_ids_are_refused(self):
        for ids in ("", ",", "x", "1:2", "1:2:3:4", "zz:0:1", "../a:0:1", ",".join(f"{i:x}:0:1" for i in range(hwinfo.MAX_READING_IDS + 1))):
            with self.subTest(ids=ids[:20]):
                self.assertEqual(self.client.get("/api/sensors/readings", params={"ids": ids}, headers=self.HEADERS).status_code, 422)
        self.assertEqual(self.client.get("/api/sensors/readings", headers=self.HEADERS).status_code, 422)

    def test_requires_the_token_and_https(self):
        hwinfo.set_source(live_source())
        for method, path, kwargs in (("get", "/api/sensors", {}), ("get", "/api/sensors/source", {}),
                                     ("get", "/api/sensors/readings?ids=1:0:1", {}),
                                     ("put", "/api/sensors/source", {"json": {"source": "hwinfo"}})):
            with self.subTest(path=path, method=method):
                self.assertEqual(getattr(self.client, method)(path, **kwargs).status_code, 401)
                self.assertEqual(getattr(self.client, method)(path, headers={"Authorization": "Bearer wrong"}, **kwargs).status_code, 401)
                plain = TestClient(route_app(), base_url="http://pc.local")
                self.assertEqual(getattr(plain, method)(path, headers=self.HEADERS, **kwargs).status_code, 426)
        self.assertEqual(hwinfo.current_choice(), "auto")

    def test_change_the_source_setting(self):
        hwinfo.set_source(live_source())
        reply = self.client.put("/api/sensors/source", headers=self.HEADERS, json={"source": "builtin"})
        self.assertEqual(reply.status_code, 200)
        self.assertEqual((reply.json()["setting"], reply.json()["active"], reply.json()["activeName"]),
                         ("builtin", "builtin", None))  # never claims HWiNFO right after switching away
        self.assertEqual(hwinfo.current_choice(), "builtin")
        self.assertEqual(self.client.get("/api/sensors/source", headers=self.HEADERS).json()["setting"], "builtin")
        reply = self.client.put("/api/sensors/source", headers=self.HEADERS, json={"source": "hwinfo"})
        self.assertEqual((reply.json()["active"], reply.json()["activeName"]), ("hwinfo", "HWiNFO"))
        hwinfo.set_source(dead_source())
        dead_reply = self.client.get("/api/sensors/source", headers=self.HEADERS).json()
        self.assertEqual((dead_reply["active"], dead_reply["activeName"]), ("none", None))

    def test_invalid_source_changes_are_refused(self):
        for body in ({"source": "other"}, {}, {"source": 7}, {"source": None}):
            with self.subTest(body=body):
                self.assertEqual(self.client.put("/api/sensors/source", headers=self.HEADERS, json=body).status_code, 422)
        self.assertEqual(self.client.put("/api/sensors/source", headers=self.HEADERS, json=["auto"]).status_code, 422)
        self.assertEqual(hwinfo.current_choice(), "auto")

    def test_save_failure_is_a_503(self):
        with patch.object(hwinfo, "save_choice", side_effect=OSError("disk full")):
            reply = self.client.put("/api/sensors/source", headers=self.HEADERS, json={"source": "hwinfo"})
        self.assertEqual(reply.status_code, 503)


class AgentWiringTests(StoreCase):
    def test_the_real_agent_serves_the_routes_behind_the_token_and_https(self):
        import orbit_agent as agent
        hwinfo.set_source(live_source())
        with patch.object(agent, "API_TOKEN", TOKEN):
            client = TestClient(agent.app, base_url="https://pc.local")
            headers = {"Authorization": f"Bearer {TOKEN}"}
            self.assertEqual(client.get("/api/sensors", headers=headers).status_code, 200)
            self.assertEqual(client.get("/api/sensors").status_code, 401)
            self.assertEqual(client.get("http://pc.local/api/sensors", headers=headers).status_code, 426)
        import orbit_capabilities
        self.assertTrue(orbit_capabilities.has_feature("sensors"))
        self.assertTrue(orbit_capabilities.has_feature("sensorReadings"))


class GameFPSTests(StoreCase):
    PRESENTMON = [
        (OTHER, 0, 1, "Frame Time", "ms", 6.9), (OTHER, 0, 2, "Framerate Displayed (avg)", "FPS", 118.0),
        (OTHER, 0, 3, "Framerate Presented (1% Low)", "FPS", 61.0), (OTHER, 0, 4, "Framerate Presented (0.1% Low)", "FPS", 40.0),
        (OTHER, 0, 5, "Framerate Presented", "FPS", 143.0), (OTHER, 0, 6, "Framerate Presented (avg)", "FPS", 144.24),
    ]

    def fps(self, readings):
        return hwinfo.game_fps(hwinfo._parse(build([(0xF000F000, 0, "PresentMon")], readings)))

    def test_presented_average_wins_and_lows_never_count(self):
        self.assertEqual(self.fps(self.PRESENTMON), 144.2)
        self.assertEqual(self.fps(self.PRESENTMON[:2]), 118.0)
        self.assertIsNone(self.fps(self.PRESENTMON[2:4]))
        self.assertEqual(self.fps([(OTHER, 0, 1, "Framerate", "FPS", 60.0)]), 60.0)  # HWiNFO's RTSS sensor
        for reading in ((OTHER, 0, 1, "Framerate", "FPS", 0.0), (OTHER, 0, 1, "GPU Video Decode", "%", 50.0),
                        (OTHER, 0, 1, "Framerate Limit", "FPS", 120.0), (OTHER, 0, 1, "Max Framerate", "FPS", 240.0)):
            with self.subTest(reading=reading[3]):
                self.assertIsNone(self.fps([reading]))

    def test_hwinfo_fills_in_when_rtss_has_no_fps(self):
        source = hwinfo.HWiNFOSource(reader=lambda: build([(1, 0, "PresentMon")], self.PRESENTMON), clock=lambda: NOW, platform_ok=True)
        hwinfo.set_source(source)
        game = {"name": "Game", "process": "game.exe", "pid": 4, "foreground": True}
        missing = {"fps": None, "fpsSource": None, "fpsUnavailableReason": "RTSS is not running"}
        with patch("orbit_rtss.read_rtss", return_value=missing), patch.dict("os.environ", {"ORBIT_PRESENTMON_CSV": ""}):
            with patch.object(hardware, "os", FakeWindows()):
                self.assertEqual(hardware.read_fps(game), {"fps": 144.2, "fpsSource": "HWiNFO · game FPS", "fpsUnavailableReason": None})
                self.assertEqual(hardware.read_fps(None), missing)  # HWiNFO measures the desktop too
                hwinfo.save_choice("builtin")
                self.assertEqual(hardware.read_fps(game), missing)
                hwinfo.save_choice("auto")
                hwinfo.set_source(dead_source())
                self.assertEqual(hardware.read_fps(game), missing)
        with patch("orbit_rtss.read_rtss", return_value={"fps": 99, "fpsSource": "RTSS"}), patch.object(hardware, "os", FakeWindows()):
            self.assertEqual(hardware.read_fps(game)["fps"], 99)


class FakeWindows:
    """`os` as orbit_hardware sees it on Windows."""
    name = "nt"

    def __getattr__(self, attribute):
        import os
        return getattr(os, attribute)


if __name__ == "__main__":
    unittest.main()
