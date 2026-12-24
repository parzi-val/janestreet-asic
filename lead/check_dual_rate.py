"""Filter host FIFO reads using a training byte, byte spacing and CRC-8/MAXIM."""
from pathlib import Path
import sys


def crc8(data):
    result = 0
    for value in data:
        result ^= value
        for _ in range(8):
            result = (result >> 1) ^ (0x8c if result & 1 else 0)
    return result


def reports(lines, hz):
    frames = [[], []]
    last = [0, 0]
    expected = None
    for line in lines:
        if not line.startswith("RX "):
            continue
        cycle, lane, value = map(int, line.split()[1:])
        frame = frames[lane]
        interval = (cycle - last[lane]) * 1e6 / hz
        last[lane] = cycle
        if abs(interval - (88, 44)[lane]) > 12:
            frame.clear()
        if not frame and value != 0x55:
            continue
        frame.append(value)
        if len(frame) != 4:
            continue
        _, seq, payload, checksum = frame
        frame.clear()
        if crc8((seq, payload)) != checksum:
            yield "crc", seq
            continue
        gap = 0 if expected is None else (seq - expected) % 256
        if gap >= 128:
            yield "old", seq
            continue
        if gap:
            yield "gap", expected, gap
        expected = (seq + 1) % 256
        yield "accepted", (125000, 250000)[lane], seq, payload


if __name__ == "__main__":
    result = list(reports(Path(sys.argv[1]).read_text().splitlines(), int(sys.argv[2])))
    if result != [("accepted", 125000, 254, 161), ("crc", 255), ("gap", 255, 2),
                  ("accepted", 250000, 1, 146), ("old", 1)]:
        raise SystemExit(f"Unexpected reports {result}")
    print("PASS dual-rate host decoder", result)
