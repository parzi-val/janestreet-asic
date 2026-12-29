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

## Autonomous Link integration

The optional combined design adds Ethernet as mode 4 of register `0x38`
and includes the existing Resident, shifter, Link and low-speed USB modes.
At 60 MHz, GPIO 0 is TX positive, GPIO 1 is TX negative, GPIO 2 is RX
positive and GPIO 3 is RX negative. The TX pair drives while Ethernet is
transmitting or armed to receive, including while the host reads a captured
frame. The RX pair always remains an input. Stop Ethernet before changing modes.

The packet buffer reuses the 256×16 SRAM. It holds one frame at a time and
supports up to 512 body bytes. The host can stage a transmit frame or arm the
receiver. The engines handle Manchester signaling, frame boundaries and FCS
autonomously. Reinitialize the shared SRAM data when returning to Resident or
Link after Ethernet uses the buffer.

| Register | Access in mode 4 |
| --- | --- |
| `0x40` | Write 1 to arm reception, 2 with the body length in bits 25–16 to transmit staged bytes, or 3 to stop, discard buffered data and release the pins. |
| `0x41` | Bit 0 active, bit 1 transmitting, bit 2 valid receive frame available, bit 3 sticky frame or command error. |
| `0x42` | Read the captured body length in bytes after bit 2 of status is set. |
| `0x43` | While idle, write each 16-bit transmit word in order. Once a receive frame is available, read successive 16-bit words. The first byte of each word is in bits 7–0. |

Transmit starts only if its length is nonzero and all of its words are staged.
A successful transmit consumes the buffered words and returns to idle after
the interframe gap. The transmitter pads short bodies to 60 bytes. Ignore the
high byte of the final word of an odd-length transmit. For an odd-length
receive, that byte reads as zero.

The receiver reports and discards frames with invalid FCS or a body over 512
bytes, then resumes searching for a valid frame. It holds a valid frame until
STOP, even if the host finishes reading it earlier. Arm again to accept
another frame. The error bit clears on STOP or when starting a new operation.

To stage the 8×4 combined design and run the pin replay:

```sh
python3 evaluation/export_tt.py resident-pin-rules --sram --byte-frames \
  --fifo-exchange --repair --output build/tt-link-usb-ethernet
python3 experiments/lookahead-controller/stage.py build/tt-link-usb-ethernet --ethernet
experiments/ethernet-10base-t/run_host.sh
```

The pin fixture compares padded and 512-byte transmissions with independent
Python CRC-32 vectors. It rejects an invalid FCS and an otherwise valid
513-byte frame, then reads back a 511-byte frame including the final odd
byte. It also checks a 512-byte receive, GPIO release, mode change guards,
and a low-speed USB exchange from the same combined design. Run
`run_host.sh ihp` with `IHP_CELL_MODELS` pointing to the IHP functional cell
model directory to include the integrated clock-gate models.

The first combined physical run used commit `4336738`. It predates the
Link receiver fixes for STOP during report publication and silence after
malformed training. [8×4 layout run](https://github.com/parzi-val/janestreet-asic/actions/runs/52473809293)
