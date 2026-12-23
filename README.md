# Jane Street protocol emulator prototypes

A multi-agent system implemented the original candidates independently. Each candidate has writable on-chip program memory, a Python assembler, protocol firmware, and a common [Tiny Tapeout host link](shared/host.md).

## Original three-way comparison

The **timer and shifter** led the initial comparison. It passed the same baseline as the other designs in 45% of the PRU's mapped cell area. Its firmware configures pin routing, clock and sample phases, electrical mode, bit order, and framing. An independent two-word framed link on GPIOs 5–7 exercised those controls outside the UART, SPI, and I²C fixtures.

| Rank | Candidate | IHP cell area | Slow-corner slack at 60 MHz | Four-byte SPI at 60 MHz |
|---|---|---:|---:|---|
| 1 | [Timer and shifter](experiments/shifter/README.md) | 0.071 mm² | +3.597 ns | 387 cycles at the common 5 MHz setting. Gapless 10 MHz also passed. |
| 2 | [Single PRU-style core](experiments/pru/README.md) | 0.157 mm² | +4.566 ns | 388 cycles with six clocks per half-period in all four modes. |
| 3 | [Dual PIO engines](experiments/pio/README.md) | 0.291 mm² | −9.394 ns | 411 cycles with six to eleven clocks between adjacent edges. |

Area is the sum of mapped IHP standard cells including the host wrapper. The timing estimates use OpenSTA with ideal clocks, no routed wire parasitics, and a 16.667 ns period. The dual PIO result includes a high-fanout synchronized reset path. Placement, clock and reset tree implementation, routing, and extracted timing can change these results.

- **Shared checks.** All 108 runs passed across 30 MHz and 60 MHz firmware settings, RTL and zero-delay mapped gates. Each candidate passed UART TX and RX, SPI modes 0–3 with full-duplex payload checking, an I²C combined read with clock stretching, an address NACK, and a separate firmware-only extension. Test data entered through the normal host link. The bench observes the external GPIO pins.
- **Shifter performance.** All four modes passed a four-byte SPI burst at 10 MHz with a 60 MHz core on RTL and mapped gates. At 15 MHz the clock toggled, but received bytes were wrong with the modeled peer and two-stage input synchronizer. The test preloaded four TX bytes. The shifter's separate tests streamed 12 bytes with a concurrently serviced register interface, verified FIFO faults, and verified host STOP during a stuck SCL wait. The design has no autonomous wait timeout.
- **PRU flexibility.** The single CPU handled a new edge-triggered 12-cycle pulse program using its GPIO, branch, and wait instructions. Tested pin-to-pin response was 4.1–5.9 core periods over eight arrival phases. The SPI firmware fits in 84 of 96 words and keeps the wire clock continuous across the four prequeued bytes. I²C firmware provides a bounded stretch timeout.
- **PIO concurrency.** The same pulse workload held 3.1–3.9 core periods from the input edge to the output transition while the other lane was blocked on an empty FIFO. The blocked lane resumed correctly when given a byte. The candidate is the option to pursue if simultaneous protocol timing or armed edge response is the main demo. The staged PIO project uses 30 MHz as its initial physical target.

The Tiny Tapeout support tool accepted all three 8×4 configurations and their top-level ports. The mapped-gate simulations use the IHP logical models with a local zero-delay alias for timing-check outputs that Icarus does not drive. The three-way comparison covers pre-layout behavior. The original shifter also has a [routed 60 MHz layout and verification report](docs/shifter-signoff.md).

## Current lead

