# Jane Street ASIC protocol emulator

**Current lead · [Resident + Reactive](lead/README.md)**

One 8×4 design serves two jobs. Resident makes fast, predictable decisions on individual edges. Reactive runs uploaded programs for protocols with timing recovery, checksums or error handling. The shifter can keep a second bus moving while Reactive runs.

| Register 0x38 | Engines |
|---|---|
| 0 after reset | Two Resident lanes with independent rules, queues and response tables |
| 1 | Reactive firmware and the shifter with separate pin assignments |

Stop all engines and release the pins before switching. Both modes use the same SRAM, so reload its contents after a change.

[Submission write-up](docs/submission.md) · [Frozen build](final/README.md) · [Design and register map](lead/README.md) · [Protocol compiler](lead/compiler/README.md) · [Board demo](lead/board/README.md) · [Verified layout](https://github.com/parzi-val/janestreet-asic/actions/runs/52702554854) · [All candidates](#all-candidates) · [Project structure](#project-structure)

## Why Resident + Reactive leads

The host sets policy and loads programs. The chip handles time-critical edges, including a change in serial rate while the host is busy. Each mode uses the pins differently.

1. **Keep common decisions close to the pins.** Each lane holds eight rules for the events it expects most often. A matching rule can update the output on the next core clock. Both lanes can act at once.
2. **Use the last bit to choose a reply.** [spispy](https://trmm.net/Spispy/) used this technique for address selection. After seven SPI bits, only two possible command bytes remain. The chip fetches both replies in one 16-bit memory read. The last bit selects the reply for the following byte. The same table can compute a running CRC when the previous result feeds back into the lookup.
3. **Give the host a choice.** Use the table for predictable replies or the FIFO queues for arbitrary two-way data. On the same 32-byte test, the table needed zero live host transfers and the FIFO needed 132. Each transfer is one request and acknowledgment on the programming link. Loading a full table costs 1,540 transfers with full-width writes. [Sparse loading](lead/README.md#sparse-table-loading) cuts setup to 122 for a device restricted to commands 0–7 with the example response data.

The key tradeoff is flexibility. A table consumes half of the shared SRAM per lane, bypasses that lane’s queues and requires its pin actions to fit in eight rules. Reactive and the hybrid both pass all twelve [shared demo cases](evaluation/README.md#recorded-results). The [physical comparison](lead/hybrid/README.md#physical-comparison) shows the cost of programmable recovery. It uses 41.5% more cell and memory area than Autonomous Link within the same tile allocation. The [frozen build](final/README.md) pins the verified hardware.

## What we have verified

| Check | Resident + Reactive result |
|---|---|
| Physical layout | IHP CMOS5L, 8×4 Tiny Tapeout tiles, one 256 × 16 SRAM, 0.457677 mm² of cells and SRAM |
| Timing at 60 MHz | Worst setup margin +3.118 ns and hold margin +0.118 ns across three corners |
| Physical checks | All ten Tiny Tapeout prechecks passed. Zero fanout, capacitance and slew violations. Both power rails connected |
| SPI target | All four modes at 7.5 MHz. A continuous 266-byte burst ran without host service while the other lane used SRAM |
| Concurrent operation | Addressed I²C reads at 100 and 400 kHz during 115,200 baud UART transmission |
| Autonomous receiver | Four tested rates spanning 100–400 kbaud. Reacquired 250 kbaud in 10,455 core clocks (174.25 µs) at 60 MHz after a 125 kbaud packet. Requires a break and 0x55 training. |
| Shifter | 29 routed tests including controller SPI modes 0–3, I²C reads, output ownership and triggered USB NAK transmission |
| Host-assisted tests | [RC-5](lead/RC5.md) and [two-rate serial recovery](lead/DUAL_RATE.md) at 30 and 60 MHz with active host polling |
| Other pin tests | UART receive, transmit and echo, 1-Wire reset and presence, and a 20 Mb/s pulse stream |

These results come from layout reports and simulation. **Physical board measurements are pending.** The [shared tests](evaluation/README.md#recorded-results) passed all twelve cases on both memory models. USB coverage is limited to a low-speed IN-to-NAK exchange at RTL. Ethernet remains a separate experiment.

### Interactive driver tests

[Two uploaded programs](evaluation/devices/README.md) turn the hybrid into a DHT22 sensor and a writable MDIO register bank. The Adafruit driver rejects a faulty checksum and recovers on its next read. Linux’s Clause 22 driver writes and reads back data while the programming host stays idle.

### Six new reply programs

[Three fresh agents](https://github.com/parzi-val/janestreet-asic/pull/32) wrote six programs using the ISA guide and assembler. All 46 pin traces passed on each memory model. Authors supplied their own test vectors.

### Decoder challenges

[Twenty additional profiles](evaluation/breadth/README.md) exercise the existing hardware. Nineteen listen only. The Microwire program answers EEPROM reads, the DALI decoder rejects a missing Manchester transition and the SD command monitor verifies CRC7. Several profiles cover a single command or coding pattern. Their results are separate from the twelve shared cases.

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
| [Autonomous Link](lead/link/LINK.md) | Three selectable modes sharing pins and one SRAM | Earlier lead. Autonomous reception, programmable replies and controller transfers |
| **[Resident + Reactive](lead/hybrid/README.md)** | Two selectable modes, one SRAM | [8×4 layout](lead/hybrid/README.md#physical-comparison) passed timing and precheck. Adaptive reception runs in firmware alongside the shifter. |
| [Reactive](experiments/reactive/README.md) | Timer and shifter plus a programmable edge and deadline engine | Previous lead. Adaptive serial recovery, driver faults, RC-5 and scoped USB replies |
| [Timer and shifter](experiments/shifter/README.md) | A programmable supervisor delegates timed transfers to dedicated hardware | Compact baseline with fast SPI controller bursts |
| [PRU-style core](experiments/pru/README.md) | One processor executes a 16-bit instruction stream | Firmware-defined timing, branching and fault handling |
| [Dual PIO](experiments/pio/README.md) | Two independently programmed GPIO engines | Concurrent transfers and independent pin timing |

Resident evolved through [pin rules](lead/HISTORY.md#results), [SPI streaming](lead/HISTORY.md#spi-target), byte-sized host frames, four-beat FIFO exchange and [autonomous response tables](lead/README.md#autonomous-response-tables). The [layout comparison](lead/HISTORY.md#where-the-switching-increase-comes-from) tracks physical revisions of the same architecture.

The [clock-gating experiments](lead/measurements/README.md) cut estimated routed load energy per byte by 37% for Lookahead and 55% for the combined design in the same SPI table test. Both variants passed sign-off on separate branches.

Other branches explore additional protocol roles. [Lookahead with a selectable shifter](lead/HISTORY.md#selectable-shifter-comparison) passed 8×4 sign-off and adds SPI and I²C controller roles. [Resident Controller](https://github.com/parzi-val/janestreet-asic/tree/experiment/resident-controller) adds a selectable shifter for controller roles. [Reactive with edge recovery](https://github.com/parzi-val/janestreet-asic/tree/experiment/edge-recovery-usb) integrates an edge-aligned receiver for USB experiments. The [experiment index](experiments/README.md) lists individual demos and test blocks.

## Project structure

| Path | Contents |
|---|---|
| [`lead/`](lead/) | Resident + Reactive integration, program generators, pin tests, activity analysis and board firmware |
| [`experiments/`](experiments/) | Alternative cores including [Reactive](experiments/reactive/), protocol demos, driver tests and timing experiments |
| [`shared/`](shared/) | Tiny Tapeout wrapper and [host programming interface](shared/host.md) |
| [`evaluation/`](evaluation/) | Shared fixtures, coverage reports, HDL image, Tiny Tapeout exporter and physical checks |
| [`final/`](final/) | Frozen hardware manifests and Tiny Tapeout export |
| [`docs/`](docs/) | Submission write-up, comparisons and historical drafts |
| [`.github/workflows/`](.github/workflows/) | Protocol CI and separate Resident and Reactive layout flows |
| `build/` | Generated logs, simulations and layouts, ignored by Git |

## Run the lead

From the repository root, build the HDL image once and run the full Resident suite against both memory models.

```sh
docker build --tag janestreet-asic-hdl --file evaluation/Dockerfile evaluation
python3 lead/run.py --fifo-exchange --lookahead --hybrid
python3 evaluation/coverage.py hybrid-portable hybrid-sram
```

With Icarus Verilog on your PATH, add `--native` to the second command. The third command uses Docker for the shared driver fixtures. The runner fetches pinned SRAM models. To see what the host programs, run `python3 lead/lookahead_program.py --crc8 --mode 0`. The [single-board demo](lead/board/README.md#single-board-crc-demonstration) sends `123456789` and checks for `0xf4` in the tenth reply.

For a cross-design comparison, use `python3 evaluation/coverage.py` with the HDL image. The [coverage guide](evaluation/README.md) distinguishes shared fixtures from the lead’s dedicated tests.

## Build and verify the layout

```sh
bash final/stage.sh build/hybrid-export
```

The [frozen export](final/README.md) checks 15 inputs, the source list and the public project page. The [hybrid workflow](.github/workflows/resident-electrical.yml) runs hardening, electrical checks, Tiny Tapeout precheck and routed replay on relevant pushes to main or manual dispatch. The [standalone Reactive flow](.github/workflows/tinytapeout-gds.yml) is manual. [Protocol CI](.github/workflows/protocol-ci.yml) runs on pull requests and pushes to main.
