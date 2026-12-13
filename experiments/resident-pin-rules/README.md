# Resident pin-event rules

Two programmable lanes observe synchronized GPIO edges and timer expiry. Each lane has eight resident rules that match its current state and event. A hit applies its action and updates state at the next clock edge. A miss goes to a shared single-port SRAM through a round-robin arbiter. Resident hits in the other lane keep executing while the lookup is in flight. The prototype selects one input and one output per lane. Lane 0 owns GPIOs 0–3 for output and lane 1 owns GPIOs 4–7.

An edge takes priority when it coincides with a timer expiry. A lane with an outstanding miss counts any subsequent event as dropped, including events on the retirement clock. The lane resumes with the returned state. Program each reachable SRAM miss before starting. The SRAM data and resident rule payloads survive logic reset only when the chip remains powered. Reset clears rule valid bits and releases both outputs.

## Host programming

Use the [shared nibble handshake](../../shared/host.md). Lane 0 uses base `0x00` and lane 1 uses `0x10`.

| Offset | Value |
|---|---|
| 0 | Write bit 0 to start a stopped lane and clear its counters. Write bit 1 to stop and release the output. |
| 1 | Read running, SRAM pending, output enabled in bits 0–2 and state in bits 7–3. |
| 2 | While stopped, configure input pin in bits 2–0, output pin within the lane in bits 4–3, and initial state in bits 9–5. |
| 3 | While stopped, set the initial timer in clocks. Zero disables the timer. |
| 4 | Read 16-bit saturated retired and dropped counts in the lower and upper halves. |
| 5 | While stopped, configure serial actions. Bit 0 enables them, bits 3–1 select the data input, bits 6–4 select the qualifier pin, bit 7 sets its active level, bit 8 enables transmit preload on selection, and bit 9 selects LSB-first. |
| 6 | Write one TX byte. Read TX and RX counts in bits 2–0 and 5–3, followed by TX overflow, TX underrun, and RX overflow in bits 6–8. |
| 7 | Read and pop one received byte. An empty read returns zero. |
| 8–15 | While stopped, write a resident rule. The lowest matching row wins. |

The rule word takes a seven-bit key in bits 6–0, a seven-bit mask in bits 13–7, a valid bit in bit 14, and an action in bits 30–15. A zero mask bit matches either value. The key is `{event, state}`, with event codes 1 for rising, 2 for falling, and 3 for timeout.

To load the SRAM, stop both lanes and write the address to `0x20`. Write each action to `0x21`, which advances the address. Each address is `{lane, event, state}`.

An action holds the next state in bits 4–0, the output operation in bits 6–5 (keep, release, low, high), and the timer reload in bits 14–7. When bit 15 is set, the timer continues its countdown. Otherwise it reloads from the action and a zero value disarms it.

Setting bit 31 of a resident rule selects serial actions. Action bits 5 and 6 then request capture and emit, respectively. Capture samples the configured data input and advances the bit index. Emit updates the output from the next indexed TX bit. The eighth capture queues a received byte and consumes one TX byte. A deselection releases output drive and discards partial-byte state. STOP also clears both four-byte FIFOs and their fault flags. Without a queued TX byte the output sends ones and a capture raises underrun. An overflow preserves the already queued bytes.

## Results

The portable RTL, IHP SRAM-backed RTL, and zero-delay mapped netlist passed the collision test at all 16 arrival phases. The lane 0 edge won against a coincident timeout, and the following edge acted on the new state one clock later. Lane 1 completed its outstanding SRAM lookup during that sequence. A separate test forced two simultaneous SRAM misses, verified their retirement order and destination, and observed one explicit same-lane drop.

The comparison sends the same 128 pulse-width-coded bits to both designs at 60 MHz. Each bit occupies `2 × half + 1` clocks. A trial passes when every output edge is present and each bit's width and cadence match the input. The incumbent uses its reactive engine with the shifter idle. The comparison maps both full tops with the same cell library and one 256 × 16 SRAM each.

| Measurement | Resident rules | Incumbent |
|---|---:|---:|
| Fastest error-free pulse stream in the sweep | 20.000 Mb/s | 4.615 Mb/s |
| First raw input edge to output at the matched rate | 41.664 ns | 74.996 ns |
| Mapped cell area plus SRAM | 0.0924 mm² | 0.1798 mm² |
| Known-value cell-output transitions at the matched rate | 36,883 | 236,485 |
| SRAM output bit transitions at the matched rate | 0 | 2,048 |
| Worst pre-layout max-delay slack at 60 MHz | +7.122 ns | −0.676 ns |

The table records the original pin-rule prototype before the serial actions were added. The matched rate is 60 MHz divided by 17 clocks per bit, about 3.53 Mb/s. Transition counts cover the same active trace window and count each aliased net once. They give a switching proxy for this workload. Power, clock-tree activity, wires, and internal SRAM switching require a physical analysis. The incumbent's extracted post-route timing and protocol regressions are in the [verified GitHub build](https://github.com/parzi-val/janestreet-asic/actions/runs/49086478177).

## SPI target

