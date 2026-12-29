# Resident + Reactive

This experiment keeps Resident's fast replies and moves adaptive reception into an uploadable program. A different program can turn the same engine into a 1-Wire sensor, RC-5 receiver or I²C target. The experiment shares one 256 × 16 SRAM between two modes to fit the same 8×4 tile budget as [Autonomous Link](../../lead/README.md).

| Host register 0x38 | Engines that can run together | SRAM contents |
|---|---|---|
| 0 after reset | Two [Resident lanes](../../lead/README.md#pin-event-rules) with eight rules each | Lookahead responses or CRC tables |
| 1 | [Reactive](../reactive/README.md) and the [shifter](../shifter/README.md) on separate pins | Reactive instructions |

A fast SPI target can answer without host intervention in mode 0. In mode 1 a sensor can hold its 1-Wire presence pulse while the shifter generates all 32 clocks of an SPI transfer. **Resident and Reactive cannot run simultaneously.** This design has no mode 2. The Autonomous Link board demo needs a different loader.

## Changing modes

1. Stop the active engines and release their pins. In mode 1 write STOP (2) to both 0x00 and 0x40. An SPI HALT can leave idle levels driven.
2. Write 0 or 1 to 0x38 and read it back. A busy engine, driven output or invalid value prevents the change.
3. Reload any shared memory contents you need. In mode 1 set the Reactive pin mask at 0x20 while both engines are stopped. A set bit assigns that pin to Reactive. Set the program pointer at 0x42 and stream 16-bit instructions through 0x43. The shifter has separate instruction storage.
4. Start the selected programs. After power loss, reset and reload before use.

## Receive behavior

* Recompile Resident UART RX programs to sample the center of the start bit. Old images retain their previous behavior. The 60 MHz pin test rejected 26 short pulses at 115200 baud and eight at 9600 baud on each memory model.
* [Adaptive firmware](../reactive/examples/adaptive_link.asm) measures eight bit periods between rising edges. A constant difference between rising and falling edge delays cancels in that measurement. Seeded simulation covered 24 cases per core rate (30 and 60 MHz), including 25 ns and 33 ns rising-edge delays at 125 kbaud.
* Sequence numbers alone cannot distinguish a restart from replay. To restart at an arbitrary sequence, leave the input high for the 900 µs timeout while the receiver waits for a break. The next CRC-valid frame starts a new session. An immediate jump from 100 to 0 remains stale. A stuck-low input preserves the old sequence anchor. A long legitimate pause also clears the anchor, so gaps across that pause cannot be counted.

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

The [physical workflow](https://github.com/parzi-val/janestreet-asic/actions/runs/52562849254) stages this variant with `lead/link/stage.py --hybrid`. Check the hardening, electrical, Tiny Tapeout precheck and routed replay jobs separately. The verified Autonomous Link area and timing figures apply only to that earlier layout.
