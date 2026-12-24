# Original three-way comparison

These are historical measurements of the first three candidates. See [Resident Lookahead](../lead/README.md) for the current lead.

The **timer and shifter** led the initial comparison. It passed the same baseline as the other designs in 45% of the PRU's mapped cell area. Its firmware configures pin routing, clock and sample phases, electrical mode, bit order, and framing. An independent two-word framed link on GPIOs 5–7 exercised those controls outside the UART, SPI, and I²C fixtures.

| Rank | Candidate | IHP cell area | Slow-corner slack at 60 MHz | Four-byte SPI at 60 MHz |
|---|---|---:|---:|---|
| 1 | [Timer and shifter](../experiments/shifter/README.md) | 0.071 mm² | +3.597 ns | 387 cycles at the common 5 MHz setting. Gapless 10 MHz also passed. |
| 2 | [Single PRU-style core](../experiments/pru/README.md) | 0.157 mm² | +4.566 ns | 388 cycles with six clocks per half-period in all four modes. |
| 3 | [Dual PIO engines](../experiments/pio/README.md) | 0.291 mm² | −9.394 ns | 411 cycles with six to eleven clocks between adjacent edges. |

Area is the sum of mapped IHP standard cells including the host wrapper. The timing estimates use OpenSTA with ideal clocks, no routed wire parasitics, and a 16.667 ns period. The dual PIO result includes a high-fanout synchronized reset path. Placement, clock and reset tree implementation, routing, and extracted timing can change these results.

- **Shared checks.** All 108 runs passed across 30 MHz and 60 MHz firmware settings, RTL and zero-delay mapped gates. Each candidate passed UART TX and RX, SPI modes 0–3 with full-duplex payload checking, an I²C combined read with clock stretching, an address NACK, and a separate firmware-only extension. Test data entered through the normal host link. The bench observes the external GPIO pins.
- **Shifter performance.** All four modes passed a four-byte SPI burst at 10 MHz with a 60 MHz core on RTL and mapped gates. At 15 MHz the clock toggled, but received bytes were wrong with the modeled peer and two-stage input synchronizer. The test preloaded four TX bytes. The shifter's separate tests streamed 12 bytes with a concurrently serviced register interface, verified FIFO faults, and verified host STOP during a stuck SCL wait. The design has no autonomous wait timeout.
- **PRU flexibility.** The single CPU handled a new edge-triggered 12-cycle pulse program using its GPIO, branch, and wait instructions. Tested pin-to-pin response was 4.1–5.9 core periods over eight arrival phases. The SPI firmware fits in 84 of 96 words and keeps the wire clock continuous across the four prequeued bytes. I²C firmware provides a bounded stretch timeout.
- **PIO concurrency.** The same pulse workload held 3.1–3.9 core periods from the input edge to the output transition while the other lane was blocked on an empty FIFO. The blocked lane resumed correctly when given a byte. The candidate is the option to pursue if simultaneous protocol timing or armed edge response is the main demo. The staged PIO project uses 30 MHz as its initial physical target.

The Tiny Tapeout support tool accepted all three 8×4 configurations and their top-level ports. The mapped-gate simulations use the IHP logical models with a local zero-delay alias for timing-check outputs that Icarus does not drive. The three-way comparison covers pre-layout behavior. The original shifter also has a [routed 60 MHz layout and verification report](shifter-signoff.md).

## Reproduce from the repository root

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
