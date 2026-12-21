#!/usr/bin/env python3
"""Program a 7-bit I²C read target on lane 0.

GPIO0 is SCL and GPIO1 is open-drain SDA. START and STOP rearm address
matching. Each acknowledged byte returns the configured data.
"""

import argparse

STOP, RISE, FALL, START = range(4)
KEEP, RELEASE, LOW = range(3)
IDLE = 0
FIRST_ADDRESS = 1
ADDRESS_ACK_LOW, ADDRESS_ACK_HIGH = 9, 10
FIRST_DATA = 11
CONTROLLER_ACK_LOW, CONTROLLER_ACK_HIGH = 19, 20


def action(next_state, drive=KEEP, *, expected=None, mismatch=IDLE):
    word = drive << 5 | next_state
    if expected is not None:
        word |= (1 << 14) | (expected << 13) | (mismatch << 8)
    return word


def host_writes(data_byte=0x28, address=0x42):
    if not 0x08 <= address <= 0x77:
        raise ValueError("target address must be a non-reserved 7-bit address")
    if not 0 <= data_byte <= 0xFF:
        raise ValueError("read value must be one byte")

    # Enable paired inputs and open-drain output. SCL is the primary input
    # and SDA is both the secondary input and the selected output.
    writes = [(0x02, (1 << 12) | (1 << 11) | (1 << 10) | (1 << 3)),
              (0x03, 0), (0x05, 0)]

    # START and STOP match every state. Keeping them resident avoids SRAM
    # arbitration for restarts, even after another address or a rejected write.
    resident = [(START, 0, 0x60, action(FIRST_ADDRESS, RELEASE)),
                (STOP, 0, 0x60, action(IDLE, RELEASE))]
    cold = {(event, state): action(state) for event in (RISE, FALL)
            for state in range(CONTROLLER_ACK_HIGH + 1)}

    frame_address = (address << 1) | 1
    for index in range(8):
        state = FIRST_ADDRESS + index
        bit = (frame_address >> (7 - index)) & 1
        cold[RISE, state] = action(state + 1, expected=bit)

    cold[FALL, ADDRESS_ACK_LOW] = action(ADDRESS_ACK_HIGH, LOW)
    cold[RISE, ADDRESS_ACK_HIGH] = action(FIRST_DATA)
    for index in range(8):
        state = FIRST_DATA + index
        bit = (data_byte >> (7 - index)) & 1
        drive = action(state, RELEASE if bit else LOW)
        cold[RISE, state] = action(state + 1)
        if len(resident) < 8:
            resident.append((FALL, state, 0x7F, drive))
        else:
            cold[FALL, state] = drive

    cold[FALL, CONTROLLER_ACK_LOW] = action(CONTROLLER_ACK_HIGH, RELEASE)
    cold[RISE, CONTROLLER_ACK_HIGH] = action(FIRST_DATA, expected=0)

    for slot, (event, state, mask, word) in enumerate(resident):
        writes.append((0x08 + slot, (word << 15) | (1 << 14) | (mask << 7) | (event << 5) | state))
    for (event, state), word in sorted(cold.items()):
        writes.extend(((0x20, (event << 5) | state), (0x21, word)))
    return writes


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data-byte", type=lambda x: int(x, 0), default=0x28)
    parser.add_argument("--address", type=lambda x: int(x, 0), default=0x42)
    args = parser.parse_args()
    try:
        writes = host_writes(args.data_byte, args.address)
    except ValueError as error:
        parser.error(str(error))
    print(f"# I2C target 0x{args.address:02x}, read value 0x{args.data_byte:02x}")
    for register, value in writes:
        print(f"{register:02x} {value:08x}")
