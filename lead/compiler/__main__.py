"""Emit example Resident programming writes to stdout."""

import argparse
import sys

from ..lookahead_program import crc8_table
from .examples import i2c_read_target, onewire_presence, spi_target, uart_rx, uart_tx


def auto_int(value):
    return int(value, 0)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--report", action="store_true", help="describe rule placement on stderr")
    commands = cli.add_subparsers(dest="command", required=True)

    spi = commands.add_parser("spi", help="SPI target with FIFO or autonomous response table")
    spi.add_argument("--mode", type=int, choices=range(4), default=0)
    spi.add_argument("--lane", type=int, choices=(0, 1), default=0)
    spi.add_argument("--lsb-first", action="store_true")
    source = spi.add_mutually_exclusive_group()
    source.add_argument("--responses", type=argparse.FileType("rb"), help="256-byte response table")
    source.add_argument("--crc8", action="store_true", help="run CRC-8 with polynomial 0x07")
    spi.add_argument("--seed", type=auto_int, default=0)

    i2c = commands.add_parser("i2c-read", help="read-only I²C target")
    i2c.add_argument("--address", type=auto_int, default=0x42)
    i2c.add_argument("--data", type=auto_int, default=0x28)

    commands.add_parser("onewire", help="1-Wire reset and presence at 60 MHz")
    for command in ("uart-rx", "uart-tx"):
        uart = commands.add_parser(command, help=f"8N1 UART {command[-2:].upper()}")
        uart.add_argument("--baud", type=int, default=115_200)
        uart.add_argument("--clock-hz", type=int, default=60_000_000)
        if command == "uart-tx":
            uart.add_argument("--data", default="", help="up to four hex-encoded preload bytes")

    args = cli.parse_args()
    try:
        if args.command == "spi":
            responses = crc8_table() if args.crc8 else None
            if args.responses:
                with args.responses as source:
                    responses = source.read(257)
            program = spi_target(args.mode, args.lane, lsb_first=args.lsb_first, responses=responses,
                                 feedback=args.crc8, seed=args.seed)
        elif args.command == "i2c-read":
            program = i2c_read_target(args.address, args.data)
        elif args.command == "onewire":
            program = onewire_presence()
        elif args.command == "uart-rx":
            program = uart_rx(args.baud, args.clock_hz)
        else:
            program = uart_tx(bytes.fromhex(args.data), args.baud, args.clock_hz)
    except (OSError, ValueError) as exc:
        cli.error(str(exc))

    if args.report:
        for number, state in enumerate(program.states):
            print(f"state {number:2} {state}", file=sys.stderr)
        for item in program.placements:
            rule = item.rule
            if item.register is not None:
                storage = f"register 0x{item.register:02x}"
            else:
                storage = f"SRAM 0x{item.sram_keys[0]:02x}"
            print(f"{rule.source} on {rule.event.name} → {rule.target}  {storage}", file=sys.stderr)
        print(f"{program.implicit_sram_rules} implicit SRAM self-loops, "
              f"{program.response_words} response table words", file=sys.stderr)
    sys.stdout.write(program.hex_writes())


if __name__ == "__main__":
    main()
