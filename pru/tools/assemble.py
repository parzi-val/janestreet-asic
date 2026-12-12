#!/usr/bin/env python3
"""Assemble a PRU fixture into the candidate-core host image format."""

import argparse
from pathlib import Path
import re


DEPTH = 96
CONTROL = {"nop": 0, "halt": 1, "fault": 2}
ALU_TWO = {"mov": 0, "add": 1, "sub": 2, "and": 3, "or": 4, "xor": 5}
ALU_ONE = {"shl": 6, "shr": 7, "rol": 8, "ror": 9}
IMMEDIATE = {"ldi": 1, "andi": 3, "addi": 4, "ori": 10, "xori": 11}
MASK_IO = {"set": 0, "clr": 1, "flip": 2, "oe_on": 3, "oe_off": 4}
BIT_IO = {"putc": 5, "getc": 6}
REGISTER_IO = {"push": 8, "pop": 9, "in": 10, "out": 11, "oe": 12}
BRANCH = {"jmp": 0, "bz": 1, "bnz": 2, "bc": 3, "bnc": 4,
          "btxe": 5, "btx": 6, "brxf": 7}
LABEL = re.compile(r"[A-Za-z_][A-Za-z_0-9]*\Z")


def clock_constants(clock_hz):
    def ceil_cycles(nanoseconds):
        return (clock_hz * nanoseconds + 999_999_999) // 1_000_000_000

    uart_bit = (clock_hz + 57_600) // 115_200
    return {
        "UART_BIT": uart_bit,
        "UART_HALF": (uart_bit + 1) // 2,
        "I2_LOW": ceil_cycles(1300) - 3,
        "I2_HIGH": ceil_cycles(1200) - 6,
        "I2_HOLD": ceil_cycles(600),
        "I2_FREE": ceil_cycles(1300),
    }


def register(token):
    if not re.fullmatch(r"r[0-7]", token.lower()):
        raise ValueError(f"expected r0 through r7, got {token!r}")
    return int(token[1])


def number(token, symbols, low, high):
    match = re.fullmatch(r"(@?\w+|-\d+)([+-]\d+)?", token)
    if not match:
        raise ValueError(f"invalid value {token!r}")
    base, offset = match.groups()
    if base in symbols:
        value = symbols[base]
    else:
        try:
            value = int(base, 0)
        except ValueError:
            raise ValueError(f"unknown value {base!r}") from None
    value += int(offset or 0)
    if not low <= value <= high:
        raise ValueError(f"{token!r} is outside {low} through {high}")
    return value


def encode(op, args, symbols):
    def count(expected):
        if len(args) != expected:
            raise ValueError(f"{op} needs {expected} operand(s), got {len(args)}")

    if op in CONTROL:
        count(0)
        return CONTROL[op]
    if op in ALU_TWO:
        count(2)
        return 0x2000 | register(args[0]) << 9 | register(args[1]) << 6 | ALU_TWO[op]
    if op in ALU_ONE:
        count(1)
        return 0x2000 | register(args[0]) << 9 | ALU_ONE[op]
    if op in IMMEDIATE:
        count(2)
        immediate = number(args[1], symbols, -128 if op == "addi" else 0, 255)
        return IMMEDIATE[op] << 12 | register(args[0]) << 9 | (immediate & 255)
    if op in MASK_IO:
        count(1)
        return 0x5000 | MASK_IO[op] << 8 | number(args[0], symbols, 0, 255)
    if op in BIT_IO:
        count(1)
        return 0x5000 | BIT_IO[op] << 8 | number(args[0], symbols, 0, 7)
    if op in REGISTER_IO:
        count(1)
        return 0x5000 | REGISTER_IO[op] << 8 | register(args[0])
    if op in BRANCH:
        count(1)
        return 0x6000 | BRANCH[op] << 9 | number(args[0], symbols, 0, DEPTH - 1)
    if op == "wait":
        count(1)
        return 0x7000 | (number(args[0], symbols, 1, 4096) - 1)
    if op == "call":
        count(2)
        return 0x8000 | register(args[0]) << 9 | number(args[1], symbols, 0, DEPTH - 1)
    if op == "ret":
        count(1)
        return 0x9000 | register(args[0]) << 9
    raise ValueError(f"unknown instruction {op!r}")


def assemble(source, clock_hz):
    if clock_hz <= 0:
        raise ValueError("clock frequency must be positive")
    symbols = {f"@{name}": value for name, value in clock_constants(clock_hz).items()}
    instructions = []
    repeat = None
    for lineno, raw_line in enumerate(source.splitlines(), 1):
        line = re.split(r"[;#]", raw_line, maxsplit=1)[0].strip()
        if ":" in line:
            if repeat:
                raise ValueError(f"line {lineno}: labels are outside repeat blocks")
            label, line = (part.strip() for part in line.split(":", 1))
            if not LABEL.fullmatch(label) or label in symbols:
                raise ValueError(f"line {lineno}: invalid or duplicate label {label!r}")
            symbols[label] = len(instructions)
        if line:
            tokens = re.split(r"[\s,]+", line)
            if tokens[0] == ".repeat":
                if repeat or len(tokens) != 2:
                    raise ValueError(f"line {lineno}: expected .repeat COUNT outside a block")
                try:
                    count = number(tokens[1], symbols, 1, DEPTH)
                except ValueError as error:
                    raise ValueError(f"line {lineno}: {error}") from None
                repeat = (len(instructions), count)
            elif tokens[0] == ".endr":
                if not repeat or len(tokens) != 1:
                    raise ValueError(f"line {lineno}: expected .endr inside a repeat block")
                offset, count = repeat
                instructions.extend(instructions[offset:] * (count - 1))
                repeat = None
            else:
                instructions.append((lineno, tokens))
        if len(instructions) > DEPTH:
            raise ValueError(f"line {lineno}: program exceeds {DEPTH} words")
    if repeat:
        raise ValueError("missing .endr at end of program")
    if not instructions:
        raise ValueError("program is empty")
    words = []
    for lineno, tokens in instructions:
        try:
            words.append(encode(tokens[0].lower(), tokens[1:], symbols))
        except ValueError as error:
            raise ValueError(f"line {lineno}: {error}") from None
    return words


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("-o", "--output", type=Path, required=True)
    parser.add_argument("--clock-hz", type=int, default=60_000_000)
    args = parser.parse_args()
    try:
        words = assemble(args.source.read_text(), args.clock_hz)
        args.output.write_text("".join(f"{word:08x}\n" for word in words))
    except (OSError, ValueError) as error:
        parser.exit(1, f"{args.source}: {error}\n")


if __name__ == "__main__":
    main()