Two loaded rules select which clock edge captures MOSI and which edge emits MISO. SCK, MISO, MOSI, and active-low select are on GPIOs 0–3, respectively. GPIOs 4–7 remain available for the second lane. Generate the mode 0 register writes with the following command.

```sh
python3 experiments/resident-pin-rules/spi_program.py 0
```

Load these pairs while stopped, preload TX via register `0x06`, and start lane 0 via `0x00`. The pin bench loads the same program generator's output for modes 0–3. Each run covers 16 clock-arrival phases, full-duplex four-byte transfers, a partial-byte abort, FIFO faults, and a simultaneous lane 1 SRAM lookup. All modes passed in portable RTL, SRAM-backed RTL, and mapped functional simulation.

| Simulated SCK | Added delay each way | Worst sampled MISO setup |
|---|---:|---:|
| 10 MHz | 0 ns | 0.050 ns |
| 7.5 MHz | 5 ns | 7.549 ns |

The measured edge margin is for ideal digital models with the stated extra delay. The serial revision maps to 0.1118 mm² including SRAM, with +4.458 ns worst pre-layout max-delay slack at 60 MHz. It retains the earlier 20 Mb/s pulse benchmark result. The SPI test uses a preloaded four-byte burst. UART, I²C, and board-level timing are open for this engine.

A separate continuous test transferred 32 bytes in both directions at 4.29 MHz with the same added pin delays. The simulated host drained and refilled the FIFOs as the peer clocked. It took about 1.833 µs to read and write one byte through the full-width host handshake, compared with 1.867 µs for a wire byte at that rate. The mode 0 continuous test failed at 5 MHz, where a wire byte takes 1.600 µs. The short burst results use preloaded transmit data.

## Byte-sized host frames

The optional [byte opcodes](../../shared/host.md#optional-byte-transfers) cut the simulated host read-and-refill pair to 0.833 µs. A 7.5 MHz wire byte occupies 1.067 µs. The portable RTL, SRAM-backed RTL, and mapped-gate tests all streamed 32 full-duplex bytes at that clock in all four SPI modes with 5 ns added per pin path. They mix full-width configuration and status with byte-sized FIFO accesses, and check that an interrupted byte write commits no data. The same pre-layout mapping estimated a 461 µm² increase in cell area. At the matched 4.29 MHz rate, the byte frames reduced observed cell-output transitions from 169,579 to 135,009 over the same selected transaction. Actual sustained board throughput depends on the host's handshake service time.

## Routed builds

Both layouts passed all 10 Tiny Tapeout prechecks. Their extracted timing met the 60 MHz internal clock target across the checked corners. LVS matched, detailed routing and antenna checks reported zero violations, and both SRAM power rails were connected.

| Host interface | Cell and SRAM area | Worst setup slack | Worst hold slack | Full-duplex SPI in all four modes |
|---|---:|---:|---:|---:|
| [Full-width frames](https://github.com/parzi-val/janestreet-asic/actions/runs/49118539273) | 0.1529 mm² | +6.432 ns | +0.119 ns | 4.29 MHz |
| [Optional byte frames](https://github.com/parzi-val/janestreet-asic/actions/runs/49119333858) | 0.1512 mm² | +6.729 ns | +0.118 ns | 7.50 MHz |

The SPI column records 32-byte streams in zero-delay simulations of the delivered routed netlists, with 5 ns added on each pin path. Both also retained the 20 Mb/s pulse benchmark. The byte-frame layout still reports four SRAM input slew violations at the slow corner, six SRAM output capacitance violations, and 77 fanout violations. The full-width layout reports eight capacitance and 77 fanout violations.

## Shared coverage results

Both resident-rule SPI revisions passed the target streaming fixture in all four modes with portable and SRAM-backed storage. The full-width host sustained 4.29 MHz and the byte-frame host sustained 7.5 MHz. Both ran at a 60 MHz core clock, with a modeled 10 ns round trip on the SPI pins. The archived pulse-only revision at `578db4d` also passed the 20 Mb/s pulse sweep and the resident-rule and SRAM collision checks in both RTL models.

UART, SPI controller, I²C controller and target, adaptive serial, 1-Wire and driver faults, RC-5, and the low-speed USB reply remain unported for the resident engine. [Coverage matrix](../../evaluation/README.md#recorded-results)

## Reproduce

From the workspace root with the existing HDL image, run the portable and IHP SRAM model tests. Supply the CMOS5L `libs.ref` directory for the mapped comparison.

```sh
python3 experiments/resident-pin-rules/run.py
python3 experiments/resident-pin-rules/run.py --pdk-libs /path/to/ihp-sg13cmos5l/libs.ref
python3 experiments/resident-pin-rules/run.py --short-host --pdk-libs /path/to/ihp-sg13cmos5l/libs.ref
```

The runner uses the two pinned SRAM functional models from protocol CI, and writes logs, mapped netlists and waveform traces under `build/resident-pin-rules/`.

Use `--netlist PATH` with `--pdk-libs` to repeat the functional pin tests on an unpowered routed Verilog netlist. Put the netlist inside the workspace and keep its top module name as its filename prefix. Include `--short-host` for a layout built with byte frames.
