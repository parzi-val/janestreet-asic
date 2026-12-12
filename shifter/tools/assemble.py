#!/usr/bin/env python3
"""Assemble programs for the shifter supervisor."""

import argparse
from pathlib import Path


def integer(value, minimum, maximum):
    number = int(value, 0)
    if not minimum <= number <= maximum:
        raise ValueError(f"{value} is outside {minimum}..{maximum}")
    return number


def duration(token, clock_hz):
    if token == "spi":
        bit_rate = 5_000_000 if clock_hz >= 40_000_000 else 2_500_000
        edge_rate = 2 * bit_rate
        return (clock_hz + edge_rate - 1) // edge_rate
    if token.startswith("baud="):
        baud = integer(token[5:], 1, clock_hz)
        return (clock_hz + baud) // (2 * baud)
    if token.endswith("ns"):
        nanoseconds = int(token[:-2])
        return (nanoseconds * clock_hz + 999_999_999) // 1_000_000_000
    return int(token, 0)


def encode_format(words):
    link, *options = words
    operand = {"spi": 0, "i2c": 1, "uart": 2, "raw": 3}[link]
    width = 8
    flags = {"lsb": 1 << 4, "tx": 1 << 5, "rx": 1 << 6,
             "tail0": 1 << 10, "tail1": 3 << 10}
    seen_fields = set()
    for option in options:
        if option.startswith("bits="):
            field = "bits"
            width = integer(option[5:], 1, 8)
        elif option.startswith("mode="):
            if link != "spi":
                raise ValueError("mode is only valid for SPI")
            field = "mode"
            mode = integer(option[5:], 0, 3)
            operand |= ((mode >> 1) << 2) | ((mode & 1) << 3)
        else:
            field = "tail" if option.startswith("tail") else option
            if field == "tail" and link == "uart":
                raise ValueError("UART defines its own start and stop cells")
            operand |= flags[option]
        if field in seen_fields:
            raise ValueError(f"duplicate {field} option")
        seen_fields.add(field)
    if link == "uart" and "tx" in seen_fields and "rx" in seen_fields:
        raise ValueError("UART selects either transmit or receive")
    return operand | ((width - 1) << 7)


def encode_phases(options):
    flags = {"invert": 1, "launch-leading": 2, "sample-trailing": 4,
             "clock-feedback": 8, "prefix0": 16, "prefix1": 48,
             "qualify-prefix": 64, "check0": 128, "check1": 384,
             "branch-on-tail": 512, "data-od": 1024, "select": 2048}
    operand = 0
    seen_fields = set()
    for option in options:
        field = option[:-1] if option in {"prefix0", "prefix1", "check0", "check1"} else option
        if field in seen_fields:
            raise ValueError(f"duplicate {field} option")
        operand |= flags[option]
        seen_fields.add(field)
    return operand


def encode_route(options):
    pins = {}
    clock_od = False
    for option in options:
        if option == "clock-od" and not clock_od:
            clock_od = True
            continue
        field, pin = option.split("=")
        if field not in {"clock", "data", "sample"} or field in pins:
            raise ValueError(f"invalid or duplicate route field {field}")
        pins[field] = integer(pin, 0, 7)
    if "sample" not in pins:
        raise ValueError("route requires sample=<pin>")
    if "clock" in pins and "data" in pins and pins["clock"] == pins["data"]:
        raise ValueError("clock and data outputs require distinct pins")
    operand = pins["sample"]
    if "clock" in pins:
        operand |= (pins["clock"] << 3) | (1 << 9)
    if "data" in pins:
        operand |= (pins["data"] << 6) | (1 << 11)
    return operand | (int(clock_od) << 10)


def encode(mnemonic, arguments, labels, clock_hz):
    if mnemonic == "format":
        return 0x1000 | encode_format(arguments)
    if mnemonic == "phases":
        return 0xC000 | encode_phases(arguments)
    if mnemonic == "route":
        return 0xD000 | encode_route(arguments)
    if mnemonic in {"halt", "latch"}:
        if arguments:
            raise ValueError(f"{mnemonic} takes no arguments")
        return {"halt": 0x0000, "latch": 0xA000}[mnemonic]
    if mnemonic == "pins":
        if len(arguments) == 2 and arguments[1] == "halt":
            return 0x4008 | integer(arguments[0], 0, 7)
        (pins,) = arguments
        return 0x4000 | integer(pins, 0, 7)
    if mnemonic == "waitpin":
        pin, level = arguments
        return 0x6000 | integer(pin, 0, 7) | (integer(level, 0, 1) << 3)

    (argument,) = arguments
    if mnemonic in {"first", "second", "delay"}:
        ticks = duration(argument, clock_hz)
        prefix = {"first": 0x2000, "second": 0x3000, "delay": 0x5000}
        if not 1 <= ticks <= 4096:
            raise ValueError(f"duration rounds to {ticks} cycles, expected 1..4096")
        return prefix[mnemonic] | (ticks - 1)
    if mnemonic == "shift":
        return 0x7000 | (integer(argument, 1, 4096) - 1)
    if mnemonic == "shiftlatched":
        return 0xB000 | {"byte": 0, "shl0": 4, "shl1": 5,
                         "shr0": 6, "shr1": 7}[argument]
    if mnemonic in {"jump", "jnack"}:
        destination = labels[argument] if argument in labels else integer(argument, 0, 31)
        if destination > 31:
            raise ValueError("branch target exceeds word address 31")
        return (0x8000 if mnemonic == "jump" else 0x9000) | destination
    raise ValueError(f"unknown instruction {mnemonic}")


def assemble(source, clock_hz):
    labels = {}
    instructions = []
    for line_number, line in enumerate(source.splitlines(), 1):
        line = line.partition("#")[0].strip()
        label, separator, remainder = line.partition(":")
        if separator:
            label = label.strip()
            if not label.isidentifier() or label in labels:
                raise ValueError(f"line {line_number}: invalid or duplicate label {label}")
            labels[label] = len(instructions)
            line = remainder.strip()
        if line:
            instructions.append((line_number, line.split()))
    if not 1 <= len(instructions) <= 32:
        raise ValueError(f"expected 1..32 instructions, got {len(instructions)}")

    result = []
    for line_number, (mnemonic, *arguments) in instructions:
        try:
            result.append(encode(mnemonic, arguments, labels, clock_hz))
        except (KeyError, ValueError) as error:
            raise ValueError(f"line {line_number}: {error}") from error
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path)
    parser.add_argument("-o", "--output", required=True, type=Path)
    parser.add_argument("--clock-hz", type=int, default=60_000_000)
    args = parser.parse_args()
    if args.clock_hz < 1:
        parser.error("--clock-hz must be positive")
    try:
        words = assemble(args.input.read_text(), args.clock_hz)
        args.output.write_text("".join(f"{word:08x}\n" for word in words))
    except (OSError, ValueError) as error:
        parser.exit(1, f"{args.input}: {error}\n")


if __name__ == "__main__":
    main()
