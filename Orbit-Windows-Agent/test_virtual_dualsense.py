"""The software DualSense, driven by a small USB/IP client: what Windows' driver does, without Windows."""
from array import array
from dataclasses import replace
import queue
import socket
import struct
import threading
import time
import unittest

import orbit_virtual_dualsense as vds

GET_DESCRIPTOR = 0x06


class UsbIpClient:
    """Speaks the client side of USB/IP. Answers are matched by sequence number, as the driver does."""

    def __init__(self, port, timeout=5):
        self.socket = socket.create_connection(("127.0.0.1", port), timeout=timeout)
        self.sequence = 0

    def close(self):
        self.socket.close()

    def receive(self, count):
        return vds.receive_exactly(self.socket, count)

    def attach(self, busid=b"1-1"):
        self.socket.sendall(struct.pack(">HHI32s", vds.VERSION, vds.OP_REQ_IMPORT, 0, busid))
        version, code, status = struct.unpack(">HHI", self.receive(8))
        assert (version, code) == (vds.VERSION, vds.OP_REP_IMPORT)
        return self.receive(312) if status == 0 else None

    def send(self, endpoint, incoming, length=0, setup=bytes(8), data=b"", iso=None):
        self.sequence += 1
        packets = vds.NO_ISO if iso is None else len(iso)
        head = struct.pack(">IIIII", vds.CMD_SUBMIT, self.sequence, 0x00010001, 1 if incoming else 0, endpoint)
        head += struct.pack(">IiiIi8s", 0, length or len(data), 0, packets, 1, setup)
        offset, descriptors = 0, b""
        for size in iso or ():
            descriptors += struct.pack(">IIIi", offset, size, 0, 0)
            offset += size
        self.socket.sendall(head + data + descriptors)
        return self.sequence

    def unlink(self, target):
        self.sequence += 1
        self.socket.sendall(struct.pack(">IIIIII24x", vds.CMD_UNLINK, self.sequence, 0x00010001, 0, 0, target))
        return self.sequence

    def answer(self, incoming):
        """(command, sequence, status, data, iso packets) of the next message."""
        command, sequence, *_ = struct.unpack(">IIIII", self.receive(20))
        status, actual, _, packets, errors = struct.unpack(">iiiIi8x", self.receive(28))
        if command == vds.RET_UNLINK:
            return command, sequence, status, b"", []
        data = self.receive(actual) if incoming else b""
        iso = []
        if packets not in (0, vds.NO_ISO):
            raw = self.receive(16 * packets)
            iso = [struct.unpack_from(">IIIi", raw, 16 * index) for index in range(packets)]
        assert errors == 0
        return command, sequence, status, data, iso

    def control(self, kind, request, value, index, length=0, data=b""):
        incoming = bool(kind & 0x80)
        setup = struct.pack("<BBHHH", kind, request, value, index, length or len(data))
        self.send(0, incoming, length=length, setup=setup, data=data)
        _, sequence, status, body, _ = self.answer(incoming)
        assert sequence == self.sequence
        return status, body


def output_report(flags0=0, flags1=0, flags2=0, **fields):
    report = bytearray(48)
    report[0], report[1], report[2], report[39] = 0x02, flags0, flags1, flags2
    report[3], report[4] = fields.get("right_motor", 0), fields.get("left_motor", 0)
    report[11:22] = fields.get("right_trigger", bytes(11))
    report[22:33] = fields.get("left_trigger", bytes(11))
    report[44] = fields.get("leds", 0)
    report[45:48] = bytes(fields.get("light", (0, 0, 0)))
    return bytes(report)


def sound(frames, value=(1000, -1000, 2000, -2000)):
    return struct.pack("<4h", *value) * frames


class DeviceCase(unittest.TestCase):
    def setUp(self):
        self.outputs, self.haptics, self.speaker = queue.Queue(), queue.Queue(), queue.Queue()
        self.device = vds.VirtualDualSense(self.outputs.put, self.haptics.put,
                                           lambda samples, starts: self.speaker.put((samples, starts)),
                                           address=bytes(range(1, 7)))
        self.server = vds.UsbIpServer(self.device)
        self.addCleanup(self.device.close)
        self.addCleanup(self.server.close)

    def client(self, attach=True):
        client = UsbIpClient(self.server.port)
        self.addCleanup(client.close)
        if attach:
            self.assertIsNotNone(client.attach())
        return client


