"""Receive a two-rate link on GPIO6 using two independent framed receivers."""
from uart_program import host_writes
import sys


def program(hz):
    for lane, baud in enumerate((125000, 250000)):
        for addr, value in host_writes(baud, hz):
            # Sample one tick early on the slower lane to separate its stop
            # timeout from fast-lane bit boundaries during rate mismatch.
            if lane == 0 and addr == 33 and value & 31 == 1:
                value -= 1 << 7
            if addr == 2:
                value = 6
            if addr == 5:
                value |= 6 << 1
            if addr == 32:
                value |= lane << 7
            yield addr + (lane * 16 if addr < 16 else 0), value
    yield 0, 1
    yield 16, 1


if __name__ == "__main__":
    for address, value in program(int(sys.argv[1])):
        print(f"{address:02x} {value:08x}")
