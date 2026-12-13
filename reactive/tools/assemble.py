#!/usr/bin/env python3
"""Assemble the reactive engine's 16-bit instruction words."""

import argparse
from pathlib import Path
import re

ALU = {'mov': 0, 'add': 1, 'sub': 2, 'xor': 3, 'and': 4, 'or': 5,
       'shr': 6, 'shl': 7, 'ror': 8, 'cmp': 9, 'ror8': 10, 'swap': 11}
TIME = {'now': 0, 'timeout': 1, 'rise': 2, 'fall': 3, 'edge': 4, 'until': 5, 'at': 6, 'marklow': 7}
PINS = {'input': 0, 'output': 1, 'drive': 2, 'sample': 3, 'drivebit': 4}
BRANCH = {'jmp': 0, 'bz': 1, 'bnz': 2, 'blt': 3, 'bge': 4, 'bbit': 5, 'bnbit': 6}
MODES = {'release': 0, 'low': 1, 'high': 2}


def register(text):
    if not re.fullmatch(r'r[0-7]', text):
        raise ValueError(f'invalid register {text!r}')
    return int(text[1])


def value(text, names, clock_hz):
    if text in names:
        return names[text]
    duration = re.fullmatch(r'(\d+)(ns|us|ms)', text)
    if duration:
        amount = int(duration[1])
        units = {'ns': 10**9, 'us': 10**6, 'ms': 10**3}[duration[2]]
        return (amount * clock_hz + units - 1) // units
    return int(text, 0)


def instruction(op, args, names, clock_hz):
    def number(text, lo, hi):
        result = value(text, names, clock_hz)
        if not lo <= result <= hi:
            raise ValueError(f'{text!r} outside {lo}..{hi}')
        return result

    if op in ('nop', 'halt', 'fault') and not args:
        return [{'nop': 0, 'halt': 0x20, 'fault': 0x40}[op]]
    if op == 'ret':
        [dst] = args
        return [(register(dst) << 9) | 0x60]
    if op in ('li', 'ldi', 'lhi', 'addi', 'cmpi'):
        dst, literal = args
        dst_bits = register(dst) << 9
        if op == 'li':
            word = number(literal, 0, 65535)
            return [0x1000 | dst_bits | (word & 255), 0x2000 | dst_bits | (word >> 8)]
        lo, hi = (-128, 127) if op == 'addi' else (0, 255)
        field = number(literal, lo, hi) & 255
        return [({'ldi': 1, 'lhi': 2, 'addi': 4, 'cmpi': 10}[op] << 12) | dst_bits | field]
    if op in ALU:
        if op in ('shr', 'shl', 'ror', 'ror8', 'swap'):
            [dst] = args
            src = dst
        else:
            dst, src = args
        return [0x3000 | (register(dst) << 9) | (register(src) << 6) | ALU[op]]
    if op in TIME:
        if op == 'at':
            dst, mode = args
            suffix = MODES[mode]
        else:
            [dst] = args
            suffix = 0
        return [0x5000 | (register(dst) << 9) | (TIME[op] << 5) | suffix]
    if op in PINS:
        [arg] = args
        if op in ('input', 'output'):
            field = number(arg, 0, 7)
        elif op == 'drive':
            field = MODES[arg]
        else:
            field = register(arg) << 9
        return [0x6000 | (PINS[op] << 5) | field]
    if op in BRANCH:
        [target] = args
        return [0x7000 | (BRANCH[op] << 8) | number(target, 0, 255)]
    if op == 'call':
        link, target = args
        return [0x8000 | (register(link) << 9) | number(target, 0, 255)]
    if op == 'report':
        tag, dst = args
        return [0x9000 | (register(dst) << 9) | (number(tag, 0, 15) << 5)]
    if op == 'recv':
        [dst] = args
        return [0xC000 | (register(dst) << 9)]
    if op in ('load', 'store'):
        dst, address = args
        return [0xB000 | (register(dst) << 9) | (int(op == 'store') << 8) | number(address, 0, 15)]
    raise ValueError(f'unknown or malformed instruction {op!r}')


def assemble(source, clock_hz, overrides=None):
    if clock_hz <= 0:
        raise ValueError('clock frequency must be positive')
    overrides = overrides or {}
    names = {}
    statements = []
    pc = 0
    for line_no, line in enumerate(source.splitlines(), 1):
        line = line.partition('#')[0].strip()
        try:
            if ':' in line:
                label, line = (part.strip() for part in line.split(':', 1))
                if not label.isidentifier() or label in names or label in overrides:
                    raise ValueError(f'invalid or repeated label {label!r}')
                names[label] = pc
            if not line:
                continue
            op, *args = line.replace(',', ' ').split()
            if op == '.equ':
                name, default = args
                if not name.isidentifier() or name in names:
                    raise ValueError(f'invalid or repeated constant {name!r}')
                names[name] = value(overrides.get(name, default), names, clock_hz)
            else:
                pc += 2 if op == 'li' else 1
                if pc > 256:
                    raise ValueError('program exceeds 256 instructions')
                statements.append((line_no, op, args))
        except (ValueError, KeyError) as error:
            raise ValueError(f'line {line_no}: {error}') from error
    if not statements:
        raise ValueError('empty program')
    for line_no, op, args in statements:
        try:
            yield from instruction(op, args, names, clock_hz)
        except (ValueError, KeyError) as error:
            raise ValueError(f'line {line_no}: {error}') from error


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('-o', '--output', required=True, type=Path)
    parser.add_argument('--clock-hz', type=int, default=60_000_000)
    parser.add_argument('-D', action='append', default=[], metavar='NAME=VALUE')
    args = parser.parse_args()
    try:
        overrides = dict(item.split('=', 1) for item in args.D)
        words = list(assemble(args.source.read_text(), args.clock_hz, overrides))
        args.output.write_text(''.join(f'{word:08x}\n' for word in words))
    except (OSError, ValueError) as error:
        parser.exit(1, f'{args.source}: {error}\n')


if __name__ == '__main__':
    main()