class EnumerationTests(DeviceCase):
    def test_the_device_list_shows_a_wired_dualsense_with_four_interfaces(self):
        client = self.client(attach=False)
        client.socket.sendall(struct.pack(">HHI", vds.VERSION, vds.OP_REQ_DEVLIST, 0))
        self.assertEqual(struct.unpack(">HHII", client.receive(12)), (vds.VERSION, vds.OP_REP_DEVLIST, 0, 1))
        info = client.receive(312 + 16)
        self.assertEqual(struct.unpack_from(">HH", info, 300), (0x054C, 0x0CE6))
        self.assertEqual(info[311], 4)
        self.assertEqual([info[312 + 4 * number] for number in range(4)], [1, 1, 1, 3])  # audio x3, HID

    def test_only_its_own_bus_id_can_be_attached_and_only_once(self):
        self.assertIsNone(self.client(attach=False).attach(b"9-9"))
        first = self.client()
        self.assertTrue(self.device.is_plugged)
        self.assertIsNone(self.client(attach=False).attach())
        first.close()
        deadline = time.monotonic() + 5
        while self.device.is_plugged and time.monotonic() < deadline:
            time.sleep(0.01)
        self.assertFalse(self.device.is_plugged)
        self.client()

    def test_descriptors_are_cut_to_what_windows_asks_for(self):
        client = self.client()
        self.assertEqual(client.control(0x80, GET_DESCRIPTOR, 0x0100, 0, 8), (0, vds.DEVICE_DESCRIPTOR[:8]))
        self.assertEqual(client.control(0x80, GET_DESCRIPTOR, 0x0200, 0, 9), (0, vds.CONFIG_DESCRIPTOR[:9]))
        status, config = client.control(0x80, GET_DESCRIPTOR, 0x0200, 0, 255)
        self.assertEqual((status, len(config)), (0, struct.unpack_from("<H", config, 2)[0]))
        self.assertEqual(client.control(0x81, GET_DESCRIPTOR, 0x2200, 3, 512), (0, vds.REPORT_DESCRIPTOR))
        self.assertEqual(client.control(0x80, GET_DESCRIPTOR, 0x0302, 0x0409, 255)[1][2:].decode("utf-16-le"),
                         "DualSense Wireless Controller")
        self.assertEqual(client.control(0x80, GET_DESCRIPTOR, 0x0303, 0x0409, 255), (-vds.EPIPE, b""))

    def test_configuration_is_what_tells_orbit_that_windows_accepted_it(self):
        client = self.client()
        self.assertFalse(self.device.configured.is_set())
        self.assertEqual(client.control(0x00, 0x09, 1, 0), (0, b""))
        self.assertTrue(self.device.configured.wait(2))
        self.assertEqual(client.control(0x80, 0x08, 0, 0, 1), (0, b"\x01"))
        client.close()
        deadline = time.monotonic() + 5
        while self.device.configured.is_set() and time.monotonic() < deadline:
            time.sleep(0.01)
        self.assertFalse(self.device.configured.is_set())

    def test_every_feature_report_has_the_length_the_descriptor_declares(self):
        client = self.client()
        for report_id, length in vds.FEATURE_LENGTHS.items():
            with self.subTest(report=hex(report_id)):
                status, data = client.control(0xA1, 0x01, 0x0300 | report_id, 3, 255)
                self.assertEqual((status, len(data), data[0]), (0, length, report_id))
        address = client.control(0xA1, 0x01, 0x0309, 3, 20)[1][1:7]
        self.assertEqual(address, bytes(range(6, 0, -1)))
        self.assertEqual(client.control(0xA1, 0x01, 0x0377, 3, 20)[0], -vds.EPIPE)

    def test_the_calibration_corrects_nothing(self):
        report = vds.calibration_report()
        values = struct.unpack_from("<17h", report, 1)
        self.assertEqual(values[:3], (0, 0, 0))
        speed = values[9] + values[10]
        for axis in range(3):
            plus, minus = values[3 + 2 * axis:5 + 2 * axis]
            self.assertAlmostEqual(speed / (plus - minus), 1 / vds.GYRO_UNITS_PER_DPS)
            plus, minus = values[11 + 2 * axis:13 + 2 * axis]
            self.assertEqual((plus - minus, plus + minus), (2 * vds.ACCEL_UNITS_PER_G, 0))

    def test_an_impossible_transfer_ends_the_connection(self):
        client = self.client()
        with self.assertLogs(vds.LOGGER, "INFO"):
            client.send(1, False, length=vds.MAX_TRANSFER_BYTES + 1)
            with self.assertRaises((ConnectionError, OSError)):
                client.receive(1)
            time.sleep(0.05)


