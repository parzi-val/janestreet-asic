"""Compile named, event-driven protocols to Resident register writes."""

from __future__ import annotations


from dataclasses import dataclass
from enum import Enum

from ..uart_program import CHECK_START, rule_word, sram_action, sram_addr


class CompileError(ValueError):
    """A protocol cannot be encoded by the selected Resident lane."""


class Event(Enum):
    RISE = 1
    FALL = 2
    TIMEOUT = 3
    SECONDARY_RISE = 0
    SECONDARY_FALL = 4


class Drive(Enum):
    KEEP = 0
    RELEASE = 1
    LOW = 2
    HIGH = 3


class Shift(Enum):
    CAPTURE = 1
    EMIT = 2
    CAPTURE_AND_EMIT = 3


@dataclass(frozen=True)
class Rule:
    source: str
    event: Event
    target: str
    drive: Drive = Drive.KEEP
    timer: int | None = None  # None keeps the timer, zero disarms it.
    shift: Shift | None = None
    sample: tuple[int, str] | None = None  # (expected secondary level, mismatch state)
    sram: bool = False
    check_start: bool = False  # Framed RX rejects a high primary input at this timeout.


@dataclass(frozen=True)
class Serial:
    data_pin: int
    select_pin: int
    active_high: bool = False
    preload: bool = False
    lsb_first: bool = False
    framing: str | None = None  # "rx" or "tx"
    responses: bytes | None = None
    feedback: bool = False
    seed: int = 0
    tx: bytes = b""


@dataclass(frozen=True)
class Protocol:
    lane: int
    input_pin: int
    output_pin: int
    initial: str
    rules: tuple[Rule, ...]
    open_drain: bool = False
    secondary_pin: int | None = None
    divider: int = 1
    initial_timer: int = 0
    serial: Serial | None = None


@dataclass(frozen=True)
class Placement:
    rule: Rule
    register: int | None
    sram_keys: tuple[int, ...]


@dataclass(frozen=True)
class Program:
    lane: int
    writes: tuple[tuple[int, int], ...]
    states: tuple[str, ...]
    placements: tuple[Placement, ...]
    implicit_sram_rules: int
    response_words: int

    @property
    def start(self):
        return self.lane << 4, 1

    @property
    def stop(self):
        return self.lane << 4, 2

    def hex_writes(self):
        """Return the existing Resident test bench's address/value format."""
        return "".join(f"{address:02x} {value:08x}\n" for address, value in self.writes)


def _check_range(label, value, low, high):
    if type(value) is not int or not low <= value <= high:
        raise CompileError(f"{label} must be an integer from {low} to {high}")


def _serial_config(serial):
    _check_range("serial data pin", serial.data_pin, 0, 7)
    _check_range("serial select pin", serial.select_pin, 0, 7)
    _check_range("serial seed", serial.seed, 0, 255)
    if serial.framing not in (None, "rx", "tx"):
        raise CompileError("serial framing must be rx, tx, or None")
    if not isinstance(serial.tx, bytes) or len(serial.tx) > 4:
        raise CompileError("TX preload requires up to four bytes")
    if serial.framing == "rx" and serial.tx:
        raise CompileError("framed receive cannot preload TX bytes")
    if serial.responses is not None:
        if not isinstance(serial.responses, bytes) or len(serial.responses) != 256:
            raise CompileError("response table requires exactly 256 bytes")
        if serial.framing or serial.lsb_first or serial.tx:
            raise CompileError("response tables require unframed MSB-first operation and own TX data")
    elif serial.feedback or serial.seed:
        raise CompileError("feedback and seed require a response table")
    return (
        1 | (serial.data_pin << 1) | (serial.select_pin << 4)
        | (serial.active_high << 7) | (serial.preload << 8) | (serial.lsb_first << 9)
        | ((serial.framing == "rx") << 10) | ((serial.framing == "tx") << 11)
        | ((serial.responses is not None) << 12) | (serial.feedback << 13)
        | (serial.seed << 16)
    )


def _rule_action(rule, states, protocol, label):
    if not isinstance(rule.drive, Drive):
        raise CompileError(f"{label} requires a Drive value")
    if rule.timer is not None:
        _check_range(f"{label} timer", rule.timer, 0, 255)
        if protocol.secondary_pin is not None:
            raise CompileError(f"{label} cannot set a timer in paired-input mode")
    if rule.shift is not None:
        if not isinstance(rule.shift, Shift) or not protocol.serial:
            raise CompileError(f"{label} requires a Shift value and serial configuration")
        if rule.sram:
            raise CompileError(f"{label} uses serial shift and must be resident")
    if rule.drive != Drive.KEEP and protocol.serial:
        raise CompileError(f"{label} cannot drive GPIO under serial output control")
    if rule.drive == Drive.HIGH and protocol.open_drain:
        raise CompileError(f"{label} cannot drive high in open-drain mode. Use Drive.RELEASE.")
    operation = rule.shift.value if rule.shift else rule.drive.value
    if rule.check_start:
        if not (rule.sram and rule.event == Event.TIMEOUT and
                protocol.serial and protocol.serial.framing == "rx"):
            raise CompileError(f"{label} can check start only on a framed RX SRAM timeout")
        operation = CHECK_START
    word = sram_action(rule.timer is None, rule.timer or 0, operation, states[rule.target])
    if rule.sample is not None:
        if protocol.secondary_pin is None:
            raise CompileError(f"{label} requires a secondary pin to sample a level")
        expected, mismatch = rule.sample
        _check_range(f"{label} expected secondary level", expected, 0, 1)
        word |= (1 << 14) | (expected << 13) | (states[mismatch] << 8)
    return word


