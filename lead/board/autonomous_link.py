"""RP2350 host helpers for the optional autonomous serial link image."""

MODE, CONTROL, STATUS, CONFIG, TIMEOUT = 0x38, 0x40, 0x41, 0x42, 0x43
EVENT, DROPPED, STAMP = 0x45, 0x46, 0x48


def setup(clock_hz=60000000, pin=6, polynomial=0x8c):
    """Return timing limits for 100–400 kbaud. No current baud is supplied."""
    if clock_hz not in (30000000, 60000000) or pin not in range(8):
        raise ValueError("expected 30 or 60 MHz and a GPIO number 0 through 7")
    if not 0 < polynomial <= 255:
        raise ValueError("expected a nonzero reflected CRC polynomial byte")
    minimum = clock_hz // 400000
    maximum = clock_hz // 100000
    config = (polynomial << 23) | (pin << 20) | (maximum << 10) | minimum
    us = clock_hz // 1000000
    return ((CONFIG, config), (TIMEOUT, (900 * us << 16) | (160 * us)))


def arm(host, **options):
    """Select the link on an idle chip. The receiver repurposes Resident SRAM."""
    writes = setup(**options)
    host.load(((MODE, 2),))
    if host.read(MODE) != 2 or host.read(STATUS) & 1:
        raise RuntimeError("stop active engines and release outputs before arming")
    host.load(writes + ((CONTROL, 1),))
    if not host.read(STATUS) & 1:
        raise RuntimeError("receiver failed to start")


def decode(word):
    tag, value = word >> 16, word & 0xffff
    if tag in (2, 3, 9):
        name = {2: "packet", 3: "gap", 9: "new_session_packet"}[tag]
        return name, value >> 8, value & 255
    names = {1: "period_ticks", 4: "crc_error", 5: "framing_error",
             6: "silence", 7: "old_or_duplicate"}
    if tag not in names:
        raise ValueError("empty or invalid event")
    return names[tag], value


def drain(host, limit=64, mode=2):
    """Return timestamped reports and the cumulative dropped-report count."""
    if mode not in (1, 2) or host.read(MODE) != mode:
        raise RuntimeError("select the autonomous receiver first")
    events = []
    for _ in range(limit):
        if not host.read(STATUS) & 2:
            break
        report = decode(host.read(EVENT))
        events.append((host.read(STAMP), report))
    return events, host.read(DROPPED)


def stop(host, mode=2):
    """Stop first, drain queued reports and return SRAM ownership to Resident."""
    if mode not in (1, 2) or host.read(MODE) != mode:
        raise RuntimeError("receiver mode is not selected")
    host.load(((CONTROL, 2),))
    reports = drain(host, mode=mode)
    host.load(((MODE, 0),))
    return reports


if __name__ == "__main__":
    import sys
    for address, value in setup(int(sys.argv[1])):
        print("%02x %08x" % (address, value))
