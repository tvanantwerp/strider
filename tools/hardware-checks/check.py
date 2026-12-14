"""One-off Bluetooth checks for the KingSmith WalkingPad MC11 treadmill.

Run with:
    uv run --with bleak python -I tools/hardware-checks/check.py <subcommand> <seconds>

Subcommands:
    watch SECONDS          Listen only.
    take-control SECONDS   Send 00, then 02 with the belt's current speed, then listen.
    pause SECONDS          Send 00, 08 02, then listen.
    resume SECONDS         Send 00, 07, then listen.
    info                   List services and read what the treadmill says about itself. Writes nothing.
    selftest               Check the decoder against a known packet. No Bluetooth.

This script never sends stop (08 01). Every write waits for the treadmill's reply.
"""

import argparse
import asyncio
import struct
import sys
from datetime import datetime

DEVICE_NAME = "KS-AP-MC11"

TREADMILL_DATA = "00002acd-0000-1000-8000-00805f9b34fb"
MACHINE_STATUS = "00002ada-0000-1000-8000-00805f9b34fb"
TRAINING_STATUS = "00002ad3-0000-1000-8000-00805f9b34fb"
CONTROL_POINT = "00002ad9-0000-1000-8000-00805f9b34fb"

EXAMPLE_PACKET = "84249001a01e003402000000941bcd2d00"

RESULT_NAMES = {
    1: "success",
    2: "not supported",
    3: "invalid parameter",
    4: "operation failed",
    5: "control not permitted",
}


def stamp() -> str:
    """Current time, for the start of every output line."""
    return datetime.now().strftime("%H:%M:%S.%f")[:-3]


def log(text: str) -> None:
    """Print one timestamped line right away."""
    print(f"{stamp()}  {text}", flush=True)


def decode_treadmill_data(data: bytes) -> dict:
    """Decode a Treadmill Data packet by walking its flags in order.

    Bit 0 being clear means speed is present. Fields we don't need are
    skipped by their size so later fields line up. Bit 13 is KingSmith's
    own 3-byte step count.
    """
    flags = struct.unpack_from("<H", data, 0)[0]
    pos = 2
    out = {"flags": flags}

    def take(size: int) -> int:
        nonlocal pos
        value = int.from_bytes(data[pos:pos + size], "little")
        pos += size
        return value

    if not flags & (1 << 0):
        out["speed_kmh"] = take(2) / 100
    if flags & (1 << 1):
        take(2)  # average speed
    if flags & (1 << 2):
        out["distance_m"] = take(3)
    if flags & (1 << 3):
        take(4)  # inclination and ramp angle
    if flags & (1 << 4):
        take(4)  # elevation gain
    if flags & (1 << 5):
        take(1)  # instantaneous pace
    if flags & (1 << 6):
        take(1)  # average pace
    if flags & (1 << 7):
        out["kcal"] = take(2)
        take(2)  # per hour
        take(1)  # per minute
    if flags & (1 << 8):
        out["heart_rate"] = take(1)
    if flags & (1 << 9):
        take(1)  # metabolic equivalent
    if flags & (1 << 10):
        out["elapsed_s"] = take(2)
    if flags & (1 << 11):
        take(2)  # remaining time
    if flags & (1 << 12):
        take(4)  # force on belt and power output
    if flags & (1 << 13):
        out["steps"] = take(3)
    return out


def format_treadmill_data(fields: dict) -> str:
    """Turn decoded Treadmill Data into one readable line."""
    names = [
        ("speed_kmh", "speed={:.2f} km/h"),
        ("distance_m", "distance={} m"),
        ("kcal", "kcal={}"),
        ("heart_rate", "hr={}"),
        ("elapsed_s", "elapsed={} s"),
        ("steps", "steps={}"),
    ]
    parts = [fmt.format(fields[key]) for key, fmt in names if key in fields]
    return "DATA     " + "  ".join(parts) + f"  (flags=0x{fields['flags']:04x})"


def decode_control_reply(data: bytes) -> str:
    """Describe a Control Point reply, which looks like 80 <opcode> <result>."""
    if len(data) >= 3 and data[0] == 0x80:
        result = RESULT_NAMES.get(data[2], f"unknown result {data[2]}")
        return f"CONTROL  reply to opcode {data[1]:02x}: {result}  [{data.hex()}]"
    return f"CONTROL  unexpected reply [{data.hex()}]"


def check_speed(speed_kmh: float):
    """Decide whether a reported speed is safe to send back as a 02 command.

    Returns (speed in 0.01 km/h units, "") or (None, reason).
    """
    if speed_kmh <= 0:
        return None, "belt not moving, not sending 02"
    units = round(speed_kmh * 100)
    if abs(speed_kmh * 100 - units) > 0.01 or units % 10 != 0:
        return None, f"speed {speed_kmh} km/h is not a multiple of 0.1 km/h, not sending 02"
    if not 100 <= units <= 1200:
        return None, f"speed {speed_kmh} km/h is outside 1.0 to 12.0 km/h, not sending 02"
    return units, ""


