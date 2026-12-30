"""Ready-to-load examples written using named Resident protocol rules."""

from ..uart_program import timing
from . import CompileError, Drive, Event, Protocol, Rule, Serial, Shift, compile_protocol


def spi_target(mode=0, lane=0, *, lsb_first=False, responses=None, feedback=False, seed=0):
    """An SPI target using its lane's four GPIOs in SCK, MISO, MOSI, CS order."""
    if type(mode) is not int or mode not in range(4):
        raise CompileError("SPI mode must be 0, 1, 2, or 3")
    cpol, cpha = divmod(mode, 2)
    capture, emit = (Event.FALL, Event.RISE) if cpol ^ cpha else (Event.RISE, Event.FALL)
    clock = lane * 4
    return compile_protocol(Protocol(
        lane, clock, clock + 1, "transfer",
        (Rule("transfer", capture, "transfer", shift=Shift.CAPTURE),
         Rule("transfer", emit, "transfer", shift=Shift.EMIT)),
        serial=Serial(clock + 2, clock + 3, preload=not cpha, lsb_first=lsb_first,
                      responses=responses, feedback=feedback, seed=seed),
    ))


def uart_rx(baud=115_200, clock_hz=60_000_000, *, lane=0, rx=0, qualifier=7):
    """8N1 UART receive. Hold the qualifier pin high."""
    divider, bit_ticks, center = timing(baud, clock_hz)
    bits = [f"data_{index}" for index in range(8)]
    captures = tuple(
        Rule(source, Event.TIMEOUT, target, timer=bit_ticks, shift=Shift.CAPTURE)
        for source, target in zip(bits, bits[1:] + ["stop"])
    )
    return compile_protocol(Protocol(
        lane, rx, lane * 4, "idle",
        (Rule("idle", Event.FALL, "start", timer=center, sram=True),
         Rule("start", Event.TIMEOUT, "data_0", timer=bit_ticks, sram=True, check_start=True),
         *captures,
         Rule("stop", Event.TIMEOUT, "idle", timer=0, sram=True)),
        divider=divider + 1, serial=Serial(rx, qualifier, True, lsb_first=True, framing="rx"),
    ))


def uart_tx(data=b"", baud=115_200, clock_hz=60_000_000, *, lane=1, output=4, qualifier=7):
    """8N1 UART transmit. Hold the qualifier high and preload up to four bytes."""
    divider, bit_ticks, _ = timing(baud, clock_hz)
    return compile_protocol(Protocol(
        lane, qualifier, output, "transmit",
        (Rule("transmit", Event.TIMEOUT, "transmit", timer=bit_ticks),),
        divider=divider + 1, initial_timer=bit_ticks,
        serial=Serial(qualifier, qualifier, True, lsb_first=True, framing="tx", tx=data),
    ))


def onewire_presence(*, lane=0, dq=0):
    """Recognize a standard-speed 1-Wire reset at 60 MHz and pulse open-drain DQ."""
    return compile_protocol(Protocol(
        lane, dq, dq, "idle",
        (Rule("idle", Event.FALL, "reset_low", timer=112),
         Rule("reset_low", Event.RISE, "idle", timer=0, sram=True),
         Rule("reset_low", Event.TIMEOUT, "wait_release", timer=0, sram=True),
         Rule("wait_release", Event.RISE, "presence_delay", timer=5),
         Rule("presence_delay", Event.TIMEOUT, "presence", Drive.LOW, timer=28),
         Rule("presence", Event.TIMEOUT, "idle", Drive.RELEASE, timer=0),
         Rule("presence", Event.FALL, "presence"),
         Rule("idle", Event.RISE, "idle")),
        open_drain=True, divider=256,
    ))


def i2c_read_target(address=0x42, data=0x28, *, lane=0, scl=0, sda=1):
    """I²C target that acknowledges read requests and repeats one configured byte."""
    if type(address) is not int or not 0x08 <= address <= 0x77:
        raise CompileError("I²C address must be a non-reserved 7-bit address (0x08–0x77)")
    if type(data) is not int or not 0 <= data <= 255:
        raise CompileError("I²C response must be one byte")

    address_bits = [f"address_{index}" for index in range(8)]
    data_bits = [f"data_{index}" for index in range(8)]
    rules = [
        Rule("*", Event.SECONDARY_FALL, "address_0", Drive.RELEASE),
        Rule("*", Event.SECONDARY_RISE, "idle", Drive.RELEASE),
        Rule("address_ack_low", Event.FALL, "address_ack_high", Drive.LOW, sram=True),
        Rule("address_ack_high", Event.RISE, "data_0", sram=True),
        Rule("controller_ack_low", Event.FALL, "controller_ack_high", Drive.RELEASE, sram=True),
        Rule("controller_ack_high", Event.RISE, "data_0", sample=(0, "idle"), sram=True),
    ]
    for index, (source, target) in enumerate(zip(address_bits, address_bits[1:] + ["address_ack_low"])):
        expected = ((address << 1) | 1) >> (7 - index) & 1
        rules.append(Rule(source, Event.RISE, target, sample=(expected, "idle"), sram=True))
    for index, (source, target) in enumerate(zip(data_bits, data_bits[1:] + ["controller_ack_low"])):
        drive = Drive.RELEASE if data >> (7 - index) & 1 else Drive.LOW
        rules.append(Rule(source, Event.FALL, source, drive, sram=index >= 6))
        rules.append(Rule(source, Event.RISE, target, sram=True))
    return compile_protocol(Protocol(lane, scl, sda, "idle", tuple(rules),
                                     open_drain=True, secondary_pin=sda))
