"""A DualSense that exists only in software: what a wired one answers on USB, served over USB/IP.

usbip-win2 (orbit_dualsense.py installs it) is a Microsoft-signed driver that plugs a USB device it
reaches over TCP into Windows. Here the "remote" device is this module, listening on 127.0.0.1 only:
Windows enumerates `USB\\VID_054C&PID_0CE6`, loads its own HID and audio drivers, and games find the
wired DualSense they need for adaptive triggers and haptics. No driver of Orbit's own is involved.

    interface 0  audio control
    interface 1  audio out, isochronous OUT 0x01: 4 channels, 48 kHz, 16-bit. Channels 1-2 are the
                 controller's speaker, channels 3-4 its left and right haptic actuators
    interface 2  audio in, isochronous IN 0x82: the microphone, answered with silence
    interface 3  HID, interrupt IN 0x84 (input report 0x01), interrupt OUT 0x03 (output report 0x02)

Protocol: https://docs.kernel.org/usb/usbip_protocol.html (big-endian). Report layouts: Linux
`hid-playstation.c`. The USB/IP server, the endpoint handling and the descriptors, which were read
from a wired controller, are adapted from "Bluetooth DualSense as wired USB" by arpan2711
(https://github.com/arpan2711/dualsense-bluetooth-as-usb), MIT License, Copyright (c) 2026 arpan2711;
the full text is in THIRD_PARTY_NOTICES.md. The calibration and pairing reports are Orbit's own.

Nothing here touches Windows, so the tests drive it with a small USB/IP client.
"""
from array import array
import collections
from dataclasses import dataclass, replace
import hashlib
import heapq
import itertools
import logging
import math
import os
import socket
import struct
import sys
import threading
import time

LOGGER = logging.getLogger("orbit.dualsense")

# What the phone sends --------------------------------------------------------------------------

BUTTONS = {name: 1 << bit for bit, name in enumerate((
    "square", "cross", "circle", "triangle", "l1", "r1", "l2", "r2", "create", "options", "l3", "r3",
    "ps", "touchpad", "mute"))}
BUTTONS.update({"up": 1 << 16, "right": 1 << 17, "down": 1 << 18, "left": 1 << 19})
KNOWN_BUTTONS = sum(BUTTONS.values())
TOUCHPAD_SIZE = (1920, 1080)
UNKNOWN = 0xFF
BATTERY_DISCHARGING, BATTERY_CHARGING, BATTERY_FULL = 0, 1, 2

INPUT_KIND, STATE_KIND, HAPTICS_KIND, SPEAKER_KIND = 1, 2, 3, 4
_INPUT = struct.Struct("<BBI6B4H6hIBB")
INPUT_LENGTH = _INPUT.size  # 38
_STATE = struct.Struct("<BBHH11s11s3sBB")
STATE_LENGTH = _STATE.size  # 33
STATE_HAS_LIGHT, STATE_HAS_PLAYER_LEDS = 1, 2
SPEAKER_RESTARTS = 1


@dataclass(frozen=True)
class ControllerInput:
    """One moment of the controller, in the DualSense's own units and axes."""
    buttons: int = 0
    l2: int = 0
    r2: int = 0
    sticks: tuple = (128, 128, 128, 128)  # left x, left y, right x, right y; 0 is left/up
    touches: tuple = (None, None)  # (x, y) on the 1920 x 1080 touchpad, or None
    gyro: tuple = (0, 0, 0)
    accel: tuple = (0, 8192, 0)  # lying flat: 1 g
    motion_time: int = 0  # microseconds, wraps at 2^32
    battery: int = UNKNOWN
    battery_state: int = UNKNOWN

    @classmethod
    def parse(cls, data):
        """The phone's binary message; ValueError when it is not one."""
        if len(data) != INPUT_LENGTH or data[0] != INPUT_KIND:
            raise ValueError("Unexpected controller message.")
        (_, touching, buttons, l2, r2, lx, ly, rx, ry, x1, y1, x2, y2, *motion, stamp, battery,
         battery_state) = _INPUT.unpack(data)
        width, height = TOUCHPAD_SIZE

        def finger(bit, x, y):
            return (min(x, width - 1), min(y, height - 1)) if touching & bit else None
        return cls(buttons=buttons & KNOWN_BUTTONS, l2=l2, r2=r2, sticks=(lx, ly, rx, ry),
                   touches=(finger(1, x1, y1), finger(2, x2, y2)), gyro=tuple(motion[:3]), accel=tuple(motion[3:]),
                   motion_time=stamp, battery=battery if battery <= 100 else UNKNOWN,
                   battery_state=battery_state if battery_state <= BATTERY_FULL else UNKNOWN)

    def released(self):
        """The same controller with nobody touching it: what games see when the phone goes silent."""
        return replace(self, buttons=0, l2=0, r2=0, sticks=(128, 128, 128, 128), touches=(None, None), gyro=(0, 0, 0))

    def same_presses(self, other):
        """No button, trigger click or finger changed, so `other` may simply replace this one."""
        return (self.buttons == other.buttons and bool(self.l2) == bool(other.l2) and bool(self.r2) == bool(other.r2)
                and [touch is None for touch in self.touches] == [touch is None for touch in other.touches])


