"""Pin-level request and expected response traces at 30 and 60 MHz."""

WIRE = 1 << 6
LOW, HIGH, RELEASED = 0, 1, 2


class Trace:
    def __init__(self):
        self.time = 0
        self.rows = []

    def hold(self, ticks, expected, external=WIRE):
        assert ticks > 0
        self.rows.append((ticks, external, expected))
        self.time += ticks

    def sample_at(self, tick, expected):
        self.hold(tick - self.time, expected)


def spc_crc(nibbles):
    state = 5
    for nibble in nibbles:
        state ^= nibble
        for _ in range(4):
            polynomial = 0xD if state & 8 else 0
            state = ((state << 1) ^ polynomial) & 0xF
    return state


def spc_trace(mhz, request_ns, sensor_id=None, hall=None):
    trace = Trace()
    ut = 3 * mhz
    trace.hold(8 * mhz, RELEASED)
    trigger = trace.time
    trace.hold(request_ns * mhz // 1000, RELEASED, external=0)
    if sensor_id is None:
        # Cover an entire would-be response. The 8 us checks would detect
        # any nominal 9 us low pulse generated for an absent address.
        for _ in range(112):
            trace.hold(8 * mhz, RELEASED)
        trace.hold(4 * mhz, RELEASED)
        return trace.rows

    nibbles = [sensor_id, (hall >> 8) & 15, (hall >> 4) & 15, hall & 15]
    periods = [56, *(12 + n for n in nibbles), 12 + spc_crc(nibbles)]
    falling = trigger + 90 * ut
    margin = mhz
    for period in (*periods, 0):
        trace.sample_at(falling - margin, RELEASED)
        trace.sample_at(falling + margin, LOW)
        trace.sample_at(falling + 3 * ut - margin, LOW)
        trace.sample_at(falling + 3 * ut + margin, RELEASED)
        falling += period * ut
    trace.sample_at(falling + 100 * mhz, RELEASED)
    return trace.rows


def dshot_checksum(payload):
    return 0xF ^ ((payload ^ (payload >> 4) ^ (payload >> 8)) & 0xF)


def dshot_request(trace, mhz, throttle, *, request_telemetry=False, corrupt=False):
    payload = (throttle << 1) | request_telemetry
    word = (payload << 4) | dshot_checksum(payload)
    if corrupt:
        word ^= 1
    bit_ticks = 10 * mhz // 3
    for i in range(15, -1, -1):
        low_ns = 2500 if word & (1 << i) else 1250
        low_ticks = (low_ns * mhz + 999) // 1000
        trace.hold(low_ticks, RELEASED, external=0)
        trace.hold(bit_ticks - low_ticks, RELEASED)


def dshot_reply(trace, mhz, throttle):
    gcr = (0x19, 0x1B, 0x12, 0x13, 0x1D, 0x15, 0x16, 0x17,
           0x1A, 0x09, 0x0A, 0x0B, 0x1E, 0x0D, 0x0E, 0x0F)
    payload = ((4 << 9) | (511 - throttle // 8)) if throttle else 0xFFF
    word = (payload << 4) | dshot_checksum(payload)
    symbols = [gcr[(word >> shift) & 0xF] for shift in (12, 8, 4, 0)]
    line = [LOW]
    for symbol in symbols:
        for shift in range(4, -1, -1):
            line.append(line[-1] ^ ((symbol >> shift) & 1))

    first = trace.time + 30 * mhz
    cell = 8 * mhz // 3
    trace.sample_at(first - mhz, RELEASED)
    for index, expected in enumerate(line):
        trace.sample_at(first + index * cell + cell // 2, expected)
    end = first + len(line) * cell
    trace.sample_at(end - cell // 4, line[-1])
    trace.sample_at(end + mhz, RELEASED)
    trace.sample_at(end + 35 * mhz, RELEASED)


def dshot_trace(mhz, throttle, *, request_telemetry=False, recovery=False):
    trace = Trace()
    trace.hold(12 * mhz, RELEASED)
    if recovery:
        dshot_request(trace, mhz, 737, request_telemetry=True, corrupt=True)
        for _ in range(100):
            trace.hold(mhz, RELEASED)
    dshot_request(trace, mhz, throttle, request_telemetry=request_telemetry)
    dshot_reply(trace, mhz, throttle)
    return trace.rows


def cases(mhz):
    if mhz not in (30, 60):
        raise ValueError("supported trace rates are 30 and 60 MHz")
    yield "spc", "address_0", WIRE, spc_trace(mhz, 31500, 0, 0xA52)
    yield "spc", "address_1", WIRE, spc_trace(mhz, 63000, 1, 0x37C)
    yield "spc", "missing_address_2", WIRE, spc_trace(mhz, 114000)
    yield "dshot", "motor_stop", WIRE, dshot_trace(mhz, 0)
    yield "dshot", "throttle_96", WIRE, dshot_trace(mhz, 96)
    yield "dshot", "throttle_1376", WIRE, dshot_trace(mhz, 1376, request_telemetry=True)
    yield "dshot", "crc_recovery", WIRE, dshot_trace(mhz, 800, recovery=True)
