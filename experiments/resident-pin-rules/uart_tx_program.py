#!/usr/bin/env python3
"""Emit host register writes for 8N1 UART transmit on lane 1.

Drive GPIO7 high while the lane runs. GPIO4 idles high and transmits queued
bytes. Start through register 0x10 and enqueue subsequent bytes at 0x16.
"""

import argparse

from uart_program import BAUD, CLOCK_HZ, TIMEOUT, rule_word, timing


def host_writes(data=b"", baud=BAUD, clock_hz=CLOCK_HZ):
    if len(data) > 4:
        raise ValueError("preload at most four bytes into the TX FIFO")
    prescaler, bit_ticks, _ = timing(baud, clock_hz)
    # Observe qualifier GPIO7, drive GPIO4, and arm the periodic timeout.
    writes = [(0x12, 7), (0x13, (prescaler << 8) | bit_ticks),
              (0x15, (1 << 11) | (1 << 9) | (1 << 7) | (7 << 4) | 1)]
    writes.append((0x18, rule_word(0, 0, bit_ticks, 0, 0, 1, 0x7F, TIMEOUT, 0)))
    writes.extend((register, 0) for register in range(0x19, 0x20))
    writes.extend((0x16, byte) for byte in data)
    return writes


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baud", type=int, default=BAUD)
    parser.add_argument("--clock-hz", type=int, default=CLOCK_HZ)
    parser.add_argument("--data", default="55aa", help="one to four hex-encoded bytes")
    args = parser.parse_args()
    try:
        writes = host_writes(bytes.fromhex(args.data), args.baud, args.clock_hz)
    except ValueError as error:
        parser.error(str(error))
    print(f"# UART TX at {args.baud} baud")
    for address, value in writes:
        print(f"{address:02x} {value:08x}")