def reply_result(data: bytes, opcode: int):
    """Return the result byte if data is a Control Point reply to opcode, else None."""
    if len(data) >= 3 and data[0] == 0x80 and data[1] == opcode:
        return data[2]
    return None


async def wait_for_reply(queue: asyncio.Queue, opcode: int, timeout: float = 5):
    """Wait for the reply to opcode, throwing away replies to other commands.

    Returns the result byte, or None if no matching reply arrives in time.
    """
    loop = asyncio.get_running_loop()
    deadline = loop.time() + timeout
    while True:
        remaining = deadline - loop.time()
        if remaining <= 0:
            return None
        try:
            data = await asyncio.wait_for(queue.get(), timeout=remaining)
        except asyncio.TimeoutError:
            return None
        result = reply_result(data, opcode)
        if result is not None:
            return result
        log(f"CONTROL  ignoring reply for a different command [{data.hex()}]")


def selftest() -> int:
    """Check the decoder against the known example packet."""
    got = decode_treadmill_data(bytes.fromhex(EXAMPLE_PACKET))
    want = {
        "speed_kmh": 4.0,
        "distance_m": 7840,
        "kcal": 564,
        "elapsed_s": 7060,
        "steps": 11725,
    }
    for key, value in want.items():
        assert got[key] == value, f"{key}: got {got.get(key)}, wanted {value}"
    print(format_treadmill_data(got))

    assert check_speed(0.0) == (None, "belt not moving, not sending 02")
    assert check_speed(4.0) == (400, "")
    assert check_speed(2.5)[0] == 250
    assert check_speed(1.0)[0] == 100 and check_speed(12.0)[0] == 1200
    assert check_speed(0.9)[0] is None and check_speed(12.1)[0] is None
    assert check_speed(4.05)[0] is None  # not a multiple of 0.1 km/h

    assert reply_result(bytes([0x80, 0x00, 0x01]), 0x00) == 1
    assert reply_result(bytes([0x80, 0x00, 0x05]), 0x00) == 5
    assert reply_result(bytes([0x80, 0x02, 0x01]), 0x00) is None  # other opcode
    assert reply_result(bytes([0x00, 0x00, 0x01]), 0x00) is None  # not a reply
    assert reply_result(bytes([0x80, 0x00]), 0x00) is None  # too short

    asyncio.run(_selftest_reply_matching())
    print("selftest passed")
    return 0


async def _selftest_reply_matching() -> None:
    """Check that stale replies for other commands are thrown away."""
    queue: asyncio.Queue = asyncio.Queue()
    queue.put_nowait(bytes([0x80, 0x00, 0x01]))  # late reply to an earlier 00
    queue.put_nowait(bytes([0x80, 0x02, 0x01]))
    assert await wait_for_reply(queue, 0x02, timeout=1) == 1
    assert await wait_for_reply(queue, 0x02, timeout=0.1) is None  # nothing left


class Session:
    """A connection to the treadmill that logs everything it hears."""

    def __init__(self, client):
        self.client = client
        self.speed_kmh = None
        self.first_speed = asyncio.Event()
        self.control_replies: asyncio.Queue = asyncio.Queue()

    def on_data(self, _char, data: bytearray) -> None:
        """Handle a Treadmill Data notification."""
        try:
            fields = decode_treadmill_data(bytes(data))
        except Exception as error:
            log(f"DATA     could not decode [{bytes(data).hex()}]: {error}")
            return
        if "speed_kmh" in fields:
            self.speed_kmh = fields["speed_kmh"]
            self.first_speed.set()
        log(format_treadmill_data(fields))

    def on_machine_status(self, _char, data: bytearray) -> None:
        """Handle a Machine Status notification."""
        log(f"STATUS   machine status [{bytes(data).hex()}]")

    def on_training_status(self, _char, data: bytearray) -> None:
        """Handle a Training Status notification."""
        log(f"STATUS   training status [{bytes(data).hex()}]")

    def on_control(self, _char, data: bytearray) -> None:
        """Handle a Control Point indication."""
        log(decode_control_reply(bytes(data)))
        self.control_replies.put_nowait(bytes(data))

    async def subscribe_all(self) -> None:
        """Start listening to all four characteristics."""
        await self.client.start_notify(CONTROL_POINT, self.on_control)
        await self.client.start_notify(TREADMILL_DATA, self.on_data)
        await self.client.start_notify(MACHINE_STATUS, self.on_machine_status)
        await self.client.start_notify(TRAINING_STATUS, self.on_training_status)

    async def write(self, payload: bytes) -> bool:
        """Write a command with response. Return True only if the reply says success."""
        log(f"WRITE    {payload.hex()}")
        await self.client.write_gatt_char(CONTROL_POINT, payload, response=True)
        result = await wait_for_reply(self.control_replies, payload[0])
        if result is None:
            log(f"CONTROL  no reply to {payload[0]:02x} within 5 seconds")
            return False
        return result == 1


