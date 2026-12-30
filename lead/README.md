# Autonomous Link

**Current lead** · [All candidates](../README.md#all-candidates) · [Host programming](#host-programming) · [Board demo](board/README.md) · [Layout results](link/LINK.md#verified-results)

The [verified 8×4 layout](link/LINK.md#verified-results) combines three modes.
Register `0x38` selects the engine when all engines are stopped and outputs
released. Reset selects Resident Lookahead (0). Select the [programmable
shifter](../experiments/shifter/README.md) with 1 and the [trained receiver](link/LINK.md)
with 2. Only one mode owns the pins at a time. The receiver overwrites
Resident SRAM. Reload rules and tables after switching back.

## Design philosophy

Keep time-critical replies on the chip. The host chooses the program, pin assignments and reply data. The lanes handle individual clock edges. For a command with a predictable reply, lookahead fetches the two remaining possibilities together after the seventh bit. For arbitrary payloads, use the queues and let the host service both directions in one exchange.

## Source guide

| Path | Role |
|---|---|
| [link/](link/LINK.md) | Mode selector, receiver, shared-memory reports and layout staging |
| [rtl/](rtl/) | Two lanes, shared SRAM arbitration and serial actions |
| [formal/](formal/) | FIFO bounds, SRAM arbitration and STOP properties |
| [compiler/](compiler/) | Compile named protocol rules and generate SPI, UART, I²C and 1-Wire programs |
| [lookahead_program.py](lookahead_program.py) | Compile a 256-byte response table or running CRC into host writes |
| [run.py](run.py) and [tb_rules.sv](tb_rules.sv) | Exercise pin timing, collisions, protocols and host transactions |
| [board/](board/README.md) | MicroPython loader, RP2350B demos and package verification |
| [compare_spi.py](compare_spi.py) and [clock_wires.py](clock_wires.py) | Compare matched SPI traffic and extracted clock loads |

Run commands from the repository root. The [quick start](../README.md#run-the-lead) covers both memory models.

## Shared demo coverage

| Reactive demo | Verified scope | Work left to the host |
|---|---|---|
| [RC-5 holdout](RC5.md) | Three valid frames and one missing midpoint, one lane | Poll state, group bits, reject malformed frames |
| [Autonomous receiver](link/LINK.md) | Measured period, CRC, gap and duplicate detection | Set bounds once and drain timestamped events afterward |
| [Two-rate control](DUAL_RATE.md) | Both valid packets across a rate change, both lanes | Drain FIFOs, select rate, check CRC, detect gaps and duplicates |
| Driver faults | 1-Wire reset and presence only | Full sensor and driver retry sequence remains unported |
| Low-speed USB | No verified IN-to-NAK path | Token validation and timed reply remain unported |

The RC-5 and two-rate control demos poll the lanes. Mode 2 runs the trained packet sequence without host intervention.

## Pin-event rules

Two programmable lanes observe synchronized GPIO edges and timer expiry. Each lane has eight resident rules that match its current state and event. A hit applies its action and updates state at the next clock edge. A miss goes to a shared single-port SRAM through a round-robin arbiter. Resident hits in the other lane keep executing while the lookup is in flight. The design selects one input and one output per lane. Lane 0 owns GPIOs 0–3 for output and lane 1 owns GPIOs 4–7.

An edge takes priority when it coincides with a timer expiry. A lane with an outstanding miss counts any subsequent event as dropped, including events on the retirement clock. The lane resumes with the returned state. Program each reachable SRAM miss before starting. The SRAM data and resident rule payloads survive logic reset only when the chip remains powered. Reset clears rule valid bits and releases both outputs.

## Earlier Resident seven-sink layout at 60 MHz

The [seven-sink layout](https://github.com/parzi-val/janestreet-asic/actions/runs/51410978341) passed all ten prechecks, the routed protocol suite and the RP2350 controller replay. It has zero fanout, capacitance and slew violations in all three corners and +5.982 ns setup and +0.106 ns hold slack. The same 8×4 footprint holds 0.180557 mm² of cells and SRAM. The clock power estimate fell 7.0% relative to the four-sink repair. The current `--repair` export also buffers selected six-load signals for diode headroom. See the [board guide](board/README.md) for the pinned archive.

## Gated rule storage

[Matched SPI measurements](measurements/README.md) compare six routed
layouts. Gating the 496 rule payload bits between programming writes reduced
estimated table-mode load energy from 1,164 to 729 pJ per byte. Gating the
optional shifter too brings the larger design to 799 pJ per byte. Both gated
variants passed physical checks and routed replay on their experiment branches.
These measurements predate the addition of the mode 2 receiver.

## Selectable shifter comparison

Can we add controller roles while keeping the 8×4 layout and 60 MHz clock?
The [combined branch](https://github.com/parzi-val/janestreet-asic/tree/36397fd/experiments/lookahead-controller)
passed all four workflow jobs. The host can switch engines while both are
idle and the pins are released. Resident and the shifter take turns using
the pins, so this adds protocol choices without increasing concurrency.

| 60 MHz build | Cells + SRAM | Setup | Hold | Fanout / cap / slew violations |
|---|---:|---:|---:|---:|
| [Lookahead](https://github.com/parzi-val/janestreet-asic/actions/runs/51410978341) | 0.180557 mm² | +5.982 ns | +0.106 ns | 0 / 0 / 0 |
| [Add shifter](https://github.com/parzi-val/janestreet-asic/actions/runs/51541889145) | 0.271572 mm² | +6.299 ns | +0.111 ns | 3 / 0 / 3 |
| [Buffer SRAM enables](https://github.com/parzi-val/janestreet-asic/actions/runs/51547952440) | 0.271649 mm² | +6.212 ns | +0.112 ns | 3 / 0 / 0 |
| [Allow for antenna diodes](https://github.com/parzi-val/janestreet-asic/actions/runs/51551976686) | 0.273486 mm² | +6.282 ns | +0.108 ns | 0 / 0 / 0 |

The final build uses **51.5% more occupied area** excluding filler. Both clean
layouts use one SRAM. Timing margins stayed positive in each run. The final
repair split long branches before routing so protective diodes could be added
without exceeding the fanout limit.

The routed design passed eight Lookahead trials and 29 shifter checks,
including SPI modes 0–3, I²C controller reads and switching guards.
A triggered USB NAK transmission passed at 60 MHz. Full IN token recognition
and response remain outside this test. The sparse loader, RC-5 and dual-rate host demos also passed separate
replays on the original combined netlist. The [gated comparison](measurements/README.md)
covers later physical builds. Board tests are still pending.

## Earlier four-sink repair at 60 MHz

The [buffered layout](https://github.com/parzi-val/janestreet-asic/actions/runs/51355204490) at `1477f27` passed all ten prechecks, the routed pin suite and the assembled RP2350 CRC replay. Standard cells and SRAM occupy 0.181473 mm², up 3.94% from the original response-table layout. Worst setup and hold slack are +6.132 ns and +0.106 ns. All three corners report zero fanout, capacitance and slew violations. Routing, antenna and LVS checks are clean and both power rails are connected.

The [first repair](https://github.com/parzi-val/janestreet-asic/actions/runs/51345478743) reduced the clock cluster size and enabled post-routing repair. One clock root still drove 16 loads, two SRAM outputs exceeded capacitance limits and two inputs exceeded slew limits. The second build splits the clock into four balanced branches and buffers SRAM data pins near the macro. The placement script accepts eight or sixteen root loads and stops if a new clock tree requires regrouping.

Use the manual **Resident electrical repair** workflow or add `--repair` to the Resident SRAM export with `--byte-frames --fifo-exchange`. The original layout remains reproducible without this flag. See the [board guide](board/README.md) for the pinned package and test commands.

The matched 32-byte switching test below was also repeated on the buffered netlist. FIFO produced 2,106,174 cell output transitions and table mode 2,083,261. Both exceed twice the original counts with the denser clock tree. These counts include clock buffers and omit capacitive weighting. Power needs a separate assessment before choosing the final layout.

## Autonomous response tables

### Earlier layouts

The [response-table layout](https://github.com/parzi-val/janestreet-asic/actions/runs/51295827589) at `ce088eb` passed all ten Tiny Tapeout prechecks and all eight routed table tests, including simultaneous lookups. Its timing and occupied cell area compare as follows. Each layout fits the same 8×4 tile allocation with one SRAM.

| Layout | Cells + SRAM | Setup slack | Hold slack | Fanout / capacitance / slew violations |
|---|---:|---:|---:|---:|
| [Byte frames](https://github.com/parzi-val/janestreet-asic/actions/runs/51137726708) | 0.164568 mm² | +6.120 ns | +0.119 ns | 85 / 3 / 3 |
| [Four-beat FIFO](https://github.com/parzi-val/janestreet-asic/actions/runs/51294723529) | 0.164764 mm² | +6.085 ns | +0.113 ns | 85 / 6 / 9 |
| FIFO and response tables | 0.174600 mm² | +5.877 ns | +0.108 ns | 88 / 6 / 0 |

The table layout adds 5.97% occupied cell area over FIFO. LVS matched and final routing and antenna error counts were zero. Both rails were connected in the final IR report after stripe extension. The six over-limit capacitances at the fast corner are SRAM output pins. The [board guide](board/README.md) includes the RP2350B CRC demo and replay instructions. Board timing remains unmeasured.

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

## Results

These early measurements compare the original rule engine against Reactive. For the current implementation, use the [Autonomous Link results](link/LINK.md#verified-results).

The portable RTL, IHP SRAM-backed RTL, and zero-delay mapped netlist passed the collision test at all 16 arrival phases. The lane 0 edge won against a coincident timeout, and the following edge acted on the new state one clock later. Lane 1 completed its outstanding SRAM lookup during that sequence. A separate test forced two simultaneous SRAM misses, verified their retirement order and destination, and observed one explicit same-lane drop.

The comparison sends the same 128 pulse-width-coded bits to both designs at 60 MHz. Each bit occupies `2 × half + 1` clocks. A trial passes when every output edge is present and each bit's width and cadence match the input. Reactive uses its reactive engine with the shifter idle. The comparison maps both full tops with the same cell library and one 256 × 16 SRAM each.

| Measurement | Resident rules | Reactive |
|---|---:|---:|
| Fastest error-free pulse stream in the sweep | 20.000 Mb/s | 4.615 Mb/s |
| First raw input edge to output at the matched rate | 41.664 ns | 74.996 ns |
| Mapped cell area plus SRAM | 0.0924 mm² | 0.1798 mm² |
| Known-value cell-output transitions at the matched rate | 36,883 | 236,485 |
| SRAM output bit transitions at the matched rate | 0 | 2,048 |
| Worst pre-layout max-delay slack at 60 MHz | +7.122 ns | −0.676 ns |

The table records the original pin-rule prototype before the serial actions were added. The matched rate is 60 MHz divided by 17 clocks per bit, about 3.53 Mb/s. Transition counts cover the same active trace window and count each aliased net once. They give a switching proxy for this workload. Power, clock-tree activity, wires, and internal SRAM switching require a physical analysis. Reactive’s extracted post-route timing and protocol regressions are in the [verified GitHub build](https://github.com/parzi-val/janestreet-asic/actions/runs/49086478177).

## SPI target

Two loaded rules select which clock edge captures MOSI and which edge emits MISO. SCK, MISO, MOSI, and active-low select are on GPIOs 0–3, respectively. GPIOs 4–7 remain available for the second lane. Generate the mode 0 register writes with the following command.

```sh
python3 lead/spi_program.py 0
```

Load these pairs while stopped, preload TX via register `0x06`, and start lane 0 via `0x00`. The pin bench loads the same program generator's output for modes 0–3. Each run covers 16 clock-arrival phases, full-duplex four-byte transfers, a partial-byte abort, FIFO faults, and a simultaneous lane 1 SRAM lookup. All modes passed in portable RTL, SRAM-backed RTL, and mapped functional simulation.

| Simulated SCK | Added delay each way | Worst sampled MISO setup |
|---|---:|---:|
| 10 MHz | 0 ns | 0.050 ns |
| 7.5 MHz | 5 ns | 7.549 ns |

The measured edge margin is for ideal digital models with the stated extra delay. The SPI revision maps to 0.1118 mm² including SRAM, with +4.458 ns worst pre-layout max-delay slack at 60 MHz. It retains the earlier 20 Mb/s pulse benchmark result. The SPI test uses a preloaded four-byte burst. Board-level timing remains open.

A separate continuous test transferred 32 bytes in both directions at 4.29 MHz with the same added pin delays. The simulated host drained and refilled the FIFOs as the peer clocked. It took about 1.833 µs to read and write one byte through the full-width host handshake, compared with 1.867 µs for a wire byte at that rate. The mode 0 continuous test failed at 5 MHz, where a wire byte takes 1.600 µs. The short burst results use preloaded transmit data.

### Byte-sized host frames

The optional [byte opcodes](../shared/host.md#optional-byte-transfers) shorten FIFO reads and writes. Full-width frames continue to carry configuration and status. The shared bench runs the original 4.29 MHz stream and a 7.5 MHz stream with byte access on the same build, both as 32-byte full-duplex trials with 5 ns of delay on each pin path. It also checks an interrupted write, zero extension of a full byte write, and UART echo with full-width status and byte-sized FIFO transfers.

Both memory models and the IHP-mapped netlist passed all four modes at both rates, the existing concurrent demos, and 115200-baud UART echo with byte-sized FIFO access. The simulated byte read/refill pair took 0.833 µs, compared with 1.833 µs for the full-width pair. The mapped cell and SRAM estimate was 0.121526 mm².

At the matched 4.29 MHz mode-0 setting, the same mapped chip model recorded 150,448 cell-output transitions with byte frames and 186,539 with full-width frames during the selected 32-byte transfer. This is a zero-delay switching proxy. [Layout and routed replay workflow](https://github.com/parzi-val/janestreet-asic/actions/runs/51137726708)

```sh
python3 lead/run.py --short-host
python3 evaluation/export_tt.py resident-pin-rules --sram --byte-frames
```

Pass `--short-host` when replaying a netlist built with byte-sized frames.

The 8×4 byte-frame layout at `1d7e10a` passed all ten Tiny Tapeout prechecks at 60 MHz. Extracted worst setup and hold slack were +6.120 ns and +0.119 ns. Standard cells and one SRAM occupy 0.1646 mm². LVS matched, both power rails were connected, and final routing and antenna violation counts were zero. STA reports 85 maximum-fanout, three maximum-capacitance, and three maximum-slew violations. [Byte-frame Tiny Tapeout build](https://github.com/parzi-val/janestreet-asic/actions/runs/51137726708)

The packaged netlist passed the 7.5 MHz byte-frame and 4.29 MHz full-width streams in all four SPI modes, the concurrent demos, byte-frame UART echo, 1-Wire and the 20 Mb/s pulse benchmark in zero-delay simulation. Its SHA-256 is `981b3d0be008433f63dd77d0280f3e03a2916ea4595351bb3355a6b962505f3e`.

The [RP2350 board guide](board/README.md) includes the FIFO benchmark, exact release provenance and the SPI and concurrent I²C/UART fixtures. The routed board-host model passed continuous SPI at 5 MHz and failed at 7.5 MHz. Physical board measurements are pending.

### Four-beat FIFO exchange experiment

At 7.5 MHz a peer supplies one byte every 1.067 µs. Servicing two individually addressed byte frames needs ten request toggles. The new operation returns RX data during the TX write and encodes the lane directly in the opcode. A readiness check and two data nibbles complete the four-beat transfer. The first four TX bytes are preloaded and the last four RX bytes still use ordinary byte reads.

| Mode 0, 32 bytes each way | Separate byte frames | Combined exchange |
|---|---:|---:|
| Host beats during the stream | 300 | 132 |
| Longest paired service at 5 MHz | 1.525 µs | 0.625 µs |
| 7.5 MHz with modeled RP2350 host | MISO mismatch | Pass, 0.625 µs longest pair |
| Mapped logic + one SRAM | 0.121283 mm² | 0.121905 mm² |

These are deterministic functional simulations with the updated host model. It counts synchronized SCK edges, waits for the previous byte interrupt to clear and times service from the eighth falling edge to the final reply sample. The earlier 1.49 µs estimate used a testbench byte counter and a different timing origin. The paired tests use 5 ns delay on each pin path, a 60 MHz chip, a nominal 120 MHz host and a continuous mode-0 peer. All 32 bytes in each direction, 512 clock edges, empty queues and clear FIFO fault flags must agree. The pair timing excludes four drain-only reads. At 7.5 MHz the longest service including the drains was 0.776 µs.

A second 7.5 MHz trial offset the host clock by 4.1 ns and inserted three RP2350 clock cycles before each host beat. The longest pair took 0.729 µs, and the longest service including drains took 0.913 µs. The injected stalls exercise one contention scenario. Actual DMA delays and board signal timing still need measurement.

Both RTL memory models and the zero-delay IHP mapped netlist reproduced the 5 and 7.5 MHz comparison. Using the old commands on the exchange-capable chip reproduced the 7.5 MHz failure. Both lanes passed empty-RX, full-TX, interrupted and completed exchange checks. The first mapped build exposed an unknown counter bit after synchronous reset. Directly resetting the host nibble counter from the synchronized reset signal cleared it.

Yosys 0.72 and ABC used the same typical CMOS5L libraries, 16.667 ns target and direct counter reset on each side of the area comparison. The exchange added 622 µm² of standard cells, about 0.51% including the 28,127 µm² SRAM. The [FIFO-only layout](https://github.com/parzi-val/janestreet-asic/actions/runs/51294723529) at `cd6b9bb` passed all ten prechecks and the routed pin suite. Its 60 MHz worst setup and hold slack were +6.085 ns and +0.113 ns. Routed standard cells and SRAM total 0.164764 mm². LVS matched. Final routing and antenna error counts were zero and the final power analysis reported both rails connected. The worst corner counts were 85 fanout, six capacitance and nine slew violations. The modeled host reproduced both 7.5 MHz refill timings after routing. Physical measurements are pending.

Run the exchange suite or stage the experiment for hardening from the repository root.

```sh
python3 lead/run.py --native --fifo-exchange
python3 evaluation/export_tt.py resident-pin-rules --sram --byte-frames --fifo-exchange
```

For a synthesized build, add `--netlist PATH --cell-models DIR` to the first command. To compare both service methods on one mapped chip, run `python3 lead/board/replay_board.py NETLIST CELL_MODELS OUTPUT --top tt_um_js_protocol_emulator` with and without `--exchange` using separate output directories. The baseline records a 7.5 MHz MISO mismatch as a diagnostic. Exchange mode requires both rates to pass. [Host protocol](../shared/host.md#optional-resident-fifo-exchange) · [Board setup](board/README.md)

## UART, I²C, and 1-Wire demos

Load a register program while the relevant lanes are stopped. The examples expect a 60 MHz core clock.

| Demo | Pins and scope | Checks passed with both memory models |
|---|---|---|
| `uart_program.py` | GPIO0 receives 8N1. Hold the GPIO7 qualifier high. | 9600 and 115200 baud, back-to-back frames, invalid stop bit rejection, and released RX output. |
| `uart_tx_program.py` | GPIO4 transmits 8N1 on lane 1. Hold GPIO7 high, load the program, and write `1` to `0x10` to start. Queue bytes at `0x16` as space becomes available. | 9600 and 115200 baud, four preloaded frames, idle high, and a fifth byte queued while running. |
| `i2c_program.py` | GPIO0 is SCL. GPIO1 is open-drain SDA and needs a pull-up. Load a 7-bit address and a read value. Each acknowledged byte returns that value. | 100 and 400 kHz clock settings, two programmed addresses, incorrect address and write requests rejected, repeated START, and two-byte reads. |
| `onewire_program.py` | GPIO0 is open-drain DQ and needs a pull-up. The demo responds to reset with a presence pulse. | Four resets with a resolved bus, resetting successfully again after the chip’s own presence edges. |

The four 1-Wire trials measured a presence delay of 18.340–20.374 µs and a pulse width of 119.461 µs.

## Concurrent demos

Generate the two lane programs with `concurrent_program.py`. This script and the protocol generators are included in the Tiny Tapeout export under `tools/`.

```sh
python3 lead/concurrent_program.py uart-echo --baud 115200
python3 lead/concurrent_program.py i2c-uart --address 0x42 --value 0xa7 --data 4200a5ff
```

Load each register list and write `1` to lane start registers `0x00` and `0x10`. Hold GPIO7 high to qualify UART. For echo, GPIO0 receives and GPIO4 transmits. Call `service_echo(read_register, write_register)` from the board host while both lanes run. Each successful call relays one byte between the two FIFOs over the shared nibble link.

For the second demo, GPIO0 is SCL, GPIO1 is SDA, and GPIO4 transmits the queued UART bytes. Add pull-ups for I²C as required by the board. The controller can read the configured I²C value while UART is active. The tests check actual overlap at the pins. Echo relays five bytes at 9600 and 115200 baud. The I²C fixture reads two bytes at 100 and 400 kHz while the UART fixture receives four frames at 115200 baud.

The full pin suite, including both concurrent demos at both rates, passed with the portable memory, SRAM model, and IHP-mapped netlist. The Yosys and ABC estimate is 0.121127 mm² of standard cells and one SRAM. [Integrated layout and replay workflow](https://github.com/parzi-val/janestreet-asic/actions/runs/50744031365)

## Full-width integrated layout

The 8×4 SRAM layout at `479d98e` met timing at 60 MHz and passed all ten Tiny Tapeout prechecks. Extracted worst setup and hold slack were +6.658 ns and +0.123 ns. Standard cells and SRAM occupy 0.1651 mm². LVS matched, both power rails were connected, and final routing and antenna violation counts were zero. STA reports 85 maximum-fanout, three maximum-capacitance, and two maximum-slew violations. [Integrated Tiny Tapeout build](https://github.com/parzi-val/janestreet-asic/actions/runs/50744031365)

The packaged netlist passed all pin tests in zero-delay simulation. UART echo passed at 9600 and 115200 baud. The paired demo passed with 100 and 400 kHz I²C during UART transmission at 115200 baud. The exact netlist also passed all four SPI modes, the 4.29 MHz continuous SPI tests, 1-Wire, and the 20 Mb/s pulse benchmark. Its SHA-256 is `168d06b2af51d2e415a9c55073a6cd8071a8d7d2ba21a7b51f2ebb889310231a`.

At the same 60 MHz target, the reactive edge-recovery USB build occupies 0.2565 mm² of standard cells and SRAM, with +2.258 ns worst setup slack. The integrated resident design uses about 36% less cell and SRAM area. Its concurrent tests cover UART echo and addressed I²C during UART transmit. The reactive build's USB test covers low-speed IN tokens and NAK replies. [Reactive USB verification](https://github.com/parzi-val/janestreet-asic/blob/experiment/edge-recovery-usb/experiments/edge-recovery-usb/README.md)

## Parent layout

The 8×4 SRAM layout at `777872e` passed all ten Tiny Tapeout prechecks at 60 MHz. Extracted worst setup and hold slack were +6.663 ns and +0.108 ns. Standard cells and SRAM occupy 0.1608 mm². LVS matched, both power rails were connected, and final routing and antenna violation counts were zero. STA reports 83 maximum-fanout, seven maximum-capacitance, and one maximum-slew violation. [Tiny Tapeout build](https://github.com/parzi-val/janestreet-asic/actions/runs/50336683871)

The packaged netlist passed the same zero-delay collision, pulse-stream, UART receive, single-byte I²C, 1-Wire and SPI tests. Continuous SPI passed at 4.29 MHz in all four modes. The Verilog artifact's SHA-256 is `259a2c30d427994d089c303ed4048939971551b4691294a5d48ac5ca05229192`.

## Reproduce

For the current lead, run `python3 lead/run.py --fifo-exchange --lookahead`. The commands below reproduce earlier host formats and mapped comparisons.

From the workspace root with the existing HDL image, run the portable and IHP SRAM model tests. Supply the CMOS5L `libs.ref` directory for the mapped comparison.

```sh
python3 lead/run.py
python3 lead/run.py --pdk-libs /path/to/ihp-sg13cmos5l/libs.ref
python3 lead/run.py --short-host --pdk-libs /path/to/ihp-sg13cmos5l/libs.ref
```

Use the submission artifact's Verilog and its PDK revision to replay the same pin tests on a routed build.

```sh
python3 lead/run.py \
  --netlist tt_submission/tt_um_js_protocol_emulator_resident_pin_rules.v \
  --pdk-libs /path/to/ihp-sg13cmos5l/libs.ref
```

For replay, `--cell-models` can point directly to the standard-cell Verilog directory. Use `--native` when the HDL tools are on PATH.

The runner uses the two pinned SRAM functional models from protocol CI, and writes logs, mapped netlists and waveform traces under `build/resident-pin-rules/`.

## Same-wire SPI comparison

Use the response-table [routed netlist](https://github.com/parzi-val/janestreet-asic/actions/runs/51295827589), its standard-cell models and Icarus Verilog. Both modes run on the same chip. The 32 commands are distinct, so the table can reproduce the FIFO reply sequence with a seed and one entry per preceding command. Only FIFO mode also delivers the received bytes to the host.

```sh
python3 lead/compare_spi.py \
  /path/to/tt_submission/tt_um_js_protocol_emulator_resident_pin_rules.v \
  /path/to/pdk-cells build/spi-comparison
```

| Mode 0 at 7.5 MHz | Setup beats | Live service beats | Cell output changes | SRAM output bit changes |
|---|---:|---:|---:|---:|
| Four-beat exchange | 64 | 132 | 971,456 | 0 |
| Autonomous table | 1,540 | 0 | 946,837 | 216 |

Each beat is one request/acknowledgment on the programming link. Setup includes the four initial FIFO bytes or the full table load. The common start, status and stop operations are excluded. At these frame widths a continuous N-byte FIFO stream for N ≥ 4 needs 64 + 4(N − 4) + 20 beats including setup and the four final reads. The two paths tie at 368 bytes. This is a host traffic calculation. It assumes a fixed table and does not establish a measured throughput or energy crossover.

The test checks 512 SPI edges, every reply byte and FIFO status with 5 ns added in each direction. Switching is measured from chip selection to 2 µs after the five-cycle deselect check, including the final FIFO drain. Counts are known-to-known bit changes on distinct functional gate outputs and include clock buffers. The table cuts cell output changes by 2.53% in this window. Configuration, internal SRAM activity, wire capacitance, glitches and RP2350 energy are outside the measurement.

## Earlier SPI-only builds

Both layouts passed all 10 Tiny Tapeout prechecks. Their extracted timing met the 60 MHz internal clock target across the checked corners. LVS matched, detailed routing and antenna checks reported zero violations, and both SRAM power rails were connected.

| Host interface | Cell and SRAM area | Worst setup slack | Worst hold slack | Full-duplex SPI in all four modes |
|---|---:|---:|---:|---:|
| [Full-width frames](https://github.com/parzi-val/janestreet-asic/actions/runs/49118539273) | 0.1529 mm² | +6.432 ns | +0.119 ns | 4.29 MHz |
| [Optional byte frames](https://github.com/parzi-val/janestreet-asic/actions/runs/49119333858) | 0.1512 mm² | +6.729 ns | +0.118 ns | 7.50 MHz |

The SPI column records 32-byte streams in zero-delay simulations of the delivered routed netlists, with 5 ns added on each pin path. Both also retained the 20 Mb/s pulse benchmark. The byte-frame layout still reports four SRAM input slew violations at the slow corner, six SRAM output capacitance violations, and 77 fanout violations. The full-width layout reports eight capacitance and 77 fanout violations.

## Shared coverage results

Both resident-rule SPI revisions passed the target streaming fixture in all four modes with portable and SRAM-backed storage. The full-width host sustained 4.29 MHz and the byte-frame host sustained 7.5 MHz. Both ran at a 60 MHz core clock, with a modeled 10 ns round trip on the SPI pins. The archived pulse-only revision at `578db4d` also passed the 20 Mb/s pulse sweep and the resident-rule and SRAM collision checks in both RTL models.

These archived coverage rows predate the integrated pin suite above. [Coverage matrix](../evaluation/README.md#recorded-results)

## Where the switching increase comes from

Each clock buffer and dummy load output changed exactly 4,358 times during the matched 32-byte window. The simulator counts outputs of clock balancing cells even when those pins have no routed net. These are shown separately. The last two activity columns exclude both classes of clock cells and the SRAM.

| Layout | Clock buffers | Clock transitions | Dummy transitions | Other FIFO | Other table | Clock wires, pF | Clock estimate, mW |
|---|---:|---:|---:|---:|---:|---:|---:|
| [Original](https://github.com/parzi-val/janestreet-asic/actions/runs/51295827589) | 107 | 466,306 | 274,554 | 230,596 | 205,977 | 3.248 | 1.426 |
| [First repair](https://github.com/parzi-val/janestreet-asic/actions/runs/51345478743) | 380 | 1,656,040 | 204,826 | 227,418 | 204,911 | 3.788 | 3.203 |
| [Four sinks](https://github.com/parzi-val/janestreet-asic/actions/runs/51355204490) | 384 | 1,673,472 | 204,826 | 227,876 | 204,963 | 3.858 | 3.231 |
| [Seven sinks](https://github.com/parzi-val/janestreet-asic/actions/runs/51410978341) | 290 | 1,263,820 | 605,762 | 227,886 | 205,091 | 3.769 | 3.004 |

Moving from four to seven sinks removes 94 clock buffers while adding 92 dummy loads. Raw simulated output counts therefore change little. The estimated clock power falls by 0.227 mW. The SPEF wire loads omit sink pin capacitance. Power estimates use the Clock group total in the workflow's post-route typical-corner `power.rpt` at 1.20 V and 25 °C. That report uses the flow's activity assumptions independently of our SPI traces. It provides a comparison of clock trees. Physical power and energy per byte remain unmeasured.

After running `compare_spi.py`, supply the matching routed Verilog and nominal SPEF from the same submission. The script checks the netlist hash, named buffer count, measurement window and SPEF coverage. Clock classification uses OpenROAD's `clkbuf_` and the custom `resident_clock_` instance prefixes.

```sh
python3 lead/clock_wires.py \
  /path/to/tt_submission/tt_um_js_protocol_emulator_resident_pin_rules.v \
  /path/to/tt_submission/tt_um_js_protocol_emulator_resident_pin_rules.nom.spef \
  build/spi-comparison/counts.json
```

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
