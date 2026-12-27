#!/usr/bin/env python3
"""Compile a 256-byte response or running CRC table for a Resident SPI lane."""

import argparse
from pathlib import Path

if __package__:
    from .spi_program import host_writes as spi_writes
else:
    from spi_program import host_writes as spi_writes


def crc8_table(polynomial=0x07):
    """MSB-first CRC-8 update for each possible state XOR input byte."""
    if not 0 < polynomial <= 255:
        raise ValueError("polynomial must fit a nonzero byte")
    table = bytearray()
    for value in range(256):
        for _ in range(8):
            value = ((value << 1) ^ (polynomial if value & 0x80 else 0)) & 255
        table.append(value)
    return bytes(table)


def host_writes(mode, table, seed=0, feedback=False, lane=0, *, previous=None, commands=None):
    """Configure a stopped lane. The caller issues START after loading both lanes."""
    if lane not in (0, 1) or mode not in range(4):
        raise ValueError("expected SPI mode 0–3 and lane 0 or 1")
    if len(table) != 256 or not 0 <= seed <= 255:
        raise ValueError("supply exactly 256 response bytes and a one-byte seed")
    table = bytes(table)
    base = lane << 4
    if commands is not None:
        if feedback or previous is not None:
            raise ValueError("restricted commands require direct lookup and a cold load")
        commands = bytes(commands)
        if not commands:
            raise ValueError("empty command set")
        words = sorted({key // 2 for key in commands})
    elif previous is not None:
        if len(previous) != 256:
            raise ValueError("previous table must contain 256 bytes")
        previous = bytes(previous)
        words = [i for i in range(128) if previous[2*i:2*i+2] != table[2*i:2*i+2]]
    else:
        words = range(128)
    writes = []
    cursor = None
    for word in words:
        if cursor != word:
            writes.append((0x20, (lane << 7) | word))
        writes.append((0x21, table[2*word] | table[2*word + 1] << 8))
        cursor = word + 1
    for address, value in spi_writes(mode):
        if address == 2:
            value |= lane << 2  # SCK 0 or 4, MISO 1 or 5.
        if address == 5:
            value |= (lane << 3) | (lane << 6)  # MOSI 2 or 6, CS 3 or 7.
            value |= (seed << 16) | (int(feedback) << 13) | (1 << 12)
        writes.append((base + address, value))
    # Do not leave old rules or timer events enabled when reprogramming.
    writes.extend((base + address, 0) for address in (3, 10, 11, 12, 13, 14, 15))
    return writes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mode", choices=range(4), default=0, type=int)
    parser.add_argument("--lane", choices=(0, 1), default=0, type=int)
    parser.add_argument("--seed", default=0, type=lambda value: int(value, 0))
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--table", type=Path, help="binary file of exactly 256 bytes")
    source.add_argument("--crc8", action="store_true", help="running CRC-8, polynomial 0x07")
    parser.add_argument("--feedback", action="store_true", help="XOR previous response into the table key")
    patch = parser.add_mutually_exclusive_group()
    patch.add_argument("--previous", type=Path, help="exact 256 bytes retained in this SRAM bank")
    patch.add_argument("--commands", type=Path, help="binary list of all reachable direct commands, others undefined")
    parser.add_argument("--frames", action="store_true", help="prefix each write with host opcode 3 or 1")
    args = parser.parse_args()
    try:
        table = crc8_table() if args.crc8 else args.table.read_bytes()
        writes = host_writes(args.mode, table, args.seed, args.crc8 or args.feedback, args.lane,
                             previous=args.previous.read_bytes() if args.previous else None,
                             commands=args.commands.read_bytes() if args.commands else None)
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
    for address, value in writes:
        prefix = f"{3 if value < 256 else 1} " if args.frames else ""
        print(f"{prefix}{address:02x} {value:08x}")


if __name__ == "__main__":
    main()