class InputTests(DeviceCase):
    def message(self, touching=0, buttons=0, l2=0, r2=0, sticks=(128, 128, 128, 128), points=(0, 0, 0, 0),
                motion=(0, 0, 0, 0, 0, 0), stamp=0, battery=80, battery_state=0):
        return struct.pack("<BBI6B4H6hIBB", vds.INPUT_KIND, touching, buttons, l2, r2, *sticks, *points, *motion, stamp,
                           battery, battery_state)

    def build(self, **fields):
        return vds.InputReportBuilder().build(vds.ControllerInput.parse(self.message(**fields)))

    def test_message_length_and_kind_are_checked(self):
        self.assertEqual(vds.INPUT_LENGTH, 38)
        for data in (b"", self.message()[:-1], self.message() + b"\0", b"\x02" + self.message()[1:]):
            with self.subTest(length=len(data)), self.assertRaises(ValueError):
                vds.ControllerInput.parse(data)

    def test_every_button_lands_on_its_own_bit(self):
        expected = {"square": (8, 0x18), "cross": (8, 0x28), "circle": (8, 0x48), "triangle": (8, 0x88),
                    "l1": (9, 0x01), "r1": (9, 0x02), "create": (9, 0x10), "options": (9, 0x20), "l3": (9, 0x40),
                    "r3": (9, 0x80), "ps": (10, 0x01), "touchpad": (10, 0x02), "mute": (10, 0x04),
                    "up": (8, 0x00), "right": (8, 0x02), "down": (8, 0x04), "left": (8, 0x06)}
        idle = self.build()
        self.assertEqual(idle[8:11], b"\x08\x00\x00")
        for name, (offset, value) in expected.items():
            with self.subTest(button=name):
                report = bytearray(self.build(buttons=vds.BUTTONS[name]))
                self.assertEqual(report[offset], value)
                report[offset] = idle[offset]
                self.assertEqual(bytes(report[8:11]), idle[8:11])
        self.assertEqual(self.build(buttons=vds.BUTTONS["up"] | vds.BUTTONS["left"])[8], 0x07)
        self.assertEqual(self.build(buttons=vds.BUTTONS["up"] | vds.BUTTONS["down"])[8], 0x08)

    def test_trigger_clicks_follow_the_triggers(self):
        report = self.build(l2=200, r2=0, buttons=vds.BUTTONS["r2"])
        self.assertEqual((report[5], report[6], report[9]), (200, 0, 0x04))

    def test_sticks_motion_touches_and_battery(self):
        report = self.build(sticks=(0, 255, 10, 20), touching=3, points=(1919, 1079, 5000, 5000),
                            motion=(1, -2, 3, -4, 5, -6), stamp=1000, battery=47, battery_state=1)
        self.assertEqual(report[1:5], bytes((0, 255, 10, 20)))
        self.assertEqual(struct.unpack_from("<6hI", report, 16), (1, -2, 3, -4, 5, -6, 3000))
        for offset in (33, 37):
            self.assertFalse(report[offset] & 0x80)
            self.assertEqual((report[offset + 1] | (report[offset + 2] & 0x0F) << 8,
                              report[offset + 2] >> 4 | report[offset + 3] << 4), (1919, 1079))
        self.assertNotEqual(report[33] & 0x7F, report[37] & 0x7F)
        self.assertEqual((report[53], report[54]), (5 | 1 << 4, 0x08))

    def test_a_lifted_finger_keeps_its_number_until_the_next_touch(self):
        builder = vds.InputReportBuilder()
        down = vds.ControllerInput(touches=((10, 20), None))
        first = builder.build(down)[33]
        self.assertEqual(builder.build(down)[33], first)
        self.assertEqual(builder.build(vds.ControllerInput())[33], first | 0x80)
        self.assertEqual(builder.build(down)[33], first + 1)

    def test_a_read_waits_for_input_and_gets_the_newest_moment(self):
        client = self.client()
        waiting = client.send(vds.EP_HID_IN, True, length=64)
        self.device.push_input(vds.ControllerInput(sticks=(1, 2, 3, 4)))
        _, sequence, status, report, _ = client.answer(True)
        self.assertEqual((sequence, status, len(report), report[1:5]), (waiting, 0, 64, bytes((1, 2, 3, 4))))
        for x in range(10, 60):  # the stick moves while Windows is not reading: only the end matters
            self.device.push_input(vds.ControllerInput(sticks=(x, 0, 0, 0)))
        client.send(vds.EP_HID_IN, True, length=64)
        self.assertEqual(client.answer(True)[3][1], 59)

    def test_a_quick_press_is_never_lost(self):
        client = self.client()
        press = vds.ControllerInput(buttons=vds.BUTTONS["cross"])
        for state in (press, vds.ControllerInput(), press, vds.ControllerInput()):
            self.device.push_input(state)
        pressed = []
        for _ in range(4):
            client.send(vds.EP_HID_IN, True, length=64)
            pressed.append(bool(client.answer(True)[3][8] & 0x20))
        self.assertEqual(pressed, [True, False, True, False])

    def test_going_silent_lets_go_of_everything_but_keeps_the_battery(self):
        client = self.client()
        self.device.push_input(vds.ControllerInput(buttons=vds.BUTTONS["cross"], l2=255, battery=30, battery_state=0))
        self.device.release_all()
        client.send(vds.EP_HID_IN, True, length=64)
        report = client.answer(True)[3]
        self.assertEqual((report[1:7], report[8] >> 4, report[53]), (bytes((128, 128, 128, 128, 0, 0)), 0, 3))

    def test_windows_can_take_back_a_waiting_read(self):
        client = self.client()
        waiting = client.send(vds.EP_HID_IN, True, length=64)
        unlink = client.unlink(waiting)
        self.assertEqual(client.answer(True)[:3], (vds.RET_UNLINK, unlink, -vds.ECONNRESET))
        self.device.push_input(vds.ControllerInput(sticks=(7, 7, 7, 7)))  # goes to the next read instead
        again = client.send(vds.EP_HID_IN, True, length=64)
        _, sequence, _, report, _ = client.answer(True)
        self.assertEqual((sequence, report[1]), (again, 7))
        self.assertEqual(client.unlink(again), client.answer(True)[1])


