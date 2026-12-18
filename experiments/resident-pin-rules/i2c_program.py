#!/usr/bin/env python3
"""Emit host register writes for a single-byte I²C target read on GPIO 0/1.

One lane (Lane 0) watches SCL (GPIO 0) and drives SDA (GPIO 1).
No timer needed — the protocol is entirely edge-driven.

State machine:
  0–7:  receive address byte (8 SCL rising edges advance state; falls are no-ops)
  8:    ACK slot — fall drives SDA low; rise advances state with SDA held low
  9–16: transmit data byte — fall drives SDA per data bit; rise advances state
  17:   master ACK/NAK — fall releases SDA; rise is terminal (state 18)

All 8 resident rule slots hold the data-byte fall handlers (states 9–16).
Everything else goes to SRAM.
"""

import argparse

FALL, RISE = 2, 1
LOW, RELEASE = 2, 1   # drive values: 2=LOW (oe=1,out=0), 1=RELEASE (oe=0)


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


def host_writes(data_byte=0x28):
    """Return (address, value) pairs that program an I²C target on Lane 0.

    data_byte: the byte the target will send on a read transaction (default 0x28 = 40 decimal).
    GPIO 0 = SCL (input), GPIO 1 = SDA (driven by this lane on output).
    """
    writes = []

    # Lane 0 config: initial_state=0, output_pin=1 (GPIO1=SDA), input_pin=0 (GPIO0=SCL)
    writes.append((0x02, (0 << 5) | (1 << 3) | 0))   # = 0x08
    writes.append((0x03, 0))                            # prescaler=0, initial_timer=0
    # serial_enabled=0 (no event gating or serial capture/emit needed)
    writes.append((0x05, 0))

    # Resident rules 0–7: data byte transmission on SCL falling edges (states 9–16)
    for slot, bit_idx in enumerate(range(7, -1, -1)):  # MSB first (bit 7 → bit 0)
        state = 9 + slot
        drive_op = LOW if not (data_byte >> bit_idx & 1) else RELEASE
        rule = rule_word(
            serial_flag=0, timer_continue=1, timer_reload=0,
            serial_op=drive_op, next_state=state,   # stay in same state on fall
            valid=1, mask=0x7F, event_code=FALL, state=state
        )
        writes.append((0x08 + slot, rule))

    # SRAM entries
    writes.append((0x20, 0))   # reset address pointer

    # Address byte: 8 rising edges advance state 0→1→…→8
    for s in range(8):
        writes.append((0x20, sram_addr(0, RISE, s)))
        writes.append((0x21, sram_action(1, 0, 0, s + 1)))

    # Address byte: 8 falling edges are no-ops (stay in current state)
    for s in range(8):
        writes.append((0x20, sram_addr(0, FALL, s)))
        writes.append((0x21, sram_action(1, 0, 0, s)))

    # ACK: fall in state 8 → drive SDA LOW, stay 8 (wait for SCL rise)
    writes.append((0x20, sram_addr(0, FALL, 8)))
    writes.append((0x21, sram_action(1, 0, LOW, 8)))

    # Hold ACK across the high phase. The next falling edge sets data bit 7.
    writes.append((0x20, sram_addr(0, RISE, 8)))
    writes.append((0x21, sram_action(1, 0, 0, 9)))

    # Data byte: 8 rising edges advance state 9→10→…→17 (master sampling)
    for s in range(9, 17):
        writes.append((0x20, sram_addr(0, RISE, s)))
        writes.append((0x21, sram_action(1, 0, 0, s + 1)))

    # Master ACK/NAK: fall in state 17 → release SDA (master drives), stay 17
    writes.append((0x20, sram_addr(0, FALL, 17)))
    writes.append((0x21, sram_action(1, 0, RELEASE, 17)))

    # Master ACK/NAK: rise in state 17 → terminal (state 18)
    writes.append((0x20, sram_addr(0, RISE, 17)))
    writes.append((0x21, sram_action(1, 0, 0, 18)))

    # The host rearms this one-shot program. Ignore STOP clocks in the meantime.
    for event in (FALL, RISE):
        writes.append((0x20, sram_addr(0, event, 18)))
        writes.append((0x21, sram_action(1, 0, 0, 18)))

    return writes


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data-byte", type=lambda x: int(x, 0), default=0x28,
                        help="byte the target transmits on read (default 0x28)")
    args = parser.parse_args()
    byte = args.data_byte & 0xFF
    bits = " ".join(str((byte >> i) & 1) for i in range(7, -1, -1))
    print(f"# I2C target data_byte=0x{byte:02X} MSB-first: {bits}")
    for address, value in host_writes(byte):
        print(f"{address:02x} {value:08x}")