SUPPORTED_SPEED_RANGE = "00002ad4-0000-1000-8000-00805f9b34fb"
FITNESS_MACHINE_FEATURE = "00002acc-0000-1000-8000-00805f9b34fb"

MACHINE_FEATURE_NAMES = [
    "average speed", "cadence", "total distance", "inclination", "elevation gain", "pace",
    "step count", "resistance level", "stride count", "expended energy", "heart rate",
    "metabolic equivalent", "elapsed time", "remaining time", "power", "force on belt",
    "user data retention",
]
TARGET_SETTING_NAMES = [
    "speed", "inclination", "resistance", "power", "heart rate", "expended energy",
    "step number", "stride number", "distance", "training time", "time in two heart rate zones",
    "time in three heart rate zones", "time in five heart rate zones", "indoor bike simulation",
    "wheel circumference", "spin down", "cadence",
]


def decode_speed_range(data: bytes) -> str:
    """Decode Supported Speed Range: minimum, maximum and step, each 2 bytes in 0.01 km/h."""
    low, high, step = struct.unpack("<HHH", data[:6])
    return f"{low / 100:.2f} to {high / 100:.2f} km/h in steps of {step / 100:.2f} km/h"


def decode_features(data: bytes) -> str:
    """Decode Fitness Machine Feature: what the machine reports, then what targets it accepts."""
    machine, targets = struct.unpack("<II", data[:8])
    reports = [name for bit, name in enumerate(MACHINE_FEATURE_NAMES) if machine >> bit & 1]
    accepts = [name for bit, name in enumerate(TARGET_SETTING_NAMES) if targets >> bit & 1]
    return (
        f"reports: {', '.join(reports) or 'nothing listed'}\n"
        f"         accepts targets for: {', '.join(accepts) or 'nothing listed'}"
    )


async def report_info(client) -> None:
    """List every service and characteristic, and read every readable one. Writes nothing."""
    for service in client.services:
        log(f"SERVICE  {service.uuid} {service.description}")
        for char in service.characteristics:
            line = f"  CHAR   {char.uuid} {char.description} [{', '.join(char.properties)}]"
            if "read" in char.properties:
                try:
                    data = bytes(await client.read_gatt_char(char))
                    line += f" = {data.hex()}"
                    if char.uuid == SUPPORTED_SPEED_RANGE:
                        line += f"\n         {decode_speed_range(data)}"
                    elif char.uuid == FITNESS_MACHINE_FEATURE:
                        line += f"\n         {decode_features(data)}"
                    elif data and all(32 <= b < 127 for b in data):
                        line += f" ({data.decode()})"
                except Exception as error:
                    line += f" (could not read: {error})"
            log(line)


async def run(command: str, seconds: float) -> int:
    """Connect to the treadmill, send the commands for this subcommand, then listen."""
    from bleak import BleakClient, BleakScanner

    log(f"scanning for {DEVICE_NAME} ...")
    device = await BleakScanner.find_device_by_name(DEVICE_NAME, timeout=15)
    if device is None:
        log(f"could not find {DEVICE_NAME}. Is it on and not connected to another device?")
        return 1

    async with BleakClient(device) as client:
        log(f"connected to {device.name}")
        if command == "info":
            await report_info(client)
            log("disconnected")
            return 0
        session = Session(client)
        await session.subscribe_all()

        steps = []
        if command == "take-control":
            try:
                await asyncio.wait_for(session.first_speed.wait(), timeout=10)
            except asyncio.TimeoutError:
                log("no speed reading arrived within 10 seconds, so not sending 02. Nothing was written.")
                return 1
            units, reason = check_speed(session.speed_kmh)
            if units is None:
                log(f"{reason}. Nothing was written.")
                return 1
            steps = [bytes([0x00]), bytes([0x02]) + struct.pack("<H", units)]
        elif command == "pause":
            steps = [bytes([0x00]), bytes([0x08, 0x02])]
        elif command == "resume":
            steps = [bytes([0x00]), bytes([0x07])]

        for payload in steps:
            if not await session.write(payload):
                log(f"command {payload.hex()} did not succeed, so stopping without sending anything further")
                return 1

        log(f"listening for {seconds:g} seconds")
        await asyncio.sleep(seconds)
    log("disconnected")
    return 0


def main() -> int:
    """Read the command line and run the chosen subcommand."""
    parser = argparse.ArgumentParser(description="Hardware checks for the WalkingPad MC11.")
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("selftest", help="check the decoder offline")
    sub.add_parser("info", help="list services and read what the treadmill says about itself; writes nothing")
    for name, text in [
        ("watch", "listen only"),
        ("take-control", "send 00, then 02 with the current speed, then listen"),
        ("pause", "send 00, 08 02, then listen"),
        ("resume", "send 00, 07, then listen"),
    ]:
        p = sub.add_parser(name, help=text)
        p.add_argument("seconds", type=float, help="how long to listen")
    args = parser.parse_args()

    if args.command == "selftest":
        return selftest()
    return asyncio.run(run(args.command, getattr(args, "seconds", 0)))


if __name__ == "__main__":
    sys.exit(main())