_HATS = {(0, -1): 0, (1, -1): 1, (1, 0): 2, (1, 1): 3, (0, 1): 4, (-1, 1): 5, (-1, 0): 6, (-1, -1): 7}


class InputReportBuilder:
    """USB input report 0x01 (64 bytes), with the counters a real controller keeps."""

    def __init__(self):
        self._sequence = 0
        self._packets = 0
        self._touch_ids = [0, 0]
        self._touching = [False, False]
        self._last_points = [(0, 0), (0, 0)]

    def build(self, state):
        report = bytearray(64)
        report[0] = 0x01
        report[1:5] = bytes(state.sticks)
        report[5], report[6] = state.l2, state.r2
        report[7] = self._sequence
        self._sequence = (self._sequence + 1) & 0xFF
        buttons = state.buttons & ~(BUTTONS["l2"] | BUTTONS["r2"])
        buttons |= (BUTTONS["l2"] if state.l2 else 0) | (BUTTONS["r2"] if state.r2 else 0)

        def held(name):
            return bool(buttons & BUTTONS[name])
        direction = (held("right") - held("left"), held("down") - held("up"))
        report[8] = _HATS.get(direction, 8) | (buttons & 0x0F) << 4
        report[9] = buttons >> 4 & 0xFF
        report[10] = buttons >> 12 & 0x07
        struct.pack_into("<I", report, 12, self._packets)
        self._packets = (self._packets + 1) & 0xFFFFFFFF
        stamp = state.motion_time * 3 & 0xFFFFFFFF  # thirds of a microsecond
        struct.pack_into("<6hI", report, 16, *state.gyro, *state.accel, stamp)
        for finger, touch in enumerate(state.touches):
            if touch is not None:
                if not self._touching[finger]:
                    self._touch_ids[finger] = max(self._touch_ids) + 1 & 0x7F
                self._last_points[finger] = touch
            self._touching[finger] = touch is not None
            x, y = self._last_points[finger]
            offset = 33 + 4 * finger
            report[offset] = self._touch_ids[finger] | (0 if touch is not None else 0x80)
            report[offset + 1] = x & 0xFF
            report[offset + 2] = x >> 8 & 0x0F | (y & 0x0F) << 4
            report[offset + 3] = y >> 4 & 0xFF
        report[42] = report[43] = 0x09  # where each trigger's motor stands: at rest
        struct.pack_into("<I", report, 49, stamp)
        level = 10 if state.battery == UNKNOWN else min(10, (state.battery + 5) // 10)
        charging = BATTERY_CHARGING if state.battery_state == UNKNOWN else state.battery_state
        report[53] = level | charging << 4
        report[54] = 0x08  # USB connected
        return bytes(report)


# What the game sends -----------------------------------------------------------------------------

TRIGGER_OFF = bytes([0x05]) + bytes(10)


@dataclass(frozen=True)
class ControllerOutput:
    """Everything a game last asked of the controller. Output reports change only the parts their
    flags name, so the phone always gets the whole, merged state: a skipped message loses nothing."""
    rumble_low: int = 0
    rumble_high: int = 0
    left_trigger: bytes = TRIGGER_OFF  # effect type and ten parameters, as Sony's library writes them
    right_trigger: bytes = TRIGGER_OFF
    light: tuple | None = None
    player_leds: int | None = None
    speaker_volume: int = 255  # Windows' volume for the controller's sound device, 0 when muted

    def apply_report(self, report):
        """The state after USB output report 0x02 (with its id byte)."""
        if len(report) < 48 or report[0] != 0x02:
            return self
        common = report[1:48]
        flags0, flags1, flags2 = common[0], common[1], common[38]
        changes = {}
        # Rumble emulation runs only while one of its flags is set; a report without them hands the
        # actuators back to the game's sound (SDL: "leaving rumble bits off restores audio haptics").
        if flags0 & 0x01 or flags2 & 0x04:
            changes.update(rumble_high=common[2] * 257, rumble_low=common[3] * 257)
        else:
            changes.update(rumble_high=0, rumble_low=0)
        if flags0 & 0x04:
            changes["right_trigger"] = bytes(common[10:21])
        if flags0 & 0x08:
            changes["left_trigger"] = bytes(common[21:32])
        if flags1 & 0x04:
            changes["light"] = tuple(common[44:47])
        if flags1 & 0x10:
            changes["player_leds"] = common[43] & 0x1F
        return replace(self, **changes)

    def encode(self):
        """The binary message for the phone."""
        flags = (STATE_HAS_LIGHT if self.light is not None else 0) | (STATE_HAS_PLAYER_LEDS if self.player_leds is not None else 0)
        return _STATE.pack(STATE_KIND, flags, self.rumble_low, self.rumble_high, self.left_trigger, self.right_trigger,
                           bytes(self.light or (0, 0, 0)), self.player_leds or 0, self.speaker_volume)


class SilenceGate:
    """Lets sound through, and a little silence after it. Windows streams zeros to a sound device as
    long as anything has it open; those need no network."""
    THRESHOLD = 8  # of 32768
    TAIL_FRAMES = 2400  # 50 ms

    def __init__(self):
        self._left = 0

    def push(self, samples):
        """(send these samples, they start a new sound) for interleaved stereo samples."""
        if not samples:
            return False, False
        if max(samples) > self.THRESHOLD or min(samples) < -self.THRESHOLD:
            starts = self._left <= 0
            self._left = self.TAIL_FRAMES
            return True, starts
        if self._left > 0:
            self._left -= len(samples) // 2
            return True, False
        return False, False


def split_channels(pcm):
    """(speaker, haptics) as interleaved stereo int16 arrays from the 4-channel USB sound."""
    samples = array("h")
    samples.frombytes(pcm[:len(pcm) - len(pcm) % 8])
    if sys.byteorder == "big":
        samples.byteswap()
    speaker, haptics = array("h", bytes(len(samples))), array("h", bytes(len(samples)))
    speaker[0::2], speaker[1::2] = samples[0::4], samples[1::4]
    haptics[0::2], haptics[1::2] = samples[2::4], samples[3::4]
    return speaker, haptics


def sound_message(kind, flags, samples):
    if sys.byteorder == "big":
        samples = array("h", samples)
        samples.byteswap()
    return bytes([kind, flags]) + samples.tobytes()


# Descriptors --------------------------------------------------------------------------------------

DEVICE_DESCRIPTOR = bytes.fromhex("12010002000000404c05e60c000101020001")
CONFIG_DESCRIPTOR = bytes.fromhex(
    "0902e300040100c0fa0904000000010100000a2401000149000201020c24020101010604330000000c240602010103000000"
    "00000924030301030402000c2402040204030203000000092406050401030000092403060101010500090401000001020000"
    "090401010101020000072401010101000b2402010402100180bb000905010988010400000725010000000009040200000102"
    "0000090402010101020000072401060101000b2402010202100180bb0009058205c400040000072501000000000904030002"
    "030000000921110100012221010705840340000607050303400006")
REPORT_DESCRIPTOR = bytes.fromhex(
    "05010905a1018501093009310932093509330934150026ff007508950681020600ff09209501810205010939150025073500"
    "463b016514750495018142650005091901290f150025017501950f81020600ff0921950d81020600ff0922150026ff007508"
    "9534810285020923952f9102850509339528b10285080934952fb102850909249513b102850a0925951ab102850b09419529"
    "b102850c09429529b10285200926953fb102852109279504b10285220940953fb10285800928953fb10285810929953fb102"
    "8582092a9509b1028583092b953fb1028584092c953fb1028585092d9502b10285a0092e9501b10285e0092f953fb10285f0"
    "0930953fb10285f10931953fb10285f20932950fb10285f40935953fb10285f509369503b102c0")
LANGUAGE = 0x0409
STRINGS = {1: "Sony Interactive Entertainment", 2: "DualSense Wireless Controller"}
PRODUCT_NAME = STRINGS[2]

# Every feature report the descriptor declares, with its length (id byte included).
FEATURE_LENGTHS = {0x05: 41, 0x08: 48, 0x09: 20, 0x0A: 27, 0x0B: 42, 0x0C: 42, 0x20: 64, 0x21: 5, 0x22: 64,
                   0x80: 64, 0x81: 64, 0x82: 10, 0x83: 64, 0x84: 64, 0x85: 3, 0xA0: 2, 0xE0: 64, 0xF0: 64, 0xF1: 64,
                   0xF2: 16, 0xF4: 64, 0xF5: 4}
_FIRMWARE = bytes.fromhex(
    "204a756c202034203230323531303a31303a333202000400170600002a00100100c801000000000000000000300600003c00"
    "01000a0002000600000000000000")
_HARDWARE = bytes.fromhex(
    "220200170600002a0010010000000000000000000000000a00020006000000190000001d6c0e1f0100010300004150335a32"
    "3135133c00010076030000000000")

# Orbit sends motion already calibrated, so the calibration report says "nothing to correct":
# 540 degrees per second and 1 g read exactly this many units, in both directions.
GYRO_REFERENCE_DPS = 540
GYRO_REFERENCE_UNITS = 8856
GYRO_UNITS_PER_DPS = GYRO_REFERENCE_UNITS / GYRO_REFERENCE_DPS  # 16.4
ACCEL_UNITS_PER_G = 8192


def calibration_report():
    gyro = (GYRO_REFERENCE_UNITS, -GYRO_REFERENCE_UNITS) * 3
    accel = (ACCEL_UNITS_PER_G, -ACCEL_UNITS_PER_G) * 3
    values = (0, 0, 0, *gyro, GYRO_REFERENCE_DPS, GYRO_REFERENCE_DPS, *accel)
    return (bytes([0x05]) + struct.pack("<17h", *values)).ljust(FEATURE_LENGTHS[0x05], b"\0")


def hardware_address(seed=None):
    """A locally administered address that stays the same on this PC (games use it as a serial)."""
    seed = seed if seed is not None else os.environ.get("COMPUTERNAME") or socket.gethostname()
    digest = hashlib.sha256(b"orbit-virtual-dualsense:" + str(seed).encode("utf-8", "replace")).digest()
    return bytes([0x02]) + digest[:5]


def feature_reports(address):
    reports = {report_id: bytes([report_id]).ljust(length, b"\0") for report_id, length in FEATURE_LENGTHS.items()}
    reports[0x05] = calibration_report()
    reports[0x09] = (bytes([0x09]) + address[::-1] + b"\x08\x25\x00").ljust(FEATURE_LENGTHS[0x09], b"\0")
    reports[0x20], reports[0x22] = _FIRMWARE, _HARDWARE
    reports[0x83] = bytes([0x83, 0xFF, 0xFF, 0xFF, 0xFF]).ljust(FEATURE_LENGTHS[0x83], b"\0")
    reports[0x85] = bytes([0x85, 0x00, 0xFF])
    reports[0xE0] = (bytes.fromhex("e00100010000000000000000" "06")).ljust(FEATURE_LENGTHS[0xE0], b"\0")
    reports[0xF2] = bytes.fromhex("f20000100000").ljust(FEATURE_LENGTHS[0xF2], b"\0")
    return reports


# USB/IP -------------------------------------------------------------------------------------------

VERSION = 0x0111
OP_REQ_DEVLIST, OP_REP_DEVLIST = 0x8005, 0x0005
OP_REQ_IMPORT, OP_REP_IMPORT = 0x8003, 0x0003
CMD_SUBMIT, CMD_UNLINK, RET_SUBMIT, RET_UNLINK = 1, 2, 3, 4
USB_SPEED_HIGH = 3
EPIPE, ECONNRESET = 32, 104  # the endpoint stalled; the transfer was unlinked before it finished
BUSID = "1-1"
NO_ISO = 0xFFFFFFFF
MAX_TRANSFER_BYTES = 1024 * 1024
MAX_ISO_PACKETS = 1024


def receive_exactly(connection, count):
    data = bytearray()
    while len(data) < count:
        chunk = connection.recv(count - len(data))
        if not chunk:
            raise ConnectionError("The USB/IP client closed the connection.")
        data += chunk
    return bytes(data)


def device_info(with_interfaces):
    device, config = DEVICE_DESCRIPTOR, CONFIG_DESCRIPTOR
    vendor, product, release = struct.unpack_from("<HHH", device, 8)
    info = struct.pack(">256s32sIIIHHHBBBBBB", b"/sys/devices/orbit-dualsense", BUSID.encode(), 1, 1, USB_SPEED_HIGH,
                       vendor, product, release, device[4], device[5], device[6], config[5], device[17], config[4])
    if with_interfaces:
        offset = 0
        while offset < len(config):
            if config[offset + 1] == 4 and config[offset + 3] == 0:  # an interface's first setting
                info += bytes([*config[offset + 5:offset + 8], 0])
            offset += config[offset]
    return info


class IsoPacket:
    __slots__ = ("offset", "length", "actual", "status")

    def __init__(self, offset, length):
        self.offset, self.length, self.actual, self.status = offset, length, 0, 0


class Transfer:
    """One USB request (URB). The device finishes it with `complete`, from any thread, whenever it
    has an answer: an interrupt IN waits until there is input."""
    __slots__ = ("connection", "sequence", "endpoint", "incoming", "length", "start_frame", "packet_count", "setup",
                 "data", "packets", "done")

    def complete(self, status=0, data=b""):
        """False when Windows took the request back in the meantime."""
        return self.connection.finish(self, status, data)


class UsbIpConnection:
    """The driver's connection once it imported the device."""

    def __init__(self, connection, device):
        self._socket, self._device = connection, device
        self._send_lock = threading.Lock()
        self._lock = threading.Lock()
        self._open = {}

    def _send(self, data):
        with self._send_lock:
            self._socket.sendall(data)

    def serve(self):
        while True:
            command, sequence, _, direction, endpoint = struct.unpack(">IIIII", receive_exactly(self._socket, 20))
            body = receive_exactly(self._socket, 28)
            if command == CMD_SUBMIT:
                self._submit(sequence, direction, endpoint, body)
            elif command == CMD_UNLINK:
                self._unlink(sequence, struct.unpack_from(">I", body)[0])
            else:
                raise ConnectionError(f"Unknown USB/IP command {command}.")

    def _submit(self, sequence, direction, endpoint, body):
        _, length, start_frame, packets, _ = struct.unpack_from(">IiiIi", body)
        if not 0 <= length <= MAX_TRANSFER_BYTES or (packets != NO_ISO and packets > MAX_ISO_PACKETS):
            raise ConnectionError("The USB/IP client sent an impossible transfer.")
        transfer = Transfer()
        transfer.connection, transfer.sequence, transfer.endpoint = self, sequence, endpoint
        transfer.incoming, transfer.length = direction == 1, length
        transfer.start_frame, transfer.packet_count, transfer.setup = start_frame, packets, body[20:28]
        transfer.data = receive_exactly(self._socket, length) if direction == 0 and length else b""
        transfer.packets = None
        if packets not in (0, NO_ISO):
            raw = receive_exactly(self._socket, 16 * packets)
            transfer.packets = [IsoPacket(*struct.unpack_from(">II", raw, 16 * index)) for index in range(packets)]
        transfer.done = False
        with self._lock:
            self._open[sequence] = transfer
        try:
            self._device.submit(transfer)
        except Exception:
            LOGGER.exception("Virtual DualSense: transfer on endpoint %#x failed", endpoint)
            transfer.complete(-EPIPE)

    def _unlink(self, sequence, target):
        with self._lock:
            transfer = self._open.pop(target, None)
            if transfer is not None:
                transfer.done = True
        self._send(struct.pack(">IIIIIi24x", RET_UNLINK, sequence, 0, 0, 0, -ECONNRESET if transfer else 0))

    def finish(self, transfer, status, data):
        with self._lock:
            if transfer.done:
                return False
            transfer.done = True
            self._open.pop(transfer.sequence, None)
        if not transfer.incoming:
            data = b""
        trailer, errors = b"", 0
        if transfer.packets is not None:
            actual = sum(packet.actual for packet in transfer.packets)
            trailer = b"".join(struct.pack(">IIIi", packet.offset, packet.length, packet.actual, packet.status)
                               for packet in transfer.packets)
            errors = sum(1 for packet in transfer.packets if packet.status)
        else:
            data = data[:transfer.length]
            actual = len(data) if transfer.incoming else len(transfer.data)
        head = struct.pack(">IIIIIiiiIi8x", RET_SUBMIT, transfer.sequence, 0, 0, 0, status, actual,
                           transfer.start_frame, transfer.packet_count, errors)
        try:
            self._send(head + data + trailer)
        except OSError:
            pass  # the connection is gone; serve() notices
        return True


class UsbIpServer:
    """Offers one device on 127.0.0.1. Port 0: any free port, so another USB/IP server on this PC
    (usbipd-win uses 3240) is never in the way."""

    def __init__(self, device, port=0):
        self.device = device
        self._socket = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        if hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
            self._socket.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
        self._socket.bind(("127.0.0.1", port))
        self._socket.listen(2)
        self.port = self._socket.getsockname()[1]
        self._lock = threading.Lock()
        self._clients = set()
        self._running = True
        threading.Thread(target=self._accept, name="orbit-usbip", daemon=True).start()

    def close(self):
        with self._lock:
            self._running = False
            clients = list(self._clients)
        for connection in [self._socket, *clients]:
            for step in (lambda: connection.shutdown(socket.SHUT_RDWR), connection.close):
                try:
                    step()
                except OSError:
                    pass

    def _accept(self):
        while self._running:
            try:
                connection, _ = self._socket.accept()
            except OSError:
                return
            with self._lock:
                if not self._running:
                    connection.close()
                    return
                self._clients.add(connection)
            threading.Thread(target=self._serve, args=(connection,), name="orbit-usbip-device", daemon=True).start()

    def _serve(self, connection):
        try:
            connection.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            _, code, _ = struct.unpack(">HHI", receive_exactly(connection, 8))
            if code == OP_REQ_DEVLIST:
                connection.sendall(struct.pack(">HHII", VERSION, OP_REP_DEVLIST, 0, 1) + device_info(True))
                return
            if code != OP_REQ_IMPORT:
                return
            wanted = receive_exactly(connection, 32).split(b"\0")[0]
            session = UsbIpConnection(connection, self.device)
            if wanted != BUSID.encode() or not self.device.plugged(session):
                connection.sendall(struct.pack(">HHI", VERSION, OP_REP_IMPORT, 1))
                return
            try:
                connection.sendall(struct.pack(">HHI", VERSION, OP_REP_IMPORT, 0) + device_info(False))
                session.serve()
            finally:
                self.device.unplugged(session)
        except (OSError, ConnectionError, struct.error) as error:
            if self._running:
                LOGGER.info("Virtual DualSense: USB/IP connection ended (%s)", error)
        finally:
            with self._lock:
                self._clients.discard(connection)
            connection.close()


class Pacer:
    """Finishes isochronous transfers in real time, one packet per millisecond and endpoint. That is
    the clock Windows' audio stack plays by."""
    PACKET_SECONDS = 0.001

    def __init__(self, clock=time.perf_counter):
        self._clock = clock
        self._heap, self._order = [], itertools.count()
        self._next = {}
        self._changed = threading.Condition()
        self._running = True
        threading.Thread(target=self._loop, name="orbit-dualsense-audio", daemon=True).start()

    def schedule(self, endpoint, packets, finish):
        now = self._clock()
        with self._changed:
            start = self._next.get(endpoint, now)
            if start < now - 0.05:  # the stream started again, or we fell behind: never rush to catch up
                start = now
            due = start + packets * self.PACKET_SECONDS
            self._next[endpoint] = due
            heapq.heappush(self._heap, (due, next(self._order), finish))
            self._changed.notify()

    def restart(self, endpoints=None):
        with self._changed:
            for endpoint in list(self._next) if endpoints is None else endpoints:
                self._next.pop(endpoint, None)

    def close(self):
        with self._changed:
            self._running = False
            self._changed.notify()

    def _loop(self):
        while True:
            with self._changed:
                if not self._running:
                    return
                if not self._heap:
                    self._changed.wait()
                    continue
                remaining = self._heap[0][0] - self._clock()
                if remaining > 0:
                    self._changed.wait(remaining)
                    continue
                finish = heapq.heappop(self._heap)[2]
            finish()


# The device -----------------------------------------------------------------------------------------

EP_AUDIO_OUT, EP_MICROPHONE, EP_HID_OUT, EP_HID_IN = 1, 2, 3, 4
AUDIO_OUT_INTERFACE, MICROPHONE_INTERFACE, HID_INTERFACE = 1, 2, 3
MICROPHONE_PACKET_BYTES = 192  # 1 ms of 48 kHz stereo
SPEAKER_UNIT = 2  # the feature unit with the volume Windows shows for the speaker
MUTE_CONTROL, VOLUME_CONTROL = 1, 2
# UAC1 GET_CUR/MIN/MAX/RES for a volume, in 1/256 dB: 0 dB, -60 dB … 0 dB in 1 dB steps.
VOLUME_ANSWERS = {0x81: 0, 0x82: -60 * 256, 0x83: 0, 0x84: 256}
MAX_QUEUED_INPUTS = 32


def _descriptor(config, kind):
    offset = 0
    while offset < len(config):
        if config[offset + 1] == kind:
            return config[offset:offset + config[offset]]
        offset += config[offset]
    raise ValueError("The descriptor is missing.")


class VirtualDualSense:
    """Answers every endpoint like the real controller. The callbacks run on USB threads and must
    return at once: `on_output(ControllerOutput)`, `on_haptics(array)` and `on_speaker(array, starts)`,
    the arrays interleaved stereo int16 at 48 kHz."""

    def __init__(self, on_output=None, on_haptics=None, on_speaker=None, address=None):
        self.on_output = on_output or (lambda output: None)
        self.on_haptics = on_haptics or (lambda samples: None)
        self.on_speaker = on_speaker or (lambda samples, starts: None)
        self._hid_descriptor = _descriptor(CONFIG_DESCRIPTOR, 0x21)
        self._features = feature_reports(address or hardware_address())
        self._pacer = Pacer()
        self._lock = threading.Lock()
        self._builder = InputReportBuilder()
        self._current = ControllerInput()
        self._last_report = self._builder.build(self._current)
        self._inputs = collections.deque()
        self._waiting = collections.deque()  # interrupt IN transfers without an answer yet
        self._output = ControllerOutput()
        self._speaker_gate, self._haptics_gate = SilenceGate(), SilenceGate()
        self._configuration = 0
        self._settings = {}
        self._audio_values = {}
        self._connection = None
        self.configured = threading.Event()

    def close(self):
        self._pacer.close()

    @property
    def output(self):
        with self._lock:
            return self._output

    @property
    def is_plugged(self):
        with self._lock:
            return self._connection is not None

    # Plugging in and out

    def plugged(self, connection):
        with self._lock:
            if self._connection is not None:
                return False
            self._connection = connection
            self._configuration = 0
            self._settings.clear()
            self._waiting.clear()
        self._pacer.restart()
        return True

    def unplugged(self, connection):
        with self._lock:
            if self._connection is not connection:
                return
            self._connection = None
            self._waiting.clear()
        self.configured.clear()
        self._pacer.restart()

    # Input

    def push_input(self, state):
        """A new moment of the controller. A press and its release both reach the game even when the
        network delivers them together: only moments without a change in what is held are merged."""
        with self._lock:
            self._current = state
            if self._inputs and self._inputs[-1].same_presses(state):
                self._inputs[-1] = state
            else:
                if len(self._inputs) >= MAX_QUEUED_INPUTS:
                    self._inputs.popleft()
                self._inputs.append(state)
        self._answer_waiting()

    def release_all(self):
        """Lets go of everything, without waiting for older moments still queued."""
        with self._lock:
            state = self._current.released()
            self._inputs.clear()
        self.push_input(state)

    def _answer_waiting(self):
        while True:
            with self._lock:
                if not self._waiting or not self._inputs:
                    return
                transfer = self._waiting.popleft()
                if transfer.done:
                    continue
                report = self._last_report = self._builder.build(self._inputs.popleft())
            transfer.complete(0, report)

    # Transfers

    def submit(self, transfer):
        endpoint = transfer.endpoint
        if endpoint == 0:
            self._control(transfer)
        elif endpoint == EP_HID_IN and transfer.incoming:
            with self._lock:
                self._waiting.append(transfer)
            self._answer_waiting()
        elif endpoint == EP_HID_OUT and not transfer.incoming:
            self._output_report(transfer.data)
            transfer.complete(0)
        elif endpoint == EP_AUDIO_OUT and not transfer.incoming and transfer.packets is not None:
            sound = bytearray()
            for packet in transfer.packets:
                sound += transfer.data[packet.offset:packet.offset + packet.length]
                packet.actual = packet.length
            self._pacer.schedule(endpoint, len(transfer.packets), lambda: transfer.complete(0))
            self._play(bytes(sound))
        elif endpoint == EP_MICROPHONE and transfer.incoming and transfer.packets is not None:
            for packet in transfer.packets:
                packet.actual = min(packet.length, MICROPHONE_PACKET_BYTES)
            silence = bytes(sum(packet.actual for packet in transfer.packets))
            self._pacer.schedule(0x80 | endpoint, len(transfer.packets), lambda: transfer.complete(0, silence))
        else:
            transfer.complete(-EPIPE)

    def _play(self, pcm):
        speaker, haptics = split_channels(pcm)
        send, _ = self._haptics_gate.push(haptics)
        if send:
            self.on_haptics(haptics)
        send, starts = self._speaker_gate.push(speaker)
        if send:
            self.on_speaker(speaker, starts)

    def _change_output(self, change):
        with self._lock:
            before = self._output
            after = self._output = change(before)
        if after != before:
            self.on_output(after)

    def _output_report(self, report):
        self._change_output(lambda output: output.apply_report(report))

    # Control requests

    def _control(self, transfer):
        kind, request, value, index, length = struct.unpack("<BBHHH", transfer.setup)
        category, recipient = kind >> 5 & 0x03, kind & 0x1F
        answer = None
        if category == 0:
            answer = self._standard(request, value, index, recipient)
        elif category == 1 and recipient == 1 and index & 0xFF == HID_INTERFACE:
            answer = self._hid(request, value, transfer.data)
        elif category == 1:
            answer = self._audio(recipient, request, value, index, transfer.data)
        if answer is None:
            transfer.complete(-EPIPE)
        else:
            transfer.complete(0, answer[:length] if transfer.incoming else b"")
        if category == 0 and request == 0x09 and answer is not None and value & 0xFF:
            self.configured.set()

    def _standard(self, request, value, index, recipient):
        if request == 0x06:  # GET_DESCRIPTOR
            kind, number = value >> 8, value & 0xFF
            if kind == 0x01:
                return DEVICE_DESCRIPTOR
            if kind == 0x02:
                return CONFIG_DESCRIPTOR if number == 0 else None
            if kind == 0x03:
                if number == 0:
                    return struct.pack("<BBH", 4, 3, LANGUAGE)
                text = STRINGS.get(number)
                return None if text is None else bytes([2 + 2 * len(text), 3]) + text.encode("utf-16-le")
            if kind == 0x06:  # what it would be on a full-speed port: the same
                return bytes([10, 6]) + DEVICE_DESCRIPTOR[2:8] + bytes([DEVICE_DESCRIPTOR[17], 0])
            if kind == 0x21 and recipient == 1:
                return self._hid_descriptor
            if kind == 0x22 and recipient == 1 and index & 0xFF == HID_INTERFACE:
                return REPORT_DESCRIPTOR
            return None
        if request == 0x00:  # GET_STATUS
            return bytes(2)
        if request == 0x08:  # GET_CONFIGURATION
            return bytes([self._configuration])
        if request == 0x09:  # SET_CONFIGURATION
            self._configuration = value & 0xFF
            return b""
        if request == 0x0A:  # GET_INTERFACE
            return bytes([self._settings.get(index & 0xFF, 0)])
        if request == 0x0B:  # SET_INTERFACE: Windows starts or stops a sound stream
            self._settings[index & 0xFF] = value & 0xFF
            self._pacer.restart({AUDIO_OUT_INTERFACE: [EP_AUDIO_OUT],
                                 MICROPHONE_INTERFACE: [0x80 | EP_MICROPHONE]}.get(index & 0xFF, []))
            return b""
        if request in (0x01, 0x03):  # CLEAR_FEATURE, SET_FEATURE
            return b""
        return None

    def _hid(self, request, value, data):
        kind, report_id = value >> 8, value & 0xFF
        if request == 0x01:  # GET_REPORT
            if kind == 3:
                return self._features.get(report_id)
            if kind == 1 and report_id == 0x01:
                with self._lock:
                    return self._last_report
            return None
        if request == 0x09:  # SET_REPORT; feature reports only change a real controller's settings
            if kind == 2:
                self._output_report(data)
            return b""
        if request in (0x0A, 0x0B):  # SET_IDLE, SET_PROTOCOL
            return b""
        if request == 0x02:  # GET_IDLE
            return bytes(1)
        if request == 0x03:  # GET_PROTOCOL
            return bytes([1])
        return None

    def _audio(self, recipient, request, value, index, data):
        key = (recipient, index, value)
        if request == 0x01:  # SET_CUR
            self._audio_values[key] = bytes(data)
            if recipient == 1 and index >> 8 == SPEAKER_UNIT:
                volume = self._speaker_volume()
                self._change_output(lambda output: replace(output, speaker_volume=volume))
            return b""
        if request not in VOLUME_ANSWERS:
            return None
        if request == 0x81 and key in self._audio_values:
            return self._audio_values[key]
        if recipient == 2:  # an endpoint's sampling rate
            return (48000).to_bytes(3, "little")
        if value >> 8 == MUTE_CONTROL:
            return bytes(1)
        return struct.pack("<h", VOLUME_ANSWERS[request])

    def _speaker_volume(self):
        """0…255 from the volume and mute Windows set on the speaker."""
        def value(control):
            for (recipient, index, selector), data in self._audio_values.items():
                if recipient == 1 and index >> 8 == SPEAKER_UNIT and selector >> 8 == control:
                    return data
            return b""
        if any(value(MUTE_CONTROL)[:1]):
            return 0
        raw = value(VOLUME_CONTROL)
        decibels = struct.unpack("<h", raw[:2])[0] / 256 if len(raw) >= 2 else 0
        if decibels <= -60:
            return 0
        return max(0, min(255, round(255 * math.pow(10, min(0.0, decibels) / 20))))
