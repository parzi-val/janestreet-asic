"""Independent input waveforms and expected host reports, in core ticks."""
from random import Random


def bits(value, width):
    return [int(c) for c in format(value, f"0{width}b")]


def vectors(mhz, seed):
    rng = Random(seed)
    error = [0xf0001]
    for trial in range(3):
        byte = rng.randrange(256)
        parity = 1 ^ (byte.bit_count() & 1)
        packet = [0, *bits(byte, 8)[::-1], parity ^ (trial == 2), 1]
        trace = []
        for data in packet:
            trace += [(mhz * 30, 1 + 2*data), (mhz * 35, 2*data), (mhz * 5, 1 + 2*data)]
        yield "ps2", 3, trace, error if trial == 2 else [0x10000 + byte]

        payload = [2, rng.randrange(150), 0, rng.randrange(256)]
        check = sum(payload) & 255
        trace = [(80*mhz, 0), (80*mhz, 1)]
        for data in payload + [check ^ (trial == 2)]:
            for bit in bits(data, 8):
                trace += [(50*mhz, 0), ((70 if bit else 27)*mhz + rng.randrange(-3, 4), 1)]
        trace += [(50*mhz, 0), (50*mhz, 1)]
        reports = [0x10000 + b for b in payload]
        yield "am2302", 1, trace, reports + (error if trial == 2 else [0x20000 + check])

        left, right = rng.randrange(4096), rng.randrange(4096)
        packet = [left.bit_count() & 1, *bits(left, 12), *bits(right, 12),
                  (1 ^ right.bit_count() ^ (trial == 2)) & 1]
        trace = []
        for b in packet:
            trace += [(50*mhz, 1 if b else 2), (250*mhz, 3)]
        yield "wiegand26", 3, trace, error if trial == 2 else [0x10000 + left, 0x20000 + right]

        high = (10, 50, 90)[trial]*mhz
        yield "pwm", 0, [(high, 1), (100*mhz-high, 0), (30*mhz, 1)], [0x10000+high, 0x20000+100*mhz]

        half = (5, 4, 3)[trial]*mhz

        def serial(packet, select, falling=False):
            rows = [(half, select*4 + falling)]
            for i, bit in enumerate(packet):
                levels = 2*bit + select*4
                rows += [(half, levels + falling), (half, levels + (not falling))]
            return rows

        address = rng.randrange(256)
        trace = serial(bits(0x600 | address, 11), 1)
        trace[-1] += (-2,)
        trace += [(half, 4, 0)]
        for b in bits(0xa53c ^ address, 16):
            trace += [(half, 5, b), (half, 4, b)]
        trace += [(half, 0)]
        yield "microwire", 0, trace, [0x10006, 0x20000 + address]

        phy, reg, data = rng.randrange(32), rng.randrange(32), rng.randrange(65536)
        ta = 3 if trial == 2 else 2
        word = (5 << 28) | (phy << 23) | (reg << 18) | (ta << 16) | data
        yield "mdio", 2, serial([1]*32 + bits(word, 32), 0), error if trial == 2 else [
            0x1ffff, 0x2ffff, 0x30005, 0x40000+phy, 0x50000+reg, 0x60002, 0x70000+data]

        for name, slots in (("i2s", 2), ("tdm", 4)):
            samples = [rng.randrange(65536) for _ in range(slots)]
            trace = []
            for i, bit in enumerate([1] + [b for v in samples for b in bits(v, 16)]):
                sync = i >= 16 if slots == 2 else i == 0
                level = 4*sync + 2*bit
                trace += [(half, level), (half, level+1)]
            yield name, 4 if slots == 2 else 0, trace, [(i+1)*65536+v for i, v in enumerate(samples)]

        code = rng.randrange(2048)
        trace = serial(bits(code, 11), 1, True) + [(half, 5), (half, 1)]
        yield "tlc5620", 5, trace, [0x10000+(code>>9), 0x20000+((code>>8)&1), 0x30000+(code&255)]
        digit = rng.randrange(1, 9)
        trace = serial(bits(digit*256 + byte, 16), 0) + [(half, 0), (half, 4)]
        yield "max7219", 4, trace, [0x10000, 0x20000+digit, 0x30000+byte]

        command = 0x2b if trial == 2 else 0x2a
        first, last = rng.randrange(32), rng.randrange(64, 128)
        trace = serial(bits(command, 8)+bits(first, 16)+bits(last, 16), 0)
        trace = [(n, v | (8 if i >= 17 else 0)) for i, (n, v) in enumerate(trace)]
        yield "st7735", 4, trace+[(half, 0), (half, 4)], error if trial == 2 else [
            0x1002a, 0x20000+first, 0x30000+last]

        trace = [((60 if trial == 2 else 100)*mhz, 0), (12*mhz, 1)]
        for slot in (0, byte, 255-byte):
            trace.extend((4*mhz, b) for b in [0, *bits(slot, 8)[::-1], 1, 1])
        yield "dmx512", 1, trace, error if trial == 2 else [0x10000, 0x10000+byte, 0x100ff-byte]

        dirs = [[1]*12, [0]*12, bits(0x4b9, 12)][trial]
        trace = []
        for direction in dirs:
            trace += [(half, 2*direction), (half, 2*direction+1)]
        yield "step_dir", 0, trace, [0x10000 + ((sum(dirs)*2 - 12) & 65535)]

        # Known SPI initialization commands CMD0 and CMD8, then a bit-flipped CRC.
        cmd = (0x400000000095, 0x48000001aa87, 0x48000001aa85)[trial]
        trace = serial(bits(cmd, 48), 0) + [(half, 0), (half, 4)]
        yield "sd_command", 4, trace, error if trial == 2 else [
            0x10000+(cmd>>40), 0x20000+((cmd>>24)&65535),
            0x30000+((cmd>>8)&65535), 0x40000+(cmd&255)]

        position = (0, 4095, 0x96a)[trial]
        yield "ssi_gray", 3, serial(bits(position ^ (position >> 1), 12), 0), [0x10000+position]

        request = (0xa5, 0x81, 0x85)[trial]  # DP IDCODE read, DP write, bad parity
        yield "swd", 2, serial(bits(request, 8)[::-1], 0), error if trial == 2 else [
            0x10000+int(f'{request:08b}'[::-1], 2)]

        # A nominal 1200 bit/s Manchester forward frame on a digital interface.
        trace = []
        value = (0x019a, 0xff00, 0x1234)[trial]
        for i, bit in enumerate([1]+bits(value, 16)):
            trace += [(round(mhz*1250/3), 1-bit),
                      (round(mhz*1250/3), 1-bit if trial == 2 and i == 4 else bit)]
        trace += [(1700*mhz, 1)]
        yield "dali", 1, trace, error if trial == 2 else [0x10000+value]

        # Known protected identifiers for frame 0x12 and 0x00.
        pid = (0x92, 0x80, 0xd2)[trial]
        trace = [(700*mhz, 0), (50*mhz, 1)]
        for octet in (0x55, pid):
            trace += [(50*mhz, level) for level in [0, *bits(octet, 8)[::-1], 1]]
        yield "lin", 1, trace, error if trial == 2 else [0x10000+(pid & 63)]

        cycle = ([2, 3, 1, 0], [1, 3, 2, 0], [3, 2, 1, 0])[trial]
        yield "quadrature", 0, [(5*mhz, state) for state in cycle*3], (
            error if trial == 2 else [0x10000+(12 if trial == 0 else 65524)])

        pixel = (0xff102030, 0xe40102ff, 0xc4000080)[trial]
        trace = serial([0]*32 + bits(pixel, 32) + [1]*32, 0)
        yield "apa102", 0, trace, error if trial == 2 else [
            0x10000, 0x20000, 0x30000+(pixel>>16), 0x40000+(pixel&65535), 0x5ffff, 0x6ffff]
