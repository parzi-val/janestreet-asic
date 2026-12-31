# Resident + Reactive

**Current lead** · [All candidates](../README.md#all-candidates) · [Host programming](#host-programming) · [Board demo](board/README.md) · [Layout results](hybrid/README.md#physical-comparison)

The [verified 8×4 hybrid](hybrid/README.md) boots into mode 0 with two Resident lanes. Write 1 to register `0x38` to run the [Reactive engine](../experiments/reactive/README.md) alongside the [shifter](../experiments/shifter/README.md). Stop engines and release outputs first. Read back the selection and reload shared SRAM. Mode 2 belongs to the earlier [Autonomous Link](link/LINK.md).

## Design philosophy

Keep time-critical replies on the chip. The host chooses the program, pin assignments and reply data. The lanes handle individual clock edges. For a command with a predictable reply, lookahead fetches the two remaining possibilities together after the seventh bit. For arbitrary payloads, use the queues and let the host service both directions in one exchange.

## Source guide

| Path | Role |
|---|---|
| [hybrid/](hybrid/README.md) | Current mode selector, physical comparison and routed replay |
| [link/](link/LINK.md) | Earlier fixed receiver and shared layout staging |
| [rtl/](rtl/) | Two lanes, shared SRAM arbitration and serial actions |
| [formal/](formal/) | FIFO bounds, SRAM arbitration and STOP properties |
| [compiler/](compiler/) | Compile named protocol rules and generate SPI, UART, I²C and 1-Wire programs |
| [lookahead_program.py](lookahead_program.py) | Compile a 256-byte response table or running CRC into host writes |
| [run.py](run.py) and [tb_rules.sv](tb_rules.sv) | Exercise pin timing, collisions, protocols and host transactions |
| [board/](board/README.md) | MicroPython loader, RP2350B demos and package verification |
| [compare_spi.py](compare_spi.py) and [clock_wires.py](clock_wires.py) | Compare matched SPI traffic and extracted clock loads |

Run commands from the repository root. The [quick start](../README.md#run-the-lead) covers both memory models.

## Shared demo coverage

The [shared matrix](../evaluation/README.md#recorded-results) passed all twelve cases on both memory models. Mode 1 handles RC-5, adaptive serial, sensor faults, driver retries and a scoped USB reply. The earlier [RC-5](RC5.md) and [two-rate](DUAL_RATE.md) ports in mode 0 use host polling.

## Pin-event rules

Two programmable lanes observe synchronized GPIO edges and timer expiry. Each lane has eight resident rules that match its current state and event. A hit applies its action and updates state at the next clock edge. A miss goes to a shared single-port SRAM through a round-robin arbiter. Resident hits in the other lane keep executing while the lookup is in flight. The design selects one input and one output per lane. Lane 0 owns GPIOs 0–3 for output and lane 1 owns GPIOs 4–7.

An edge takes priority when it coincides with a timer expiry. A lane with an outstanding miss counts any subsequent event as dropped, including events on the retirement clock. The lane resumes with the returned state. Program each reachable SRAM miss before starting. The SRAM data and resident rule payloads survive logic reset only when the chip remains powered. Reset clears rule valid bits and releases both outputs.

## Autonomous response tables

### How lookahead works

Resident can answer byte commands with a host-loaded 256-byte table or compute a running CRC. Both lanes can do this simultaneously using the existing 256 × 16 single-port SRAM. The first reply in each chip-select interval is a seed. Each subsequent byte returns the result of the preceding command. The SPI host can keep clocking with the programming link idle.

After the seventh input bit, each lane requests the pair of possible responses from its 128-word SRAM bank. The last bit selects the low or high byte. At 7.5 MHz with a 60 MHz core there are eight core clocks between captures. The arbiter can give the other lane a turn during this interval. Deasserting CS abandons a partial command and restores the seed.

| Mode | Reply calculation after a byte | Example |
|---|---|---|
| Response | `next = table[input]` | Return a programmable value for each command |
| Feedback | `next = table[input ^ previous]` | Running CRC-8 with polynomial 0x07 and seed zero |

Configure bit 12 of register 5 to enable lookup, bit 13 for feedback and bits 23–16 for the seed. Use enabled, MSB-first, unframed serial operation. A lookup lane reserves its half of the action SRAM and bypasses the RX and TX queues. All reachable pin events on that lane need resident rules. An unmatched event increments the dropped counter. A missing response pair at the eighth capture sets the TX underrun flag and selects 0xff. STOP clears the flag. Use the FIFO path for arbitrary full-duplex host data.

With both lanes stopped, load the generated register writes, then write 1 to register 0 or 0x10 to start lane 0 or 1. Each new program replaces the selected lane’s previous SRAM content. Lane 0 uses SCK, MISO, MOSI and active-low CS on GPIO 0 through 3. Lane 1 uses GPIO 4 through 7 in the same order.

```sh
python3 lead/lookahead_program.py --crc8 --mode 0
python3 lead/lookahead_program.py --table responses.bin --seed 0x96 --lane 1
python3 lead/run.py --native --fifo-exchange --lookahead
```

The binary table contains one byte per index from 0 to 255. Send the ASCII bytes of `123456789` followed by one dummy byte with CS held low. With the CRC program the tenth reply is 0xf4. The dummy byte also updates the running CRC. Release CS to reset the accumulator.

The portable and IHP SRAM models passed 266 continuous bytes at 7.5 MHz in all four SPI modes with 5 ns added each way. Each test exercises all 256 command values, sixteen arrival phases including short frames, and sixteen seven-bit aborts. A second lane either makes an ordinary SRAM request on every seventh capture or runs an independent CRC lookup at the same time. The CRC checker uses a bit-serial reference. The longest frame takes about 284 µs. Each trial checks both lanes’ counters and fault flags.

## Host programming

Use the [shared nibble handshake](../shared/host.md). Lane 0 uses base `0x00` and lane 1 uses `0x10`.

| Offset | Value |
|---|---|
| 0 | Write bit 0 to start a stopped lane and clear its counters. Write bit 1 to stop and release the output. |
| 1 | Read running, SRAM pending, output enabled in bits 0–2 and state in bits 7–3. |
| 2 | While stopped, configure input pin in bits 2–0, output pin within the lane in bits 4–3, initial state in bits 9–5, open-drain rule output in bit 10, paired inputs in bit 11, and the secondary pin in bits 14–12. |
| 3 | While stopped, set the initial timer in bits 7–0 and the prescaler in bits 23–8. A tick takes prescaler + 1 core clocks. An initial timer of zero disarms it. |
| 4 | Read 16-bit saturated retired and dropped counts in the lower and upper halves. |
| 5 | While stopped, configure serial actions. Bit 0 enables them, bits 3–1 select the data input, bits 6–4 select the qualifier pin, bit 7 sets its active level, bit 8 enables transmit preload on selection, bit 9 selects LSB-first, bit 10 enables framed receive, and bit 11 enables framed transmit. Select one framing mode per lane. Bit 12 enables the unframed response table, bit 13 enables feedback, and bits 23–16 hold the seed. |
| 6 | Write one TX byte. Read TX and RX counts in bits 2–0 and 5–3, followed by TX overflow, TX underrun, and RX overflow in bits 6–8. |
| 7 | Read and pop one received byte. An empty read returns zero. |
| 8–15 | While stopped, write a resident rule. The lowest matching row wins. |

The rule word takes a seven-bit key in bits 6–0, a seven-bit mask in bits 13–7, a valid bit in bit 14, and an action in bits 30–15. A zero mask bit matches either value. The key is `{event, state}`, with event codes 1 for rising, 2 for falling, and 3 for timeout.

To load the SRAM, stop both lanes and write the address to `0x20`. Write each action to `0x21`, which advances the address. Each address is `{lane, event, state}`.

An action holds the next state in bits 4–0, the output operation in bits 6–5 (keep, release, low, high), and the timer reload in bits 14–7. When bit 15 is set, the timer continues its countdown. Otherwise it reloads from the action and a zero value disarms it.

With open-drain rule output enabled, the output data stays low and rules change only whether it drives the pin. A high action releases the pin in this mode.

Paired-input mode uses event codes 1 and 2 for primary pin edges. Codes 0 and 3 report secondary rising and falling edges while the primary pin is high. Primary edges take priority. Timer expiry is disabled. Set action bit 14 to select the next state according to the secondary level at the event. The expected level is in bit 13, and bits 12–8 hold the next state on a mismatch. The engine samples the level when it issues an SRAM request.

Timer reloads use the current prescaler phase. The first tick after a reload can arrive in fewer than prescaler + 1 clocks.

Setting bit 31 of a resident rule selects serial actions. Action bits 5 and 6 then request capture and emit, respectively. Capture samples the configured data input and advances the bit index. Emit updates the output from the next indexed TX bit. The eighth capture queues a received byte and consumes one TX byte. A deselection releases output drive and discards partial-byte state. STOP also clears both four-byte FIFOs and their fault flags. Without a queued TX byte the output sends ones and a capture raises underrun. An overflow preserves the already queued bytes.

Framed receive releases the output and suppresses TX activity. While its timer runs, the lane follows timeouts and ignores input edges. To qualify a UART start bit, use operation 2 in the SRAM timeout action at its center. If the primary input is high when the timeout requests SRAM, the lane returns to its configured initial state and disarms the timer. If the input is low, the action schedules the first data capture. The receiver buffers eight captured bits and queues the byte only if the data input is high at the next timeout.

Framed transmit advances one symbol on each timeout. A loaded rule reloads the timer at the desired bit period. The lane holds the output high between frames and consumes a queued byte when it begins the stop bit. Hold the qualifier active throughout transmission.

### Sparse table loading

Both lanes must be stopped. The default remains a full load. Add `--frames` to
prefix each address/value line with opcode 3 for zero-extended bytes or 1 for
full words. Adjacent pairs share one address write. The hardware is unchanged.

* Use `--previous retained.bin` only with an exact copy of the selected bank.
  After power loss, an interrupted load or another program using that bank,
  reload in full. Patches write both bytes of each changed pair.
* Use `--commands keys.bin` only for a closed set of direct commands. Supply
  one binary byte per reachable command. Unlisted pairs retain arbitrary data,
  potentially including previous replies. There is no hardware guard. Feedback
  mode rejects this option because its keys depend on earlier responses.

| Mode 0 with CRC-8 bytes as direct data | Setup beats | First N at or below original FIFO traffic |
|---|---:|---:|
| Original full writes | 1,540 | 368 |
| Full table, mixed widths | 1,486 | 355 |
| Only keys 0–7 reachable | 122 | 14 |
| Only keys 1, 17, 33, 49 reachable | 137 | 18 |
| Identical retained table, reconfigure lane | 73 | 4 |

Counts compare against the documented FIFO cost of 68 + 4N for N ≥ 4.
Using byte writes for FIFO pin setup too saves six beats, moving the eight-key
case to 15 bytes. Run `python3 lead/test_sparse.py` for the cost and pair checks.
The dual lookup sweep patches four corrupted words, then checks every key while
the second lane computes CRC. These are traffic counts, not board measurements.

## Earlier experiments

[Layout revisions, protocol results and switching analysis](HISTORY.md)
