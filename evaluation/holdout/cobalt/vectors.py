"""External waveform and GPIO6 drive expectations for the blind trial."""

PULLUP = 1 << 6
ATT = 1 << 0
CLOCK = 1 << 1
COMMAND = 1 << 2
PS_IDLE = PULLUP | ATT | CLOCK | COMMAND
RELEASED = 2
LOW = 0


def _joybus_request(mhz, request):
    for bit in range(7, -1, -1):
        low_us = 1 if request >> bit & 1 else 3
        yield (low_us * mhz, 0, RELEASED)
        yield ((4 - low_us) * mhz, PULLUP, RELEASED)
    # Host stop cell is 1 us low and 2 us high.
    yield (mhz, 0, RELEASED)
    yield (2 * mhz, PULLUP, RELEASED)


def _joybus_exchange(mhz, request, reply):
    yield from _joybus_request(mhz, request)
    if reply is None:
        # Check frequently enough to see even a one-microsecond pulse.
        for _ in range(320):
            yield (mhz // 2, PULLUP, RELEASED)
        return

    # First reply cell starts five microseconds after the stop falling edge.
    # Sample each low and released segment away from transition jitter.
    half = mhz // 2
    yield (2 * mhz - half, PULLUP, RELEASED)
    yield (mhz, PULLUP, LOW)
    for byte in reply:
        for bit in range(7, -1, -1):
            low_us = 1 if byte >> bit & 1 else 3
            for sample_index in range(1, 4):
                expected = LOW if sample_index < low_us else RELEASED
                yield (mhz, PULLUP, expected)
            yield (mhz, PULLUP, LOW)
    # Stop pulse has distinct 2 us low and 2 us release timing.
    for expected in (LOW, RELEASED, RELEASED):
        yield (mhz, PULLUP, expected)
    yield (20 * mhz, PULLUP, RELEASED)


def _ps_exchange(mhz, request, reply):
    yield (8 * mhz, PS_IDLE & ~ATT, RELEASED)
    assert len(request) == len(reply)
    for sent, received in zip(request, reply):
        for bit in range(8):
            levels = PULLUP | (COMMAND if sent >> bit & 1 else 0)
            expected = RELEASED if received >> bit & 1 else LOW
            # The falling edge presents the next DAT and CMD bits.
            # DAT has settled by the rising edge two microseconds later.
            yield (2 * mhz, levels, expected)
            yield (2 * mhz, levels | CLOCK, -1)
        yield (8 * mhz, PS_IDLE & ~ATT, -1)
    yield (20 * mhz, PS_IDLE, RELEASED)


def cases(mhz):
    """Yield (assembly basename, test name, idle byte, waveform rows)."""
    if mhz not in (30, 60):
        raise ValueError("supported clock rates are 30 and 60 MHz")

    joy_identity = (0x05, 0x00, 0x02)
    joy_inputs = (0x80, 0x20, 0x12, 0xE8)
    for test, request, reply in (
        ("identify", 0x00, joy_identity),
        ("poll", 0x01, joy_inputs),
        ("reset_identify", 0xFF, joy_identity),
    ):
        yield ("joybus_n64", test, PULLUP, list(_joybus_exchange(mhz, request, reply)))
    joy_recovery = [
        *_joybus_exchange(mhz, 0x7F, None),
        *_joybus_exchange(mhz, 0x01, joy_inputs),
    ]
    yield ("joybus_n64", "unknown_then_poll", PULLUP, joy_recovery)

    normal_reply = (0xFF, 0x41, 0x5A, 0xFF, 0x7F)
    poll_command = (0x01, 0x42, 0, 0, 0)
    yield (
        "playstation_pad",
        "poll",
        PS_IDLE,
        list(_ps_exchange(mhz, poll_command, normal_reply)),
    )

    enter = list(_ps_exchange(mhz, (0x01, 0x43, 0, 1, 0), normal_reply))
    for test, opcode, reply in (
        ("model", 0x45, (0xFF, 0xF3, 0x5A, 1, 2, 0, 2, 1, 0)),
        ("parameters", 0x47, (0xFF, 0xF3, 0x5A, 0, 0, 2, 0, 1, 0)),
    ):
        query = (0x01, opcode, 0, 0, 0, 0, 0, 0, 0)
        yield ("playstation_pad", test, PS_IDLE, [*enter, *_ps_exchange(mhz, query, reply)])

    rejected = list(_ps_exchange(mhz, (0x81, 0x42, 0, 0, 0), (0xFF,) * 5))
    poll = list(_ps_exchange(mhz, poll_command, normal_reply))
    yield ("playstation_pad", "wrong_address_then_poll", PS_IDLE, [*rejected, *poll])
