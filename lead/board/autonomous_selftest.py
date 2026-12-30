"""Single-board RP2350B test of the Autonomous Link receiver on uio[0]."""

from array import array
from machine import Pin, freq, mem32
from time import ticks_diff, ticks_ms

import rp2

import autonomous_link as link

_GPIO = 25
_PIO_HZ = 2_000_000
_FDEBUG = 0x50300008
_TXSTALL = 1 << 26
_TX2 = 0x50300018
_DREQ_TX2 = 10


@rp2.asm_pio(out_init=rp2.PIO.OUT_HIGH, out_shiftdir=rp2.PIO.SHIFT_LEFT)
def _transmit():
    pull(block)
    out(y, 32)  # Number of runs minus one.
    label("run")
    pull(block)
    out(pins, 1)
    out(x, 31)
    label("hold")
    jmp(x_dec, "hold")
    jmp(y_dec, "run")
    push(block)
    label("done")
    jmp("done")


def _crc(sequence, payload):
    crc = 0
    for byte in (sequence, payload):
        crc ^= byte
        for _ in range(8):
            crc = (crc >> 1) ^ (0x8C if crc & 1 else 0)
    return crc


def _test_words():
    # Adjacent OUT PINS instructions are separated by the counter plus five cycles.
    # Two cycles per microsecond leave enough cycles for a 250 kbaud bit.
    runs = []

    def hold(level, us):
        cycles = us * (_PIO_HZ // 1_000_000)
        if runs and runs[-1][0] == level:
            old_level, previous_cycles = runs[-1]
            runs[-1] = (old_level, previous_cycles + cycles)
        else:
            runs.append((level, cycles))

    hold(1, 20)
    for sequence, payload, bit_us, corrupt in (
        (0xFE, 0xA1, 8, 0), (0xFF, 0x55, 8, 1),
        (0x01, 0x92, 4, 0), (0x01, 0xAF, 4, 0),
    ):
        hold(0, 180)
        hold(1, bit_us * 2)
        for byte in (0x55, sequence, payload, _crc(sequence, payload) ^ corrupt):
            hold(0, bit_us)
            for bit in range(8):
                hold((byte >> bit) & 1, bit_us)
            hold(1, bit_us * 2)
    hold(1, 950)
    words = array("I", [len(runs) - 1])
    for level, cycles in runs:
        words.append((level << 31) | (cycles - 5))
    return words


def _send(sm, words, timeout_ms):
    dma = rp2.DMA()
    try:
        dma.config(read=words, write=_TX2, count=len(words),
                   ctrl=dma.pack_ctrl(size=2, inc_read=True, inc_write=False, treq_sel=_DREQ_TX2),
                   trigger=True)
        start = ticks_ms()
        while sm.tx_fifo() < 4:
            if ticks_diff(ticks_ms(), start) >= timeout_ms:
                raise RuntimeError("Autonomous Link transmit DMA did not prime")
        mem32[_FDEBUG] = _TXSTALL
        sm.active(1)
        while not sm.rx_fifo():
            if ticks_diff(ticks_ms(), start) >= timeout_ms:
                raise RuntimeError("Autonomous Link transmit timed out")
        sm.get()
        if mem32[_FDEBUG] & _TXSTALL:
            raise RuntimeError("Autonomous Link transmit FIFO stalled")
    finally:
        sm.active(0)
        dma.close()


def _check(reports, dropped, clock_hz):
    expected = (
        ("period_ticks", clock_hz // 125_000), ("packet", 0xFE, 0xA1),
        ("crc_error", 0x64), ("gap", 0xFF, 2),
        ("period_ticks", clock_hz // 250_000), ("packet", 0x01, 0x92),
        ("old_or_duplicate", 0x01), ("silence", 0x01),
    )
    if dropped or len(reports) != len(expected):
        raise RuntimeError("Unexpected Autonomous Link reports %r, dropped %d" % (reports, dropped))
    for (_, actual), wanted in zip(reports, expected):
        if wanted[0] == actual[0] == "period_ticks" and abs(actual[1] - wanted[1]) <= 2:
            continue
        if actual != wanted:
            raise RuntimeError("Autonomous Link reported %r, expected %r" % (actual, wanted))


def hybrid_config(images, clock_hz):
    words = images[clock_hz]
    if not 1 <= len(words) <= 256 or any(w < 0 or w > 65535 for w in words):
        raise ValueError("invalid Reactive program")
    return ((0x20, 1), (0x42, 0)) + tuple((0x43, word) for word in words)


def link_selftest(host, clock_hz=60_000_000, timeout_ms=1000, hybrid=False):
    """Exercise eight reports with a fresh host and no peripheral on uio[0]."""
    if freq() != 120_000_000 or not host.usable or host.watcher is not None:
        raise RuntimeError("use a fresh 120 MHz ResidentHost")
    mode = 1 if hybrid else 2
    if hybrid:
        from hybrid_data import IMAGES
        config = hybrid_config(IMAGES, clock_hz)
    else:
        config = link.setup(clock_hz=clock_hz, pin=0)
    words = _test_words()
    pin = Pin(_GPIO, Pin.IN, pull=None)
    try:
        host.load(((link.MODE, mode),))
        if host.read(link.MODE) != mode or host.read(link.STATUS) & 1:
            raise RuntimeError("DUT did not enter idle Autonomous Link mode")
        if hybrid:
            if host.read(1) & 1:
                raise RuntimeError("shifter busy")
            host.load(((0, 2), (link.CONTROL, 2)))
        # Start with both engines stopped and establish idle high
        # before starting the receiver so the break is the first transition.
        sm = rp2.StateMachine(6, _transmit, freq=_PIO_HZ, out_base=pin)
        try:
            host.load(config + ((link.CONTROL, 1),))
            if not host.read(link.STATUS) & 1:
                raise RuntimeError("receiver failed to start")
            _send(sm, words, timeout_ms)
            reports, dropped = link.stop(host, mode)
            if host.read(link.MODE) != 0:
                raise RuntimeError("receiver failed to relinquish SRAM")
            _check(reports, dropped, clock_hz)
        finally:
            pin.init(Pin.IN, pull=None)
            host.pio.remove_program(_transmit)
    except BaseException:
        if host.usable:
            host.close()
        raise
    print("Hybrid" if hybrid else "Autonomous Link", "PASS, eight reports, zero dropped")
    return reports, dropped
