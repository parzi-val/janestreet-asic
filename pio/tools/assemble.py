#!/usr/bin/env python3
"""Assemble the PIO lane's 32-bit instructions, one hex word per line."""

import argparse
import ast
from pathlib import Path
import operator
import re
import sys


OPS = {
    "halt": 0, "set": 1, "out": 2, "in": 3, "wait": 4, "jmp": 5,
    "delay": 6, "pull": 7, "push": 8, "setx": 9, "sety": 10, "mov": 11,
    "call": 12, "ret": 13, "stamp": 14, "fault": 14, "timeout": 15,
}
BINARY = {
    ast.Add: operator.add, ast.Sub: operator.sub, ast.Mult: operator.mul,
    ast.FloorDiv: operator.floordiv, ast.Mod: operator.mod,
    ast.BitOr: operator.or_, ast.BitAnd: operator.and_, ast.BitXor: operator.xor,
    ast.LShift: operator.lshift, ast.RShift: operator.rshift,
}
UNARY = {ast.UAdd: operator.pos, ast.USub: operator.neg, ast.Invert: operator.invert}


def expression(text, names):
    def visit(node):
        if isinstance(node, ast.Constant) and type(node.value) is int:
            return node.value
        if isinstance(node, ast.Name):
            if node.id not in names:
                raise ValueError(f"unknown symbol {node.id!r}")
            return names[node.id]
        if isinstance(node, ast.BinOp) and type(node.op) in BINARY:
            return BINARY[type(node.op)](visit(node.left), visit(node.right))
        if isinstance(node, ast.UnaryOp) and type(node.op) in UNARY:
            return UNARY[type(node.op)](visit(node.operand))
        raise ValueError(f"invalid integer expression {text!r}")

    return visit(ast.parse(text, mode="eval").body)


def program_lines(path, names, includes=()):
    path = path.resolve()
    if path in includes:
        raise ValueError(f"recursive include of {path}")
    conditions = []
    for number, source in enumerate(path.read_text().splitlines(), 1):
        line = source.partition(";")[0].strip()
        if not line:
            continue
        location = f"{path}:{number}"
        directive, *arguments = line.split(maxsplit=1)
        argument = arguments[0] if arguments else ""
        try:
            if directive == ".if":
                active = not conditions or conditions[-1][0]
                matched = active and bool(expression(argument.strip(), names))
                conditions.append((matched, active, False))
            elif directive == ".else":
                if not conditions or conditions[-1][2] or argument:
                    raise ValueError("unexpected .else")
                matched, active, _ = conditions[-1]
                conditions[-1] = (active and not matched, active, True)
            elif directive == ".endif":
                if not conditions or argument:
                    raise ValueError("unexpected .endif")
                conditions.pop()
            elif conditions and not conditions[-1][0]:
                continue
            elif directive == ".include":
                name = ast.literal_eval(argument)
                if not isinstance(name, str):
                    raise ValueError(".include expects a quoted path")
                yield from program_lines(path.parent / name, names, (*includes, path))
            elif directive == ".equ":
                name, value = map(str.strip, argument.split(",", 1))
                if not name.isidentifier() or name in names:
                    raise ValueError(f"invalid or repeated symbol {name!r}")
                names[name] = expression(value, names)
            else:
                yield location, line
        except (OSError, ValueError, SyntaxError, ArithmeticError) as exc:
            raise ValueError(f"{location}: {exc}") from exc
    if conditions:
        raise ValueError(f"{path}: missing .endif")


