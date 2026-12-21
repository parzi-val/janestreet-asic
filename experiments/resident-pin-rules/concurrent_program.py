#!/usr/bin/env python3
"""Emit register writes for UART echo or concurrent I²C and UART transmit."""

import argparse

from i2c_program import host_writes as i2c_writes
from uart_program import BAUD, CLOCK_HZ, host_writes as uart_rx_writes
from uart_tx_program import host_writes as uart_tx_writes


def echo_writes(baud=BAUD, clock_hz=CLOCK_HZ):
    return uart_rx_writes(baud, clock_hz) + uart_tx_writes(baud=baud, clock_hz=clock_hz)


def i2c_uart_writes(address, value, data, baud=BAUD, clock_hz=CLOCK_HZ):
    return i2c_writes(value, address) + uart_tx_writes(data, baud, clock_hz)


def service_echo(read_register, write_register):
    """Relay one ready byte using callbacks for the shared nibble host link."""
    rx_status = read_register(0x06)
    tx_status = read_register(0x16)
    if (rx_status | tx_status) & 0x1C0:
        raise RuntimeError("resident UART FIFO fault")
    if rx_status & 0x38 and (tx_status & 7) < 4:
        write_register(0x16, read_register(0x07) & 0xFF)
        return True
    return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("demo", choices=("uart-echo", "i2c-uart"))
    parser.add_argument("--baud", type=int, default=BAUD)
    parser.add_argument("--clock-hz", type=int, default=CLOCK_HZ)
    parser.add_argument("--address", type=lambda value: int(value, 0), default=0x42)
    parser.add_argument("--value", type=lambda value: int(value, 0), default=0xA7)
    parser.add_argument("--data", default="4200a5ff", help="hex bytes to preload for i2c-uart")
    args = parser.parse_args()
    try:
        if args.demo == "uart-echo":
            writes = echo_writes(args.baud, args.clock_hz)
        else:
            writes = i2c_uart_writes(args.address, args.value, bytes.fromhex(args.data),
                                     args.baud, args.clock_hz)
    except ValueError as error:
        parser.error(str(error))
    print(f"# Load {args.demo} while stopped, then write 1 to 0x00 and 0x10.")
    for register, value in writes:
        print(f"{register:02x} {value:08x}")


if __name__ == "__main__":
    main()
