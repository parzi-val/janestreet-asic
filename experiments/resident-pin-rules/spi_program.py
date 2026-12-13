#!/usr/bin/env python3
"""Emit host register writes for a mode 0–3 SPI target on GPIOs 0–3."""

import argparse


def serial_rule(edge, operation):
    return (1 << 31) | (1 << 30) | (operation << 20) | (1 << 14) | (0x7F << 7) | (edge << 5)


def host_writes(mode, lsb_first=False):
    cpol, cpha = divmod(mode, 2)
    capture_edge = 2 if cpol ^ cpha else 1
    emit_edge = 3 - capture_edge
    # SCK 0, MISO 1, MOSI 2, select 3 active low. CPHA=0 preloads MISO.
    config = 1 | (2 << 1) | (3 << 4) | (int(not cpha) << 8) | (int(lsb_first) << 9)
    return ((0x02, 1 << 3), (0x05, config), (0x08, serial_rule(capture_edge, 1)),
            (0x09, serial_rule(emit_edge, 2)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", type=int, choices=range(4))
    parser.add_argument("--lsb-first", action="store_true")
    args = parser.parse_args()
    for address, value in host_writes(args.mode, args.lsb_first):
        print(f"{address:02x} {value:08x}")
