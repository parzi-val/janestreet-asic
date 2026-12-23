"""Wire codec shared by the RP2350 host and desktop verification."""

from array import array


def read(address, bits=32):
    return (address, None, bits, False)


def write(address, value, bits=32):
    return (address, value, bits, False)


def fifo_exchange(value, lane=0, wait_for_byte=False):
    """Send a TX byte and collect an RX byte on the same lane."""
    if lane not in (0, 1):
        raise ValueError("invalid FIFO lane")
    return (lane, value, "exchange", wait_for_byte)


def encode(operations, request=0):
    """Collect the PIO words, read slices, and the final request toggle."""
    words = array("I")
    reads = []
    for address, value, bits, wait_for_byte in operations:
        if bits == "exchange":
            if address not in (0, 1) or not 0 <= value <= 255:
                raise ValueError("invalid FIFO exchange")
            # Status is followed by the low and high reply nibbles.
            reads.append((len(words) + 1, 3))
            beats = [0x24 | address, 0, value & 15, value >> 4]
        else:
            if bits not in (8, 32) or not 0 <= address <= 0xFF:
                raise ValueError("invalid register address or frame width")
            writing = value is not None
            if writing and not 0 <= value < 1 << bits:
                raise ValueError("value does not fit the frame")
            opcode = (2 if bits == 8 else 0) | writing
            # The first flag travels with the opcode, not with the address or data.
            beats = [0x20 | opcode, address & 0xF, address >> 4]
            if not writing:
                reads.append((len(words) + 3, bits // 4))
            payload = value if writing else 0
            beats.extend((payload >> shift) & 0xF for shift in range(0, bits, 4))
        for index, pins in enumerate(beats):
            before = pins | (request << 4)
            request ^= 1
            after = pins | (request << 4)
            # PIO consumes the gate flag, six setup bits, and six request bits.
            words.append(int(wait_for_byte and index == 0) | before << 1 | after << 7)
    return words, reads, request


def decode(samples, reads):
    # A PIO right-shift IN of four bits places the reply in bits 31:28.
    values = []
    for start, count in reads:
        if count == 3:
            if samples[start] >> 28 != 1:
                raise RuntimeError("FIFO exchange rejected or unsupported")
            start += 1
            count = 2
        values.append(sum((samples[start + i] >> 28) << (4 * i) for i in range(count)))
    return tuple(values)


def stream_operations(tx, exchange=False):
    """Pop each completed RX byte and refill the four-deep TX FIFO as needed."""
    operations = []
    for index in range(len(tx)):
        if exchange and index + 4 < len(tx):
            operations.append(fifo_exchange(tx[index + 4], wait_for_byte=True))
            continue
        operations.append((0x07, None, 8, True))
        if index + 4 < len(tx):
            operations.append(write(0x06, tx[index + 4], 8))
    return tuple(operations)
