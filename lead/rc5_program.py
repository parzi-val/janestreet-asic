"""RC-5 midpoint detector on GPIO6, plus a host decoder for timestamped status."""
from uart_program import rule_word, FALL, RISE, TIMEOUT


def host_writes(clock_hz):
    # 10 us ticks at 60 MHz. Hold the decoded bit across any boundary edge.
    rows = [
        (FALL, 0, 1, 130), (RISE, 0, 2, 130),
        (TIMEOUT, 1, 0, 0), (TIMEOUT, 2, 0, 0),
        (RISE, 1, 1, None), (FALL, 1, 1, None),
        (RISE, 2, 2, None), (FALL, 2, 2, None),
    ]
    yield from [(2, 6), (3, (clock_hz // 100000 - 1) << 8), (5, 0)]
    for i, (event, state, target, ticks) in enumerate(rows):
        yield 8+i, rule_word(0, ticks is None, ticks or 0, 0, target, 1, 127, event, state)
    yield 0, 1


def decode(samples):
    bits = value = previous = 0
    last = None
    malformed = False
    for us, status in samples:
        state = status >> 3
        if status & 7 != 1 or state > 2:
            raise ValueError("unexpected lane status")
        if bits and us - last >= 3700:
            yield value if bits == 14 and value >> 13 == 1 and not malformed else None
            bits = value = 0
            malformed = False
        if state and not previous:
            if bits and not 1500 <= us - last <= 2050:
                malformed = True
            value = (value << 1) | (state == 1)
            bits += 1
            last = us
        previous = state


if __name__ == "__main__":
    import sys
    if sys.argv[1].isdigit():
        for address, value in host_writes(int(sys.argv[1])):
            print(f"{address:02x} {value:08x}")
    else:
        with open(sys.argv[1]) as trace:
            samples = (tuple(map(int, s.split()[1:])) for s in trace if s.startswith("STATUS "))
            reports = list(decode(samples))
        expected = [0x36a9, 0x3ea9, None, 0x28d2]
        if reports != expected:
            raise SystemExit(f"unexpected reports {reports}")
        print("PASS host-assisted RC-5", reports)
