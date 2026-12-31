"""Pin-level vectors for the ADB keyboard and Mega Drive D0 lane."""

RELEASED = 2
LOW = 0
PULLUP = 1 << 6


def _bits(word, width):
    for shift in range(width - 1, -1, -1):
        yield (word >> shift) & 1


def _adb_request(mhz, command, shift_pressed=False, stop_us=70):
    shift_level = int(not shift_pressed)
    high = PULLUP | shift_level
    rows = [
        (800 * mhz, shift_level, RELEASED),
        (65 * mhz, high, RELEASED),
    ]
    for bit in _bits(command, 8):
        low_us = 35 if bit else 65
        rows.extend([
            (low_us * mhz, shift_level, RELEASED),
            ((100 - low_us) * mhz, high, RELEASED),
        ])
    rows.append((stop_us * mhz, shift_level, RELEASED))
    return high, rows


def _adb_response(mhz, high, word):
    rows = [(155 * mhz, high, RELEASED)]
    # First sample is 10 us into the start cell. The 40 us sample of
    # each cell distinguishes a one (28 us low) from a zero (52 us low).
    for index, bit in enumerate((1, *_bits(word, 16))):
        rows.extend([
            ((15 if index == 0 else 10) * mhz, high, LOW),
            (30 * mhz, high, RELEASED if bit else LOW),
            (25 * mhz, high, RELEASED),
            (15 * mhz, high, RELEASED),
        ])
    rows.extend([
        (10 * mhz, high, LOW),
        (35 * mhz, high, LOW),
        (25 * mhz, high, RELEASED),
        (20 * mhz, high, RELEASED),
    ])
    return rows


def _adb_cases(mhz):
    for test, command, shift_pressed, word in (
        ("talk_identity", 0x2F, False, 0x4201),
        ("talk_shift_state", 0x2E, True, 0xFBFF),
    ):
        high, rows = _adb_request(mhz, command, shift_pressed)
        rows.extend(_adb_response(mhz, high, word))
        yield "adb_keyboard", test, high, rows

    for test, command, stop_us in (
        ("foreign_address", 0x3F, 70),
        ("short_stop", 0x2F, 35),
    ):
        high, rows = _adb_request(mhz, command, stop_us=stop_us)
        # Check the turnaround and the entire time a valid reply would occupy.
        rows.extend([(10 * mhz, high, RELEASED)] * 165)
        yield "adb_keyboard", test, high, rows


def _sega_level(th, up_pressed=False, z_pressed=False):
    return PULLUP | th | (int(not up_pressed) << 1) | (int(not z_pressed) << 2)


def _sega_cases(mhz):
    idle = _sega_level(1)
    yield "sega_six_d0", "ordinary_up", idle, [
        (4 * mhz, _sega_level(0, up_pressed=True), LOW),
        (4 * mhz, _sega_level(1, up_pressed=True), LOW),
        (4 * mhz, _sega_level(0), RELEASED),
        (4 * mhz, _sega_level(1), RELEASED),
    ]

    idle = _sega_level(1, z_pressed=True)
    full_acquisition = [
        (4 * mhz, _sega_level(th, z_pressed=True), expected)
        for th, expected in (
            (1, RELEASED), (0, RELEASED), (1, RELEASED), (0, RELEASED),
            (1, RELEASED), (0, LOW), (1, LOW), (0, RELEASED), (1, RELEASED),
        )
    ]
    yield "sega_six_d0", "extended_z", idle, full_acquisition
    yield "sega_six_d0", "extended_z_released", _sega_level(1), [
        (4 * mhz, _sega_level(th), LOW if index == 5 else RELEASED)
        for index, th in enumerate((1, 0, 1, 0, 1, 0, 1, 0, 1))
    ]

    # Interrupt after four edges. A prompt fifth edge would select ID;
    # after the timeout the same falling edge selects ordinary Up.
    rows = full_acquisition[1:5]
    rows.append((1510 * mhz, idle, RELEASED))
    rows.extend(full_acquisition[1:])
    yield "sega_six_d0", "gap_restarts_acquisition", idle, rows


def cases(mhz):
    """Yield name, test, idle levels, and GPIO6 observations."""
    if mhz not in (30, 60):
        raise ValueError("Only 30 and 60 MHz are supported")
    yield from _adb_cases(mhz)
    yield from _sega_cases(mhz)
