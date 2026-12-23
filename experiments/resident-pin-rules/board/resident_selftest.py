"""Run one autonomous SPI CRC trial on a Tiny Tapeout RP2350B demo board."""

from array import array
from machine import Pin, freq, mem32
from time import ticks_diff, ticks_ms

import rp2

from resident_data import CRC_CONFIG
from resident_frames import read, write

# The host already owns PIO1. SM6 is its local state machine 2.
_FDEBUG = 0x50300008
_STALL_MASK = (1 << 26) | (1 << 2)
_TX2 = 0x50300018
_RX2 = 0x50300028


@rp2.asm_pio(out_init=rp2.PIO.OUT_LOW, set_init=rp2.PIO.OUT_HIGH,
             sideset_init=rp2.PIO.OUT_LOW, out_shiftdir=rp2.PIO.SHIFT_LEFT,
             in_shiftdir=rp2.PIO.SHIFT_LEFT, autopull=True, pull_thresh=8,
             autopush=True, push_thresh=8)
def _mode0():
    out(y, 32).side(0)  # Bit count minus one.
    set(pins, 0).side(0) [15]
    label("bit")
    out(pins, 1).side(0) [7]
    nop().side(1) [1]
    in_(pins, 1).side(1) [4]  # Allow two cycles for the GPIO synchronizer.
    jmp(y_dec, "bit").side(1)
    nop().side(0) [15]
    set(pins, 1).side(0)
    push(block).side(0)  # Completion marker follows the final CS transition.
    label("done")
    jmp("done").side(0)


def _expected(command):
    """Independent bit-at-a-time CRC, returning the value before each byte."""
    result = bytearray()
    crc = 0
    for data in command:
        result.append(crc)
        for shift in range(7, -1, -1):
            feedback = ((crc >> 7) ^ (data >> shift)) & 1
            crc = (crc << 1) & 255
            if feedback:
                crc ^= 7
    return result


def _clock_stream(sm, command, timeout_ms):
    tx_data = array("I", [len(command) * 8 - 1])
    for byte in command:
        tx_data.append(byte << 24)
    rx_data = array("I", bytes(4 * (len(command) + 1)))
    rx = tx = None
    try:
        rx = rp2.DMA()
        tx = rp2.DMA()
        rx.config(read=_RX2, write=rx_data, count=len(rx_data),
                  ctrl=rx.pack_ctrl(inc_read=False, inc_write=True, treq_sel=14), trigger=True)
        tx.config(read=tx_data, write=_TX2, count=len(tx_data),
                  ctrl=tx.pack_ctrl(inc_read=True, inc_write=False, treq_sel=10), trigger=True)
        start = ticks_ms()
        while sm.tx_fifo() < 4:
            if ticks_diff(ticks_ms(), start) >= timeout_ms:
                raise RuntimeError("SPI transmit DMA did not prime")
        mem32[_FDEBUG] = _STALL_MASK
        sm.active(1)
        while rx.active():
            if ticks_diff(ticks_ms(), start) >= timeout_ms:
                raise RuntimeError("SPI receive DMA timed out")
        if mem32[_FDEBUG] & _STALL_MASK:
            raise RuntimeError("SPI controller stalled during transfer")
    finally:
        sm.active(0)
        for channel in (tx, rx):
            if channel is not None:
                channel.close()
    return bytes(value & 255 for value in rx_data[:-1])


def crc_selftest(host, timeout_ms=1000):
    """Use a fresh host on a lookup-capable DUT with uio[0:3] free."""
    if freq() != 120_000_000 or not host.usable or host.watcher is not None:
        raise RuntimeError("use a fresh 120 MHz ResidentHost")
    command = b"123456789" + bytes(range(256)) + b"\x00"
    expected = _expected(command)
    if expected[9] != 0xF4:
        raise RuntimeError("CRC reference check failed")
    try:
        Pin(28, Pin.OUT, value=1)
        Pin(25, Pin.OUT, value=0)
        Pin(27, Pin.OUT, value=0)
        Pin(26, Pin.IN)
        host.load(CRC_CONFIG)
        if host.read(0x05) != 0x3135:
            raise RuntimeError("DUT did not enable mode-0 CRC lookup")
        host.exchange((write(0x00, 1),))
        sm = rp2.StateMachine(6, _mode0, freq=freq(), out_base=Pin(27), in_base=Pin(26),
                              set_base=Pin(28), sideset_base=Pin(25))
        try:
            received = _clock_stream(sm, command, timeout_ms)
        finally:
            sm.active(0)
            host.pio.remove_program(_mode0)
        status, edges = host.exchange((read(0x06), read(0x04), write(0x00, 2)))
        if status or edges != 16 * len(command):
            raise RuntimeError("unexpected FIFO status or edge count %r" % ((status, edges),))
        for index, (actual, wanted) in enumerate(zip(received, expected)):
            if actual != wanted:
                raise RuntimeError("byte %d received %02x expected %02x" % (index, actual, wanted))
        print("CRC PASS, 266 bytes, 4256 edges, check byte f4")
    except BaseException:
        if host.usable:
            host.close()
        raise
    finally:
        for number in (28, 25, 27):
            Pin(number, Pin.IN)