class OutputTests(DeviceCase):
    def test_reports_change_only_what_their_flags_name(self):
        weapon = bytes([0x25, 0x04, 0x01, 0x07]) + bytes(7)
        state = vds.ControllerOutput()
        state = state.apply_report(output_report(0x04, right_trigger=weapon, left_trigger=weapon))
        self.assertEqual((state.right_trigger, state.left_trigger), (weapon, vds.TRIGGER_OFF))
        state = state.apply_report(output_report(0x03, right_motor=255, left_motor=16))
        self.assertEqual((state.rumble_high, state.rumble_low, state.right_trigger), (65535, 4112, weapon))
        state = state.apply_report(output_report(flags1=0x14, light=(1, 2, 3), leds=0x3F))
        self.assertEqual((state.light, state.player_leds, state.rumble_low), ((1, 2, 3), 0x1F, 0))
        self.assertEqual(state.apply_report(output_report(flags2=0x04, left_motor=1)).rumble_low, 257)
        self.assertEqual(state.apply_report(b"\x02\xff"), state)

    def test_the_phone_gets_the_merged_state_once_per_change(self):
        client = self.client()
        report = output_report(0x0C, left_trigger=bytes([0x21]) + bytes(10), right_trigger=vds.TRIGGER_OFF)
        for _ in range(3):
            sequence = client.send(vds.EP_HID_OUT, False, data=report)
            self.assertEqual(client.answer(False)[1:3], (sequence, 0))
        self.assertEqual(self.outputs.get(timeout=2).left_trigger[0], 0x21)
        self.assertEqual(client.control(0x21, 0x09, 0x0202, 3, data=output_report(0x01, left_motor=9))[0], 0)
        state = self.outputs.get(timeout=2)
        self.assertEqual((state.rumble_low, state.left_trigger[0]), (9 * 257, 0x21))
        self.assertTrue(self.outputs.empty())

    def test_the_state_message(self):
        message = vds.ControllerOutput(rumble_low=1, rumble_high=2, light=(3, 4, 5), speaker_volume=6).encode()
        self.assertEqual(len(message), vds.STATE_LENGTH)
        self.assertEqual(message, b"\x02\x01\x01\0\x02\0" + vds.TRIGGER_OFF * 2 + b"\x03\x04\x05\0\x06")

    def test_windows_volume_and_mute(self):
        client = self.client()
        self.assertEqual(client.control(0xA1, 0x82, 0x0200, 0x0200, 2)[1], struct.pack("<h", -60 * 256))
        self.assertEqual(client.control(0x21, 0x01, 0x0200, 0x0200, data=struct.pack("<h", -6 * 256))[0], 0)
        self.assertEqual(self.outputs.get(timeout=2).speaker_volume, 128)
        self.assertEqual(client.control(0xA1, 0x81, 0x0200, 0x0200, 2)[1], struct.pack("<h", -6 * 256))
        client.control(0x21, 0x01, 0x0100, 0x0200, data=b"\x01")
        self.assertEqual(self.outputs.get(timeout=2).speaker_volume, 0)
        client.control(0x21, 0x01, 0x0100, 0x0200, data=b"\x00")
        self.assertEqual(self.outputs.get(timeout=2).speaker_volume, 128)