[Resident Lookahead](experiments/resident-pin-rules/README.md) has two programmable lanes sharing one SRAM. A lane can stream arbitrary data through FIFOs or use a programmable table to answer SPI commands and calculate a running CRC. The [60 MHz layout](https://github.com/parzi-val/janestreet-asic/actions/runs/51410978341) passed all ten Tiny Tapeout prechecks. Functional routed tests passed 266 continuous bytes at 7.5 MHz without host service. The buffered layout cleared all reported fanout, capacitance and slew violations at three corners. Physical board measurements are pending. See the [single-board demo](experiments/resident-pin-rules/board/README.md).

## Reactive candidate

The [reactive candidate](reactive/README.md) keeps the shifter and adds a programmable edge and deadline engine. It can run a timing-sensitive target on separate GPIOs while the shifter handles a steady transfer. Its serial example reacquires bit timing after a rate change, rejects malformed and corrupt frames, and reports gaps in verified packet sequence numbers. The 1-Wire example lets an unchanged driver exercise both a nominal DS18B20 transaction and a deliberately wrong checksum.

## Compare protocol and demo coverage

Run `python3 evaluation/coverage.py` after building the HDL image. It runs the common UART, SPI and I²C cases and the available extended demo fixtures. To evaluate a new design, register its firmware port and reuse the same protocol peer and checks. Results distinguish a passing test, a failed attempt, and a fixture awaiting a firmware port. [Coverage runner and adapters](evaluation/README.md)

## Reproduce

```sh
docker build --tag janestreet-asic-hdl --file evaluation/Dockerfile evaluation
python3 evaluation/run.py --mapped
```

The runner uses Icarus Verilog, Yosys, and OpenSTA through Docker. For a local installation, pass `--hdl ''`. The default run uses both clock settings. The `--mapped` run downloads standard-cell Liberty and simulation files from a [pinned IHP Open PDK revision](https://github.com/IHP-GmbH/IHP-Open-PDK/tree/1deb10be0fc4dcf7e0e96db6dc8cf40b1f51b838) and leaves logs and mapped netlists in `build/evaluation/`. The SPI speed sweep uses `first 3` and `second 3` in a copy of each shifter SPI fixture for 10 MHz, or two clocks in each phase for 15 MHz. Load those assembled images into the same 60 MHz pin bench with `+trial=spi`, `+mode=<0–3>`, and `+program=<hex file>`.

```sh
experiments/pio/tests/run.sh
HDL_RUNNER="$PWD/evaluation/hdl" bash experiments/pru/tests/run.sh
make -C experiments/shifter test HDL=../../evaluation/hdl
make -C experiments/shifter test HDL=../../evaluation/hdl CLOCK_HZ=30000000
```

## Continuous integration

The [Protocol tests workflow](.github/workflows/protocol-ci.yml) runs on pull requests and pushes to `main`. It exercises the shared shifter and reactive pin suites, RC-5, and the stock OneWire driver at 30 and 60 MHz with both program stores. The SRAM job fetches the two functional models from the PDK revision used for the routed layout.

After building the HDL image, run the same commands locally.

```sh
bash evaluation/run_ci.sh portable
bash evaluation/run_ci.sh sram
```

The workflow uploads the command logs.

The [Tiny Tapeout GDS workflow](.github/workflows/tinytapeout-gds.yml) stages the 8×4 reactive SRAM design at 60 MHz, hardens it with the official `ttihp27a` action, and runs the shuttle precheck on the resulting `tt_submission` artifact. It runs when the physical design inputs change and can also be started manually. Download `GDS_logs` for the hardening reports and `precheck_reports` for the shuttle checks.

The hardening job pins LibreLane to `3.1.0.dev4`, the version used by the [passing Tiny Tapeout SRAM example](https://github.com/TinyTapeout/ttihp-cmos5l-sram-example/actions/runs/42110088562). The current action default, `3.1.0rc1`, reported shorts where the power stripes cross Metal4 obstructions in the SRAM abstract. The same nine warnings reproduce on the example's routed database with the newer OpenROAD checker. The [physical verification notes](reactive/README.md#physical-verification) record the GDS inspection.

If the GitHub build reaches its time limit, harden the same design locally with Tiny Tapeout's flow. Put the matching layout files on a separate branch at `gds/tt_um_js_protocol_emulator_reactive.gds` and `lef/tt_um_js_protocol_emulator_reactive.lef`. Run **Tiny Tapeout GDS** on that branch with **Package GDS and LEF from the selected ref** checked. The official custom GDS action packages the files and the same precheck job runs on them. [Jane Street's GDS guidance](https://blog.janestreet.com/protocol-emulator-asic-competition/#design)

The original three prototypes and new directions live under [`experiments/`](experiments/README.md). Start each new direction on its own branch.

## Stage a Tiny Tapeout project

```sh
python3 evaluation/export_tt.py shifter --author 'Your name' --output build/shifter-next
```

Use `pio`, `shifter`, `pru`, or `reactive` to select an implementation. The exporter stages the sources, pinout, assembler, example programs, and a clock constraint from the [Tiny Tapeout CMOS5L template](https://github.com/TinyTapeout/ttihp-verilog-template/tree/3b87b05b738e62103995470f655c4d218d6407fb). Add the Tiny Tapeout tools in the staged project as `tt/` to regenerate the local flow configuration. Use `--clock-hz` to change the initial physical target. [Tiny Tapeout local hardening guide](https://www.tinytapeout.com/guides/local-hardening/)
