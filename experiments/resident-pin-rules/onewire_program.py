#!/usr/bin/env python3
"""Emit host register writes for 1-Wire DS18B20 reset+presence on GPIO 0.

prescaler=255 (×256 clocks/tick = 4.267 µs): covers all standard-speed timings.
  Reset threshold : 112 ticks (474–478 µs) while the master holds low.
  Presence delay  :   5 ticks (17–21 µs) after master releases.
  Presence pulse  :  28 ticks (120 µs) of open-drain low.

State machine:
  0  IDLE          : fall → timer 112, state 1
  1  RESET_LOW     : rise → SRAM (noise, state 0)   ; timeout → state 2
  2  RESET_WAIT    : rise → timer 5, state 3
  3  PRESENCE_WAIT : timeout → drive low, timer 28, state 4
  4  PRESENCE_PULSE: timeout → drive release, state 0
"""

CLOCK_HZ = 60_000_000
PRESCALER = 255           # ×256 clocks = 4.267 µs per tick

RESET_TICKS    = 112      # 478 µs — confirm reset while bus still low
DELAY_TICKS    =   5      # At least four full divider periods (17.07 µs).
PRESENCE_TICKS =  28      # 120 µs — presence pulse width

FALL, RISE, TIMEOUT = 2, 1, 3
LOW, RELEASE = 2, 1       # drive op codes (action[6:5])


def rule_word(serial_flag, timer_continue, timer_reload, drive_op, next_state,
              valid, mask, event_code, state):
    action = ((timer_continue & 1) << 15) | ((timer_reload & 0xFF) << 7) | \
             ((drive_op & 3) << 5) | (next_state & 0x1F)
    return ((serial_flag & 1) << 31) | ((action & 0xFFFF) << 15) | \
           ((valid & 1) << 14) | ((mask & 0x7F) << 7) | \
           ((event_code & 3) << 5) | (state & 0x1F)


def sram_action(timer_continue, timer_reload, drive_op, next_state):
    return (((timer_continue & 1) << 15) | ((timer_reload & 0xFF) << 7) |
            ((drive_op & 3) << 5) | (next_state & 0x1F))


def sram_addr(lane, event_code, state):
    return ((lane & 1) << 7) | ((event_code & 3) << 5) | (state & 0x1F)


def host_writes():
    writes = []
    # input_pin=0 (1-Wire bus), output_pin=0, prescaler=255, initial_timer=0
    writes.append((0x02, 0x00_00))
    writes.append((0x03, (PRESCALER << 8) | 0))
    writes.append((0x05, 0))  # serial mode off

    # Resident rules — handle both the timed actions and the bus feedback.
    # Rule 0: fall, state 0 → start reset timing (112 ticks), state 1
    writes.append((0x08, rule_word(0, 0, RESET_TICKS, 0, 1, 1, 0x7F, FALL, 0)))
    # Rule 1: rise, state 2 → start presence delay (4 ticks), state 3
    writes.append((0x09, rule_word(0, 0, DELAY_TICKS, 0, 3, 1, 0x7F, RISE, 2)))
    # Rule 2: timeout, state 3 → drive bus low, start presence pulse (28 ticks), state 4
    writes.append((0x0A, rule_word(0, 0, PRESENCE_TICKS, LOW, 4, 1, 0x7F, TIMEOUT, 3)))
    # Rule 3: timeout, state 4 → release bus, state 0 (done)
    writes.append((0x0B, rule_word(0, 0, 0, RELEASE, 0, 1, 0x7F, TIMEOUT, 4)))
    # Ignore the falling edge caused by our drive and the rise after release.
    writes.append((0x0C, rule_word(0, 1, 0, 0, 4, 1, 0x7F, FALL, 4)))
    writes.append((0x0D, rule_word(0, 1, 0, 0, 0, 1, 0x7F, RISE, 0)))
    writes.extend(((0x0E, 0), (0x0F, 0)))  # Clear rows left by the previous program.

    # SRAM: rise in state 1 → noise/too-short reset, back to idle
    writes.append((0x20, sram_addr(0, RISE, 1)))
    writes.append((0x21, sram_action(0, 0, 0, 0)))
    # SRAM: timeout in state 1 → confirmed reset (master still holding), wait for rise
    writes.append((0x20, sram_addr(0, TIMEOUT, 1)))
    writes.append((0x21, sram_action(0, 0, 0, 2)))

    return writes


if __name__ == "__main__":
    tick_us = (PRESCALER + 1) * 1e6 / CLOCK_HZ
    print(f"# PRESCALER={PRESCALER} tick={tick_us:.3f} µs  "
          f"reset_min={RESET_TICKS*tick_us:.0f} µs  "
          f"delay={(DELAY_TICKS-1)*tick_us:.0f}–{DELAY_TICKS*tick_us:.0f} µs  "
          f"presence={PRESENCE_TICKS*tick_us:.0f} µs")
    for address, value in host_writes():
        print(f"{address:02x} {value:08x}")