class SoundTests(DeviceCase):
    def test_channels_are_split_and_played_in_real_time(self):
        client = self.client()
        started = time.perf_counter()
        for _ in range(10):  # 10 transfers of 10 ms
            client.send(vds.EP_AUDIO_OUT, False, data=sound(480), iso=[384] * 10)
        for _ in range(10):
            _, _, status, _, packets = client.answer(False)
            self.assertEqual((status, [packet[2:] for packet in packets]), (0, [(384, 0)] * 10))
        self.assertGreater(time.perf_counter() - started, 0.09)
        haptics, (speaker, starts) = self.haptics.get(timeout=2), self.speaker.get(timeout=2)
        self.assertEqual((len(haptics), haptics[0], haptics[1]), (960, 2000, -2000))
        self.assertEqual((len(speaker), speaker[0], speaker[1], starts), (960, 1000, -1000, True))
        self.assertFalse(self.speaker.get(timeout=2)[1])

    def test_only_haptics_costs_no_speaker_messages(self):
        client = self.client()
        client.send(vds.EP_AUDIO_OUT, False, data=sound(480, (0, 0, 500, 500)), iso=[384] * 10)
        client.answer(False)
        self.assertEqual(self.haptics.get(timeout=2)[0], 500)
        self.assertTrue(self.speaker.empty())

    def test_silence_stops_after_a_short_tail(self):
        gate = vds.SilenceGate()
        loud, quiet = array("h", [900] * 960), array("h", [0] * 960)
        self.assertEqual(gate.push(quiet), (False, False))
        self.assertEqual(gate.push(loud), (True, True))
        self.assertEqual(gate.push(loud), (True, False))
        self.assertEqual([gate.push(quiet)[0] for _ in range(6)], [True] * 5 + [False])
        self.assertEqual(gate.push(loud), (True, True))
        self.assertEqual(gate.push(array("h")), (False, False))

    def test_the_microphone_is_silent(self):
        client = self.client()
        client.send(vds.EP_MICROPHONE, True, length=1960, iso=[196] * 10)
        _, _, status, data, packets = client.answer(True)
        self.assertEqual((status, data), (0, bytes(1920)))
        self.assertEqual([packet[2] for packet in packets], [192] * 10)

    def test_a_sound_message_is_little_endian_pcm(self):
        self.assertEqual(vds.sound_message(vds.SPEAKER_KIND, 1, array("h", [1, -2])), b"\x04\x01\x01\x00\xfe\xff")


class PacerTests(unittest.TestCase):
    def test_a_late_start_is_not_rushed_and_endpoints_are_independent(self):
        pacer = vds.Pacer()
        self.addCleanup(pacer.close)
        order, done = [], threading.Event()
        started = time.perf_counter()
        pacer.schedule(1, 40, lambda: order.append("out"))
        pacer.schedule(2, 10, lambda: order.append("in"))
        pacer.schedule(1, 40, lambda: (order.append("out again"), done.set()))
        self.assertTrue(done.wait(3))
        self.assertGreater(time.perf_counter() - started, 0.075)
        self.assertEqual(order, ["in", "out", "out again"])
        time.sleep(0.15)
        done.clear()
        started = time.perf_counter()
        pacer.schedule(1, 20, done.set)
        self.assertTrue(done.wait(3))
        self.assertGreater(time.perf_counter() - started, 0.015)


class AddressTests(unittest.TestCase):
    def test_the_address_is_stable_local_and_unicast(self):
        first = vds.hardware_address("PC")
        self.assertEqual(first, vds.hardware_address("PC"))
        self.assertNotEqual(first, vds.hardware_address("Other"))
        self.assertEqual((len(first), first[0]), (6, 0x02))

    def test_released_keeps_motion_time(self):
        state = replace(vds.ControllerInput(), motion_time=5, buttons=1)
        self.assertEqual((state.released().motion_time, state.released().buttons), (5, 0))


if __name__ == "__main__":
    unittest.main()
