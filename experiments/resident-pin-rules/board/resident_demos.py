"""Board-side setup, SPI service, and FIFO timing for the generated demos."""

from machine import Pin

from resident_data import I2C_UART_CONFIG, SPI_CONFIG, SPI_RX, SPI_TX
from resident_frames import fifo_exchange, read, stream_operations, write


def prepare_spi(host):
    """Call after the peer is connected and holding mode-0 idle."""
    host.load(SPI_CONFIG)
    host.exchange(tuple(write(0x06, byte, 8) for byte in SPI_TX[:4]))
    host.exchange((write(0x00, 1),))


def stream_spi(host, timeout_ms=10_000, exchange=False):
    """Arm before the peer starts its 32-byte transfer. Verify every RX byte."""
    plan = host.prepare(stream_operations(SPI_TX, exchange))
    host.watch_mode0_spi(len(SPI_TX))
    print("SPI armed. Start the peer transfer.")
    received, _ = host.transfer(plan, timeout_ms)
    fifo, events = host.exchange((read(0x06), read(0x04), write(0x00, 2)))
    if bytes(received) != SPI_RX or fifo != 0 or events != 16 * len(SPI_TX):
        raise RuntimeError("SPI receive or FIFO check failed: fifo=0x%x, edges=%d" %
                           (fifo, events))
    print("Resident SPI PASS: 32 receive bytes, 512 edges, empty FIFOs, no FIFO faults")


def time_fifo_refill(host, exchange=False):
    """Time four genuine RX pops plus TX pushes after the peer's four-byte burst."""
    before = host.read(0x06)
    if before != 0x20:
        raise RuntimeError("expected four RX bytes, empty TX FIFO and no faults")
    if exchange:
        pairs = tuple(fifo_exchange(byte) for byte in SPI_TX[4:8])
    else:
        pairs = tuple(operation for byte in SPI_TX[4:8]
                      for operation in (read(0x07, 8), write(0x06, byte, 8)))
    received, elapsed = host.transfer(host.prepare(pairs))
    after = host.read(0x06)
    if bytes(received) != SPI_RX[:4] or after != 4:
        raise RuntimeError("unexpected data or FIFO status after refill")
    print("Four RX-pop/TX-push pairs: %d us total, %.3f us/pair" % (elapsed, elapsed / 4))
    return elapsed


def time_frames(host, pairs=128):
    """Compare link overhead on a stopped lane's scratch register."""
    if pairs < 1:
        raise ValueError("run at least one pair")
    for width in (8, 32):
        value = 0xC9 if width == 8 else 0x3456C9
        operations = (write(0x13, value, width), read(0x13, width)) * pairs
        plan = host.prepare(operations)
        result, elapsed = host.transfer(plan)
        if result != (value,) * pairs:
            raise RuntimeError("link loopback failed at %d bits" % width)
        print("%d-bit link: %d pairs, %d us, %.3f us/pair" %
              (width, pairs, elapsed, elapsed / pairs))


def start_i2c_uart(host):
    """Call once the peer is armed. Lane 0 listens while lane 1 sends four bytes."""
    if not Pin(25, Pin.IN).value() or not Pin(26, Pin.IN).value():
        raise RuntimeError("idle I2C requires both lines high")
    Pin(29, Pin.IN)
    Pin(32, Pin.OUT, value=1)
    host.load(I2C_UART_CONFIG)
    host.exchange((write(0x00, 1), write(0x10, 1)))


def finish_i2c_uart(host):
    i2c, uart = host.exchange((read(0x01), read(0x16),
                               write(0x00, 2), write(0x10, 2)))
    Pin(32, Pin.IN)
    if (i2c, uart) != (1, 0):
        raise RuntimeError("unexpected I2C/UART status: %r" % ((i2c, uart),))