def _sram_writes(actions):
    previous = -2
    for key, value in sorted(actions.items()):
        if key != previous + 1:
            yield 0x20, key
        yield 0x21, value
        previous = key


def compile_protocol(protocol: Protocol) -> Program:
    """Assign state IDs, place explicit rules, and initialize every possible miss."""
    _check_range("lane", protocol.lane, 0, 1)
    base = protocol.lane << 4
    first_pin = protocol.lane * 4
    _check_range("input pin", protocol.input_pin, 0, 7)
    _check_range(f"lane {protocol.lane} output pin", protocol.output_pin, first_pin, first_pin + 3)
    _check_range("timer divider", protocol.divider, 1, 65536)
    _check_range("initial timer", protocol.initial_timer, 0, 255)
    paired = protocol.secondary_pin is not None
    if paired:
        _check_range("secondary pin", protocol.secondary_pin, 0, 7)
        if protocol.secondary_pin == protocol.input_pin:
            raise CompileError("paired inputs require distinct primary and secondary pins")
        if protocol.initial_timer or protocol.serial:
            raise CompileError("paired inputs require a disarmed timer and no serial configuration")
    if protocol.open_drain and protocol.serial:
        raise CompileError("serial output does not support open drain")
    serial_word = _serial_config(protocol.serial) if protocol.serial else 0
    responses = protocol.serial.responses if protocol.serial else None
    if responses is not None and any(rule.sram for rule in protocol.rules):
        raise CompileError("response table owns this lane's SRAM. All event rules must be resident.")

    names = [protocol.initial]
    for rule in protocol.rules:
        if rule.source != "*":
            names.append(rule.source)
        names.append(rule.target)
        if rule.sample is not None:
            names.append(rule.sample[1])
    if any(not isinstance(name, str) or not name or name == "*" for name in names):
        raise CompileError("state names must be nonempty strings. '*' is reserved for source wildcards.")
    states = {name: index for index, name in enumerate(dict.fromkeys(names))}
    if len(states) > 32:
        raise CompileError(f"protocol needs {len(states)} states. Resident has 32 per lane.")

    event_codes = {Event.RISE: 1, Event.FALL: 2}
    if paired:
        event_codes.update({Event.SECONDARY_RISE: 0, Event.SECONDARY_FALL: 3})
    else:
        event_codes[Event.TIMEOUT] = 3

    # Exact rules always precede wildcard rules in hardware, regardless of declaration order.
    resident = {}
    cold = {}
    for rule in sorted(protocol.rules, key=lambda candidate: candidate.source == "*"):
        label = f"{rule.source} on {rule.event.name}" if isinstance(rule.event, Event) else rule.source
        if rule.event not in event_codes:
            raise CompileError(f"{label} uses an event unavailable with this input configuration")
        key = rule.source, rule.event
        if key in resident or key in cold:
            raise CompileError(f"duplicate rule for {label}")
        if rule.source == "*" and rule.sram:
            raise CompileError(f"{label} is a wildcard and must be resident")
        action = _rule_action(rule, states, protocol, label)
        (cold if rule.sram else resident)[key] = rule, action

    if len(resident) > 8:
        overflow = ", ".join(f"{name}/{event.name}" for name, event in list(resident)[8:])
        raise CompileError(
            f"protocol needs {len(resident)} resident rules, but only 8 fit. "
            f"Overflow: {overflow}. Mark suitable non-shift exact rules sram=True."
        )

    writes = [
        (base + 2, protocol.input_pin | ((protocol.output_pin - first_pin) << 3)
         | (protocol.open_drain << 10) | (paired << 11) | ((protocol.secondary_pin or 0) << 12)),
        (base + 3, ((protocol.divider - 1) << 8) | protocol.initial_timer),
        (base + 5, serial_word),
    ]
    placements = []
    for index, ((source, event), (rule, action)) in enumerate(resident.items()):
        register = base + 8 + index
        mask = 0x60 if source == "*" else 0x7F
        word = rule_word(rule.shift is not None, action >> 15, (action >> 7) & 255,
                         (action >> 5) & 3, action & 31, 1, mask, event_codes[event],
                         states.get(source, 0))
        writes.append((register, word))
        placements.append(Placement(rule, register, ()))
    writes.extend((base + 8 + index, 0) for index in range(len(resident), 8))

    actions = {}
    for (source, event), (rule, action) in cold.items():
        if ("*", event) in resident:
            raise CompileError(f"{source} on {event.name} in SRAM is shadowed by a resident wildcard")
        key = sram_addr(protocol.lane, event_codes[event], states[source])
        actions[key] = action
        placements.append(Placement(rule, None, (key,)))
    explicit_cold = len(actions)

    if responses is None:
        for source, state in states.items():
            for event, code in event_codes.items():
                if (source, event) not in resident and ("*", event) not in resident:
                    actions.setdefault(sram_addr(protocol.lane, code, state), sram_action(1, 0, 0, state))
        writes.extend(_sram_writes(actions))
    else:
        events = [Event.RISE, Event.FALL]
        if protocol.initial_timer or any(rule.timer for rule in protocol.rules):
            events.append(Event.TIMEOUT)
        for source in states:
            for event in events:
                if (source, event) not in resident and ("*", event) not in resident:
                    raise CompileError(f"{source} on {event.name} needs a resident rule in response mode")
        writes.extend(_sram_writes({
            (protocol.lane << 7) + index // 2: responses[index] | (responses[index + 1] << 8)
            for index in range(0, 256, 2)
        }))
    if protocol.serial:
        writes.extend((base + 6, byte) for byte in protocol.serial.tx)
    return Program(protocol.lane, tuple(writes), tuple(states), tuple(placements),
                   len(actions) - explicit_cold, 128 if responses is not None else 0)