def instruction(line, names):
    mnemonic, *operand_text = line.split(maxsplit=1)
    if mnemonic not in OPS:
        raise ValueError(f"unknown instruction {mnemonic!r}")
    args = [word.strip() for word in operand_text[0].split(",")] if operand_text else []
    word = OPS[mnemonic] << 16

    def count(minimum, maximum=None):
        maximum = minimum if maximum is None else maximum
        if not minimum <= len(args) <= maximum:
            raise ValueError(f"bad operand count for {mnemonic}")

    def number(index, width, minimum=0):
        value = expression(args[index], names)
        if not minimum <= value < 1 << width:
            raise ValueError(f"{args[index]!r} must be between {minimum} and {(1 << width) - 1}")
        return value

    def choice(index, choices):
        if args[index] not in choices:
            raise ValueError(f"{args[index]!r} must be one of {', '.join(choices)}")
        return choices.index(args[index])

    if mnemonic == "set":
        count(3)
        mask, value, enable = (number(index, 8) for index in range(3))
        if mask & value & ~enable:
            raise ValueError("use OUT to load a high value on a released pin")
        for pin in range(8):
            bit = 1 << pin
            if mask & bit:
                state = 2 + bool(value & bit) if enable & bit else 1
                word |= state << (pin * 2)
    elif mnemonic in ("out", "in"):
        count(3, 5 if mnemonic == "out" else 3)
        word |= number(0, 3) | choice(1, ("right", "left")) << 3 | number(2, 5) << 4
        if len(args) >= 4:
            word |= choice(3, ("value", "oe")) << 9
        if len(args) == 5:
            choice(4, ("invert",))
            word |= 1 << 10
    elif mnemonic == "wait":
        count(2, 3)
        word |= number(0, 3) | choice(1, ("low", "high", "rise", "fall")) << 3
        if len(args) == 3:
            word |= 1 << 5 | number(2, 6) << 6
    elif mnemonic == "jmp":
        count(1, 3)
        word |= number(0, 6)
        condition = choice(1, ("always", "low", "high", "x--", "y--", "osr", "isr", "fault")) if len(args) > 1 else 0
        word |= condition << 6
        if condition in (1, 2):
            count(3)
            word |= number(2, 3) << 9
        elif len(args) == 3:
            raise ValueError("only a pin branch takes a third operand")
    elif mnemonic == "mov":
        count(2, 3)
        registers = ("osr", "isr", "scratch")
        word |= choice(0, registers) | choice(1, (*registers, "zero")) << 2
        if len(args) == 3:
            word |= choice(2, ("none", "left", "left1", "right")) << 4
    elif mnemonic in ("call", "delay", "setx", "sety", "fault", "timeout"):
        count(1)
        width = {"call": 6, "delay": 16, "timeout": 16}.get(mnemonic, 8)
        word |= number(0, width, 1 if mnemonic in ("delay", "fault", "timeout") else 0)
        if mnemonic == "fault":
            word |= 1 << 8
    else:
        count(0)
    return word


def assemble(path, clock_hz):
    if clock_hz <= 0:
        raise ValueError("clock frequency must be positive")
    names = {"CLOCK_HZ": clock_hz}
    source = []
    for location, line in program_lines(path, names):
        label, colon, rest = line.partition(":")
        if colon:
            label = label.strip()
            if not label.isidentifier() or label in names:
                raise ValueError(f"{location}: invalid or repeated label {label!r}")
            names[label] = len(source)
            line = rest.strip()
        if line:
            if len(source) == 64:
                raise ValueError(f"{location}: each lane stores at most 64 words")
            source.append((location, line))
    if not source:
        raise ValueError(f"{path}: no instructions")
    words = []
    for location, line in source:
        try:
            words.append(instruction(line, names))
        except (ValueError, SyntaxError, ArithmeticError) as exc:
            raise ValueError(f"{location}: {exc}") from exc
    return words


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("-o", "--output", required=True, type=Path)
    parser.add_argument("--clock-hz", type=int, default=60_000_000)
    args = parser.parse_args()
    try:
        words = assemble(args.source, args.clock_hz)
        args.output.write_text("".join(f"{word:08x}\n" for word in words))
    except (OSError, ValueError) as exc:
        sys.exit(str(exc))


if __name__ == "__main__":
    main()
