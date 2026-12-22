"""Wire codec shared by the RP2350 host and desktop verification."""

from array import array


def read(address, bits=32):
    return (address, None, bits, False)


def write(address, value, bits=32):
    return (address, value, bits, False)


def encode(operations, request=0):
    """Collect the PIO words, read slices, and the final request toggle."""
    words = array("I")
    reads = []
    for address, value, bits, wait_for_byte in operations:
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
    return tuple(sum((samples[start + i] >> 28) << (4 * i) for i in range(count))
                 for start, count in reads)


def stream_operations(tx):
    """Pop each completed RX byte and refill the four-deep TX FIFO as needed."""
    operations = []
    for index in range(len(tx)):
        operations.append((0x07, None, 8, True))
        if index + 4 < len(tx):
            operations.append(write(0x06, tx[index + 4], 8))
    return tuple(operations)
