"""Optional MicroPython Pico fixture wired to the Resident protocol pins."""

from machine import I2C, Pin, SPI, UART, freq
from time import sleep_us, ticks_diff, ticks_ms

from resident_data import I2C_ADDRESS, I2C_DATA, SPI_RX, SPI_TX, UART_DATA


def spi_peer(baud=5_000_000):
    freq(120_000_000)
    select = Pin(5, Pin.OUT, value=1)
    spi = SPI(0, baudrate=baud, polarity=0, phase=0, sck=Pin(2),
              mosi=Pin(3), miso=Pin(4))
    print(spi)
    return spi, select


def exchange_spi(peer, count=32):
    if count not in (4, 32):
        raise ValueError("choose four bytes for timing or 32 for streaming")
    spi, select = peer
    tx = SPI_RX[:count]
    rx = bytearray(count)
    select.value(0)
    try:
        sleep_us(2)
        spi.write_readinto(tx, rx)
    finally:
        select.value(1)
    if bytes(rx) != SPI_TX[:count]:
        raise RuntimeError("SPI peer received %s, expected %s" % (rx.hex(), SPI_TX[:count].hex()))
    print("SPI peer PASS: %d bytes" % count)


def i2c_uart_peer(i2c_hz=100_000, timeout_ms=10_000):
    rx = Pin(1, Pin.IN, Pin.PULL_UP)
    uart = UART(0, 115_200, rx=rx, tx=Pin(0), timeout=100, timeout_char=10)
    i2c = I2C(1, scl=Pin(7), sda=Pin(6), freq=i2c_hz)
    print(i2c, "armed. Start Resident I2C + UART.")
    start = ticks_ms()
    while rx.value():
        if ticks_diff(ticks_ms(), start) >= timeout_ms:
            raise RuntimeError("no UART start bit")
    data = i2c.readfrom(I2C_ADDRESS, len(I2C_DATA))
    frames = uart.read(len(UART_DATA))
    if data != I2C_DATA or frames != UART_DATA:
        raise RuntimeError("expected a7a7 and 4200a5ff, got %r and %r" % (data, frames))
    print("I2C and UART peer PASS: %s and %s" % (data.hex(), frames.hex()))
