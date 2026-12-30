# Jane Street ASIC protocol emulator

**Current lead · [Autonomous Link](lead/README.md)**

**Experimental challenger · [Resident + Reactive](experiments/resident-reactive/README.md)** shares one SRAM between fast replies and programmable protocol handling. The three-mode description and layout figures below refer to the verified Autonomous Link revision.

Autonomous Link is a reprogrammable protocol emulator. The host selects one of three modes after reset.

| Mode | What runs on the chip |
|---|---|
| 0 · [Resident Lookahead](lead/README.md#pin-event-rules) | Two programmable lanes for concurrent targets, response tables and CRC |
| 1 · [Shifter](experiments/shifter/README.md) | A programmable controller for timed transfers including SPI and I²C |
| 2 · [Autonomous receiver](lead/link/LINK.md) | A trained serial link with rate recovery, CRC checking and sequence-gap reports |

Switch only while idle with pins released. Mode 2 reuses the response-table SRAM. Reload tables after leaving it.

[Design and register map](lead/README.md) · [Protocol compiler](lead/compiler/README.md) · [Board demo](lead/board/README.md) · [Verified layout](https://github.com/parzi-val/janestreet-asic/actions/runs/52477017719) · [All candidates](#all-candidates) · [Project structure](#project-structure)

## Why Autonomous Link leads

The host sets policy and loads programs. The chip handles time-critical edges, including a change in serial rate while the host is busy. Each mode uses the pins differently.

1. **Keep common decisions close to the pins.** Each lane holds eight rules for the events it expects most often. A matching rule can update the output on the next core clock. Both lanes can act at once.
2. **Use the last bit to choose a reply.** After seven SPI bits, only two possible command bytes remain. The chip fetches both replies in one 16-bit memory read. The last bit selects the reply for the following byte. The same table can compute a running CRC when the previous result feeds back into the lookup.
3. **Give the host a choice.** Use the table for predictable replies or the FIFO queues for arbitrary two-way data. On the same 32-byte test, the table needed zero live host transfers and the FIFO needed 132. Each transfer is one request and acknowledgment on the programming link. Loading a full table costs 1,540 transfers with full-width writes. [Sparse loading](lead/README.md#sparse-table-loading) cuts setup to 122 for a device restricted to commands 0–7 with the example response data.

The key tradeoff is flexibility. A table consumes half of the shared SRAM per lane, bypasses that lane’s queues and requires its pin actions to fit in eight rules. Reactive and the experimental hybrid both pass all twelve [shared demo cases](evaluation/README.md#recorded-results). The lead keeps Resident’s two concurrent lanes and adds controller roles and independent recovery in separate modes. The final submission is still open.

## What we have verified

| Check | Autonomous Link result |
|---|---|
| Physical layout | IHP CMOS5L, 8×4 Tiny Tapeout tiles, one 256 × 16 SRAM, 0.323335 mm² of cells and SRAM |
| Timing at 60 MHz | Worst setup margin +5.482 ns and hold margin +0.108 ns across three corners |
| Physical checks | All ten Tiny Tapeout prechecks passed. Zero fanout, capacitance and slew violations. Both power rails connected |
| SPI target | All four modes at 7.5 MHz. A continuous 266-byte burst ran without host service while the other lane used SRAM |
| Concurrent operation | Addressed I²C reads at 100 and 400 kHz during 115,200 baud UART transmission |
| Autonomous receiver | Four tested rates spanning 100–400 kbaud. Reacquired 250 kbaud in 170.2 µs at 60 MHz after a 125 kbaud packet. Requires a break and 0x55 training. |
| Shifter | 29 routed tests including controller SPI modes 0–3, I²C reads, output ownership and triggered USB NAK transmission |
| Host-assisted tests | [RC-5](lead/RC5.md) and [two-rate serial recovery](lead/DUAL_RATE.md) at 30 and 60 MHz with active host polling |
| Other pin tests | UART receive, transmit and echo, 1-Wire reset and presence, and a 20 Mb/s pulse stream |

These results come from layout reports and simulation. **Physical board measurements are pending.** USB token recognition and Ethernet remain outside the signed design’s verified scope.

The [RP2350B receiver self-test](lead/board/README.md) produced all eight expected reports with zero drops in a replay of the assembled transmitter against the routed chip. The [corrected receiver](lead/link/LINK.md#receiver-boundary-revision) finishes publishing a verified packet after STOP and preserves silence alerts after malformed training. Both cases passed routed replay at 30 and 60 MHz.

## Separate protocol experiments

The [physical comparison](docs/link-layout-results.md) covers USB, Ethernet and shared CRC logic. The [five-mode prototype](https://github.com/parzi-val/janestreet-asic/actions/runs/52500909332) passed electrical checks, precheck and routed replay in 8×4 tiles. It remains on a separate branch. Both layouts have [known input limitations](docs/link-layout-results.md#input-robustness) involving UART glitches, asymmetric training edges and transmitter restarts.

| Experiment | Simulation evidence | Still open |
|---|---|---|
| [Low-speed USB responder](https://github.com/parzi-val/janestreet-asic/tree/85fb9ad/experiments/autonomous-usb) | 3,072 tokens across two memory builds, 384 expected NAKs and 1,920 malformed requests rejected | Electrical sign-off, enumeration and host testing |
| [10 Mb/s Ethernet](https://github.com/parzi-val/janestreet-asic/tree/5860f01/experiments/ethernet-10base-t) | 48 standalone receive timing cases. Combined routed replay passed the 512-byte limit and recovery after a 513-byte frame | Cable testing and peer interoperability |

## All candidates

The five architecture families below are available on `main`. A multi-agent system developed the original three prototypes independently. The [original comparison](docs/original-comparison.md) records their area, timing and protocol results.

| Candidate | Approach | What to explore |
|---|---|---|
| **[Autonomous Link](lead/README.md)** | Three selectable modes sharing pins and one SRAM | Current lead. Autonomous reception, programmable replies and controller transfers |
| [Resident + Reactive](experiments/resident-reactive/README.md) | Two selectable modes, one SRAM | [8×4 layout](experiments/resident-reactive/README.md#physical-comparison) passed timing and precheck. Adaptive reception runs in firmware alongside the shifter. |
| [Reactive](experiments/reactive/README.md) | Timer and shifter plus a programmable edge and deadline engine | Previous lead. Adaptive serial recovery, driver faults, RC-5 and scoped USB replies |
| [Timer and shifter](experiments/shifter/README.md) | A programmable supervisor delegates timed transfers to dedicated hardware | Compact baseline with fast SPI controller bursts |
| [PRU-style core](experiments/pru/README.md) | One processor executes a 16-bit instruction stream | Firmware-defined timing, branching and fault handling |
| [Dual PIO](experiments/pio/README.md) | Two independently programmed GPIO engines | Concurrent transfers and independent pin timing |

Resident evolved through [pin rules](lead/README.md#results), [SPI streaming](lead/README.md#spi-target), byte-sized host frames, four-beat FIFO exchange and [autonomous response tables](lead/README.md#autonomous-response-tables). The [layout comparison](lead/README.md#where-the-switching-increase-comes-from) tracks physical revisions of the same architecture.

The [clock-gating experiments](lead/measurements/README.md) cut estimated routed load energy per byte by 37% for Lookahead and 55% for the combined design in the same SPI table test. Both variants passed sign-off on separate branches.

Other branches explore additional protocol roles. [Lookahead with a selectable shifter](lead/README.md#selectable-shifter-comparison) passed 8×4 sign-off and adds SPI and I²C controller roles. [Resident Controller](https://github.com/parzi-val/janestreet-asic/tree/experiment/resident-controller) adds a selectable shifter for controller roles. [Reactive with edge recovery](https://github.com/parzi-val/janestreet-asic/tree/experiment/edge-recovery-usb) integrates an edge-aligned receiver for USB experiments. The [experiment index](experiments/README.md) lists individual demos and test blocks.

## Project structure

| Path | Contents |
|---|---|
| [`lead/`](lead/) | Autonomous Link RTL, program generators, pin tests, activity analysis and board firmware |
| [`experiments/`](experiments/) | Alternative cores including [Reactive](experiments/reactive/), protocol demos, driver tests and timing experiments |
| [`shared/`](shared/) | Tiny Tapeout wrapper and [host programming interface](shared/host.md) |
| [`evaluation/`](evaluation/) | Shared fixtures, coverage reports, HDL image, Tiny Tapeout exporter and physical checks |
| [`docs/`](docs/) | Historical comparisons, shifter sign-off and the earlier Reactive draft |
| [`.github/workflows/`](.github/workflows/) | Protocol CI and separate Resident and Reactive layout flows |
| `build/` | Generated logs, simulations and layouts, ignored by Git |

## Run the lead

From the repository root, build the HDL image once and run the full Resident suite against both memory models.

```sh
docker build --tag janestreet-asic-hdl --file evaluation/Dockerfile evaluation
python3 lead/run.py --fifo-exchange --lookahead --controller
evaluation/hdl bash lead/link/test_link.sh
```

With Icarus Verilog on your PATH, add `--native` to the second command and run the third without the `evaluation/hdl` prefix. Skip the Docker build in that case. The runner fetches pinned SRAM models. To see what the host programs, run `python3 lead/lookahead_program.py --crc8 --mode 0`. The [single-board demo](lead/board/README.md#single-board-crc-demonstration) sends `123456789` and checks for `0xf4` in the tenth reply.

For a cross-design comparison, use `python3 evaluation/coverage.py` with the HDL image. The [coverage guide](evaluation/README.md) distinguishes shared fixtures from the lead’s dedicated tests.

## Build and verify the layout

```sh
python3 evaluation/export_tt.py resident-pin-rules --sram --byte-frames \
  --fifo-exchange --repair --author 'Your name' --output build/autonomous-link
python3 lead/link/stage.py build/autonomous-link
```

Run both commands. The first creates the Resident project. The second adds the receiver, shifter and mode selector. The exporter keeps the ID `resident-pin-rules` so existing netlists and board tools keep working. The [Resident workflow](.github/workflows/resident-electrical.yml) runs hardening, electrical checks, Tiny Tapeout precheck and routed replay when started manually. The [board guide](lead/board/README.md#reproduce-the-simulation-and-archive) explains how to reproduce the pinned package.

[Protocol CI](.github/workflows/protocol-ci.yml) runs on pull requests and pushes to `main`. The separate [Reactive GDS workflow](.github/workflows/tinytapeout-gds.yml) checks the previous design when its inputs change. Its green check applies to Reactive. Use the Resident workflow for lead layout evidence.
