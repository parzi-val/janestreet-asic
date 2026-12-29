#!/usr/bin/env python3
"""Emit host register writes for 8N1 UART receive on GPIO 0, 115200 baud at 60 MHz.

prescaler=4 (×5 clocks/tick = 83.33 ns): bit period = 104 ticks, centering = 0.5× = 52 ticks.
8 resident rules cover the data-bit timeout+capture for states 2–9.
SRAM handles the start edge, validates the start bit at its center, and rearms RX.
Framed receive samples the stop bit at the final timeout before queuing the byte.
"""

import argparse

CLOCK_HZ = 60_000_000
BAUD = 115_200


def rule_word(serial_flag, timer_continue, timer_reload, serial_op, next_state,
              valid, mask, event_code, state):
    action = ((timer_continue & 1) << 15) | ((timer_reload & 0xFF) << 7) | \
             ((serial_op & 3) << 5) | (next_state & 0x1F)
    return ((serial_flag & 1) << 31) | ((action & 0xFFFF) << 15) | \
           ((valid & 1) << 14) | ((mask & 0x7F) << 7) | \
           ((event_code & 3) << 5) | (state & 0x1F)


def sram_action(timer_continue, timer_reload, serial_op, next_state):
    return (((timer_continue & 1) << 15) | ((timer_reload & 0xFF) << 7) |
            ((serial_op & 3) << 5) | (next_state & 0x1F))


def sram_addr(lane, event_code, state):
    return ((lane & 1) << 7) | ((event_code & 3) << 5) | (state & 0x1F)


FALL, RISE, TIMEOUT = 2, 1, 3
CAPTURE = 1
CHECK_START = 2  # Framed RX SRAM timeout operation.


def timing(baud, clock_hz):
    if baud <= 0 or clock_hz <= 0:
        raise ValueError("baud and clock frequency must be positive")
    max_bit_rate = baud * 255
    divider = max(5, (clock_hz + max_bit_rate - 1) // max_bit_rate)
    bit_ticks = round(clock_hz / baud / divider)
    if divider > 65536 or bit_ticks < 4:
        raise ValueError("baud is outside the range of the prescaler and timer")
    return divider - 1, bit_ticks, round(bit_ticks * 0.5)


def host_writes(baud=BAUD, clock_hz=CLOCK_HZ):
    prescaler, bit_ticks, start_ticks = timing(baud, clock_hz)
    writes = []

    writes.append((0x02, 0))  # Lane 0, GPIO0 RX
    writes.append((0x03, prescaler << 8))  # initial timer disarmed
    # Framed RX, LSB first, active-high GPIO7 qualifier, sample GPIO0.
    serial_cfg = (1 << 10) | (1 << 9) | (1 << 7) | (7 << 4) | 1
    writes.append((0x05, serial_cfg))

    # Resident rules 0–7: timeout in states 2–9, serial capture, reload bit_ticks
    for i, state in enumerate(range(2, 10)):
        rule = rule_word(
            serial_flag=1, timer_continue=0, timer_reload=bit_ticks,
            serial_op=CAPTURE, next_state=state + 1,
            valid=1, mask=0x7F, event_code=TIMEOUT, state=state
        )
        writes.append((0x08 + i, rule))

    # SRAM address pointer
    writes.append((0x20, 0))

    # SRAM: falling edge, state 0 → center at 0.5× bit period (START center), state 1
    writes.append((0x20, sram_addr(0, FALL, 0)))
    writes.append((0x21, sram_action(0, start_ticks, 0, 1)))

    # SRAM: timeout, state 1 → check start is still low, then schedule the first data-bit center
    writes.append((0x20, sram_addr(0, TIMEOUT, 1)))
    writes.append((0x21, sram_action(0, bit_ticks, CHECK_START, 2)))

    # SRAM: timeout, state 10 → stop sampled by the serial unit, return idle
    writes.append((0x20, sram_addr(0, TIMEOUT, 10)))
    writes.append((0x21, sram_action(0, 0, 0, 0)))

    # A return to high after a framing error leaves the idle state alone.
    writes.append((0x20, sram_addr(0, RISE, 0)))
    writes.append((0x21, sram_action(1, 0, 0, 0)))

    return writes


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baud", type=int, default=BAUD)
    parser.add_argument("--clock-hz", type=int, default=CLOCK_HZ)
    args = parser.parse_args()
    try:
        prescaler, bit_ticks, start_ticks = timing(args.baud, args.clock_hz)
    except ValueError as error:
        parser.error(str(error))
    print(f"# BIT_TICKS={bit_ticks} START_TICKS={start_ticks} PRESCALER={prescaler}")
    for address, value in host_writes(args.baud, args.clock_hz):
        print(f"{address:02x} {value:08x}")
