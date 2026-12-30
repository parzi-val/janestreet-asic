# Resident + Reactive

The lead design keeps Resident's fast replies and moves adaptive reception into an uploadable program. A different program can turn the same engine into a 1-Wire sensor, RC-5 receiver or I²C target. The design shares one 256 × 16 SRAM between two modes to fit the same 8×4 tile budget as [Autonomous Link](../link/LINK.md).

| Host register 0x38 | Engines that can run together | SRAM contents |
|---|---|---|
| 0 after reset | Two [Resident lanes](../../lead/README.md#pin-event-rules) with eight rules each | Lookahead responses or CRC tables |
| 1 | [Reactive](../../experiments/reactive/README.md) and the [shifter](../../experiments/shifter/README.md) on separate pins | Reactive instructions |

A fast SPI target can answer without host intervention in mode 0. In mode 1 a sensor can hold its 1-Wire presence pulse while the shifter generates all 32 clocks of an SPI transfer. **Resident and Reactive cannot run simultaneously.** This design has no mode 2. Use the [hybrid board loader](../board/README.md#hybrid-receiver).

## Changing modes

1. Stop the active engines and release their pins. In mode 1 write STOP (2) to both 0x00 and 0x40. An SPI HALT can leave idle levels driven.
2. Write 0 or 1 to 0x38 and read it back. A busy engine, driven output or invalid value prevents the change.
3. Reload any shared memory contents you need. In mode 1 set the Reactive pin mask at 0x20 while both engines are stopped. A set bit assigns that pin to Reactive. Set the program pointer at 0x42 and stream 16-bit instructions through 0x43. The shifter has separate instruction storage.
4. Start the selected programs. After power loss, reset and reload before use.

## Receive behavior

* Recompile Resident UART RX programs to sample the center of the start bit. Old images retain their previous behavior. The 60 MHz pin test rejected 26 short pulses at 115200 baud and eight at 9600 baud on each memory model.
* [Adaptive firmware](../../experiments/reactive/examples/adaptive_link.asm) measures eight bit periods between rising edges. A constant difference between rising and falling edge delays cancels in that measurement. Seeded simulation covered 24 cases per core rate (30 and 60 MHz), including 25 ns and 33 ns rising-edge delays at 125 kbaud.
* Sequence numbers alone cannot distinguish a restart from replay. To restart at an arbitrary sequence, leave the input high for the 900 µs timeout while the receiver waits for a break. The next CRC-valid frame starts a new session. An immediate jump from 100 to 0 remains stale. A stuck-low input preserves the old sequence anchor. A long legitimate pause also clears the anchor, so gaps across that pause cannot be counted. The first valid packet after losing an anchor may be an exact duplicate. Updated firmware marks it as tag 9 (new session packet) in place of tag 2, leaving the delivery decision to the host.

## Reproduction

From the repository root, use Docker for the shared peer and driver tests. The compiler fixtures below use native Icarus Verilog. The formal checks need Yosys.

```sh
docker build --tag janestreet-asic-hdl --file evaluation/Dockerfile evaluation
python3 evaluation/coverage.py hybrid-portable hybrid-sram
python3 lead/run.py --hybrid --fifo-exchange --lookahead
python3 -m lead.compiler.test_pins --hybrid --models build/sram-models
bash lead/formal/run.sh
```

[All 12 shared cases](https://github.com/parzi-val/janestreet-asic/actions/runs/52562854508) passed on both memory models, including the Arduino and DallasTemperature drivers. The USB case covers a low-speed IN-to-NAK exchange only. All 23 compiler pin cases passed on each memory model. The SPI target stream passed modes 0–3 at approximately 7.5 MHz with a modeled 5 ns delay each way. These are simulation results. The [formal checks](../../lead/formal/README.md) cover Resident control including FIFO bounds and SRAM grants. They exclude mode switching, firmware and electrical timing.

[Additional firmware tests](../../evaluation/breadth/README.md) cover twenty scoped profiles using the same RTL, including an active Microwire reply and DALI, DMX512 and LIN decoders.

## Interactive driver tests

[Two uploaded programs](../../evaluation/devices/README.md) turn the hybrid into a DHT22 sensor and a writable MDIO register bank. The Adafruit driver rejects a faulty checksum and recovers on its next read. Linux’s Clause 22 driver writes and reads back data while the programming host stays idle.

## Physical comparison

Both designs use 8×4 IHP CMOS5L tiles and one 256 × 16 SRAM. Area here counts standard cells plus the memory macro. The tile footprint stays fixed.

| Routed design | Occupied area | Setup margin at 60 MHz | Hold margin | Fanout violations | Tiny Tapeout precheck |
|---|---:|---:|---:|---:|---|
| [Autonomous Link](https://github.com/parzi-val/janestreet-asic/actions/runs/52477017719) | 0.323335 mm² | +5.482 ns | +0.108 ns | 0 | Pass |
| [Hybrid 5ac7cf3](https://github.com/parzi-val/janestreet-asic/actions/runs/52562849254) | 0.449371 mm² | +3.540 ns | +0.115 ns | 9 | Pass |
| [Hybrid f7b0b44](https://github.com/parzi-val/janestreet-asic/actions/runs/52572751065) | 0.453061 mm² | +3.152 ns | +0.115 ns | 1 | Pass |
| [Hybrid 930b5ff](https://github.com/parzi-val/janestreet-asic/actions/runs/52702554854) | 0.457677 mm² | +3.118 ns | +0.118 ns | 0 | Pass |

The hybrid spends 41.5% more cell and SRAM area than Autonomous Link to put protocol policy in firmware. Its setup margin falls by 2.364 ns. No power measurement follows from the area difference.

The first route overloaded eight clock branches. A ninth signal gained nine antenna diodes after routing. Splitting intermediate clock branches and separating distant receivers left one buffer driving five receivers and three diodes. Extending the same buffering policy to `buf_2` cells cleared that last violation. The maximum remains seven loads. The second route also exceeded the routed replay time budget. The third run extended both the job and individual simulation timeouts.

The [physical workflow](../../.github/workflows/resident-electrical.yml) stages the experiment with `lead/link/stage.py --hybrid`. Revision `930b5ff` passed electrical checks across three corners, rail connectivity, LVS, routing and Tiny Tapeout precheck.

[Post-route functional replay](https://github.com/parzi-val/janestreet-asic/actions/runs/52702554854/job/163122024040) passed the Resident and shifter suites, including the four 7.5 MHz SPI target modes and both UART glitch tests. All ten Reactive firmware scenarios passed at each of 30 and 60 MHz, including the overflow case. This is zero-delay netlist simulation with timing checked separately. The full twelve-case matrix, including the external driver fixtures, ran at RTL. There are no silicon measurements.
