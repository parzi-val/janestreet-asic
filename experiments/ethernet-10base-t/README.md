# 10BASE-T digital frame engine

This standalone experiment sends and receives 10 Mb/s Ethernet frames over separate two-bit digital interfaces at 60 MHz. Each Manchester bit spans six clocks. The digital pair encodes positive as `10`, negative as `01` and idle as `00`. A logical one has a rising mid-bit transition. Reset is synchronous and active high.

## Transmit interface

Present the frame starting at the destination address on `tx_data`. A byte transfers on a rising clock edge when `tx_valid` and `tx_ready` are both high. Hold `tx_data` and `tx_last` stable while waiting for that handshake. Mark the final byte with `tx_last`. The engine accepts the first byte while idle and then requests each subsequent byte at the preceding byte's last bit.

The transmitter supplies seven preamble bytes, the start frame delimiter, zero padding up to 60 bytes and the four-byte Ethernet FCS. The maximum input is 1514 bytes before FCS. Each byte goes out least significant bit first. After the last bit, the transmitter holds the pair positive for 300 ns and then idle for at least 9.6 µs. A missing byte when requested, or a 1514th byte without `tx_last`, aborts the frame and pulses `tx_error` for one clock. The next frame can start after the gap.

## Receive interface

The receiver synchronizes `rx_p` and `rx_n`, checks all seven preamble bytes and the start frame delimiter, and recovers the Manchester bits using mid-bit edge spacing. It removes the FCS and emits one-clock `rx_valid` strobes with the frame bytes on `rx_data`, including padding. The receiver accepts 60 through 1514 body bytes. It pulses `rx_good` after validating the FCS and end of the frame, or pulses `rx_error` when a detected frame fails. Bytes arrive before the final status, so a consumer that needs validated frames must keep them tentative until `rx_good`. The receive interface has no backpressure.

The experiment models digital frame waveforms. Driving a cable would also require a suitable analog front end, transformer and termination. Physical signaling compliance, link establishment, collision handling, timing closure and interoperability on hardware are outside the demonstrated scope.

## Run the tests

Use Python 3 and Icarus Verilog from the workspace root. Add Yosys for the synthesized simulation.

```sh
experiments/ethernet-10base-t/run.sh
experiments/ethernet-10base-t/run.sh --synth
```

The bench checks all transmitted half-bits against independently generated Python CRC-32 vectors, including a minimum padded frame and a maximum frame. It checks the positive tail, interframe gap, underrun recovery and digital loopback. Independent receive stimulus sweeps 16 clock phases at nominal line rate and at ±1.5% with deterministic half-symbol jitter up to 1.5 ns. It checks a maximum frame, rejects a bad delimiter, changed data, a truncated FCS and a missing tail, and receives a valid frame after ignoring an isolated positive pulse.

The synthesized run applies the same tests to default generic Yosys netlists in zero-delay simulation.
