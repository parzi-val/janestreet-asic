#!/usr/bin/env python3
"""Emit host register writes for 8N1 UART receive on GPIO 0, 115200 baud at 60 MHz.

prescaler=4 (×5 clocks/tick = 83.33 ns): bit period = 104 ticks, centering = 0.5× = 52 ticks.
8 resident rules cover the data-bit timeout+capture for states 2–9.
SRAM covers start-bit detection, centering, and stop-bit dismiss.
"""

import argparse
import sys

CLOCK_HZ = 60_000_000
PRESCALER = 4           # ×5 clocks per tick
TICK_NS = (PRESCALER + 1) * 1e9 / CLOCK_HZ  # 83.33 ns
BAUD = 115_200
BIT_TICKS = round(CLOCK_HZ / BAUD / (PRESCALER + 1))   # 104
START_TICKS = round(BIT_TICKS * 0.5)                    # 52 — center in START, then 1× for bit0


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
CAPTURE, EMIT = 1, 2


def host_writes(baud=BAUD, clock_hz=CLOCK_HZ):
    prescaler = 4
    bit_ticks = round(clock_hz / baud / (prescaler + 1))
    start_ticks = round(bit_ticks * 0.5)
    writes = []

    # Lane 0: input=GPIO0 (RX), output=GPIO0 (unused for pure receive)
    writes.append((0x02, 0x00_00))                              # input_pin=0, output_pin=0
    writes.append((0x03, (prescaler << 8) | 0))                # prescaler, initial_timer=0
    # rule_serial: lsb_first=1, preload=0, qualify_high=1, qualify_pin=7, data_pin=0, enabled=1
    # {lsb_first[9], preload[8], qualify_high[7], qualify_pin[6:4], data_pin[3:1], enabled[0]}
    serial_cfg = (1 << 9) | (0 << 8) | (1 << 7) | (7 << 4) | (0 << 1) | 1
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

    # SRAM: timeout, state 1 → start first data bit, state 2, no capture
    writes.append((0x20, sram_addr(0, TIMEOUT, 1)))
    writes.append((0x21, sram_action(0, bit_ticks, 0, 2)))

    # SRAM: timeout, state 10 → stop bit done, return idle, disarm timer
    writes.append((0x20, sram_addr(0, TIMEOUT, 10)))
    writes.append((0x21, sram_action(0, 0, 0, 0)))

    # SRAM no-ops: edge events during timer-active states must NOT reset the timer.
    # gpio[0] transitions on bit boundaries; without an entry the cold miss returns
    # action=0 (timer_continue=0, timer_reload=0, state=0) which kills the frame.
    # State 1 (centering): only a RISE is possible (bit0=1 raises gpio before timeout)
    writes.append((0x20, sram_addr(0, RISE, 1)))
    writes.append((0x21, sram_action(1, 0, 0, 1)))
    # States 2–9 (data bits): consecutive bit transitions produce RISE or FALL edges
    for s in range(2, 10):
        writes.append((0x20, sram_addr(0, RISE, s)))
        writes.append((0x21, sram_action(1, 0, 0, s)))
        writes.append((0x20, sram_addr(0, FALL, s)))
        writes.append((0x21, sram_action(1, 0, 0, s)))
    # State 10 (stop bit window): bit7→stop RISE possible if bit7=0
    writes.append((0x20, sram_addr(0, RISE, 10)))
    writes.append((0x21, sram_action(1, 0, 0, 10)))

    return writes


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baud", type=int, default=BAUD)
    parser.add_argument("--clock-hz", type=int, default=CLOCK_HZ)
    args = parser.parse_args()
    print(f"# BIT_TICKS={round(args.clock_hz/args.baud/(PRESCALER+1))} "
          f"START_TICKS={round(args.clock_hz/args.baud/(PRESCALER+1)*0.5)} "
          f"PRESCALER={PRESCALER}")
    for address, value in host_writes(args.baud, args.clock_hz):
        print(f"{address:02x} {value:08x}")
