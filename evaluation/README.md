# Protocol and demo coverage

**Current lead · [Resident + Reactive](../lead/README.md)**

Run `python3 lead/run.py --fifo-exchange --lookahead --hybrid` for Resident and the shifter and `python3 evaluation/coverage.py hybrid-portable hybrid-sram` for the shared matrix. Mode 1 uses uploaded receiver firmware. The mode 0 pin suite also covers UART echo, addressed I²C during UART TX, 1-Wire presence and SPI response tables.

Run the pin-level fixtures against every candidate with the repository's HDL Docker image. The shared baseline covers UART TX/RX, all four SPI controller modes, and an I²C controller read with clock stretching and NACK handling. The extra demo rows cover adaptive reception, 1-Wire faults and concurrent SPI, an I²C target driven by the stock MCP9808 library, the RC-5 holdout, and the scoped low-speed USB reply. SPI target streaming has its own row because the peer supplies the clock.

```sh
docker build --tag janestreet-asic-hdl --file evaluation/Dockerfile evaluation
python3 evaluation/coverage.py
python3 evaluation/coverage.py reactive-sram shifter --case driver-faults --case i2c-target-spi
```

The report goes to `build/protocol-coverage/results.md` and `results.json`, with a log per profile and suite. `PASS` means the fixture returned successfully and supplied the expected evidence for the row. `FAIL` means an attempted suite failed or its expected evidence was incomplete. `UNPORTED` means the profile has no equivalent implementation of that scenario in this evaluation. The runner exits nonzero for `FAIL`. UART, SPI controller, I²C controller, and the reactive demos use 30 MHz and 60 MHz core settings. The USB reply fixture uses 60 MHz and three peer rate offsets. These coverage rows describe simulation. Routed builds and silicon measurements have separate evidence.

### Interactive driver tests

[Two uploaded programs](devices/README.md) turn the hybrid into a DHT22 sensor and a writable MDIO register bank. The Adafruit driver rejects a faulty checksum and recovers on its next read. Linux’s Clause 22 driver writes and reads back data while the programming host stays idle.

### Reply programs after hardware freeze

[Six first submissions](holdout/README.md) from fresh agents answered different requests on GPIO6. The authors also supplied their peers. All 46 traces passed on each RTL store. The [60 MHz replay](holdout/README.md#replay-the-60-mhz-cases-on-the-routed-netlist) checks the same requests on the reference netlist.

### Decoder challenges

The [additional firmware suite](breadth/README.md) targets the hybrid. Its two memory models run the same twenty profiles. For each profile, three peer traces at each of two clocks test a single image per clock. The programs have no access to the expected results. CI archives the assembly, pin vectors and per-case JSON separately from the cross-design matrix.

### Resident with active host polling

The [separate coverage table](../lead/README.md#shared-demo-coverage) tracks
partial ports. Run `evaluation/hdl bash lead/rc5.sh` and
`evaluation/hdl bash lead/dual_rate.sh` with the image above. These tests reuse
the shared peer inputs. They rely on host processing during reception and
therefore have a different service requirement from the autonomous rows below.

## Recorded results

[Hybrid run at 930b5ff](https://github.com/parzi-val/janestreet-asic/actions/runs/52702556070) passed all twelve cases on both models. Reproduce with `python3 evaluation/coverage.py hybrid-portable hybrid-sram`. The SPI target row uses Resident in mode 0. The other rows select mode 1, which contains Reactive and the shifter. Each test loads its own program.

| Scenario | PIO | Timer/shifter | PRU | Reactive portable and IHP SRAM | Resident SPI profiles, both host formats | Hybrid portable and IHP SRAM |
| --- | --- | --- | --- | --- | --- | --- |
| UART TX/RX | Pass | Pass | Pass | Pass | Unported | Pass |
| SPI controller modes 0–3 | Pass | Pass | Pass | Pass | Unported | Pass |
| I²C controller read, stretch and NACK | Pass | Pass | Pass | Pass | Unported | Pass |
| SPI target streaming | Pass | Pass | Pass | Pass | Pass | Pass |
| Adaptive serial and packet-loss reports | Unported | Unported | Unported | Pass | Unported | Pass |
| 1-Wire sensor and checksum cases | Unported | Unported | Unported | Pass | Unported | Pass |
| 1-Wire presence during SPI | Pass | Unported | Unported | Pass | Unported | Pass |
| Stock Arduino OneWire driver | Unported | Unported | Pass | Pass | Unported | Pass |
| DallasTemperature CRC, silence and retries | Unported | Unported | Unported | Pass | Unported | Pass |
| MCP9808 target, injected NACK and concurrent SPI | Unported | Unported | Unported | Pass | Unported | Pass |
| RC-5 holdout | Unported | Unported | Unported | Pass | Unported | Pass |
| Low-speed USB IN-to-NAK | Unported | Unported | Unported | Pass | Unported | Pass |

The SPI target fixture uses the same 32-byte stream, FIFO servicing, and modeled 5 ns pad delay in each direction. All four modes passed the 16-phase sweep on PIO, PRU, standalone shifter, and both reactive program stores at about 2 MHz SCK. With a 60 MHz core clock, the fixture gives PIO six clocks from CS to the first SCK edge, PRU eight, and the shifter or reactive design 15. The resident layouts verified 4.29 MHz and 7.5 MHz respectively with six clocks of select setup on the same streaming peer. The shifter port is calibrated to the peer rate, and the new firmware fixtures use frames of a configured length.

### Remaining ports

The two Resident SPI profiles are `resident-spi-target` and `resident-byte-frames`. Use `python3 evaluation/coverage.py resident-spi-target resident-byte-frames --case spi-target` to reproduce that column.

- The resident-rule design assigns one driven pin per lane. The SPI controller fixture requires independent SCK, MOSI and CS outputs. Porting that controller requires additional output control in the resident RTL. [Resident pin rules](../lead/README.md)
- The standalone shifter executes one timed transfer at a time. The concurrent SPI and sensor fixtures require an independent responder, which the reactive design provides. [Shifter instruction set](../experiments/shifter/README.md#instruction-encoding) · [Reactive design](../experiments/reactive/README.md)
- The PRU port handles the stock OneWire wire transaction and both checksum cases. The DallasTemperature fixture separately checks per-read reports after the wire traffic, addressed sensor commands and selectable retry faults. That needs additional firmware, with a way to retain the reports through the PRU’s four-byte receive FIFO. The PIO presence-pulse fixture now passes during SPI. Full sensor replies and driver fault reports still need PIO firmware. [DallasTemperature fixture](../experiments/third-read-fault/README.md)

## Add an experiment

Port the demo firmware to the candidate's ISA and preserve the same peer, wire vectors, expected behavior, and timing checks. Use the candidate's normal Tiny Tapeout top and load programs through its documented host interface. The original tests provide the contracts for pin assignment, start/stop, and any required telemetry.

| Coverage | Shared fixture |
|---|---|
| SPI target streaming | [Shared streaming peer](../lead/tb_rules.sv) and [firmware runner](spi_target.py) |
| UART, SPI controller, I²C controller | [Baseline pin bench](tb_protocols.sv) and [runner](run.py) |
| Adaptive receive, 1-Wire wire traffic and concurrent SPI | [Reactive pin bench](../experiments/reactive/tests/tb_reactive.sv) |
| Stock OneWire and DallasTemperature driver | [Simulated Arduino board](../experiments/reactive/tests/arduino/board.cpp) and [DallasTemperature peer](../experiments/third-read-fault/dallas_peer.cpp) |
| MCP9808 I²C target with concurrent SPI | [Stock-driver harness](../experiments/i2c-sensor-target/run.py) and [pin bench](../experiments/i2c-sensor-target/tb_target.sv) |
| RC-5 and USB | [RC-5 pin bench](../experiments/reactive/holdout/tb_rc5.sv) and [USB pin bench](../experiments/usb-ls-in-nak/tb_usb_reply.sv) |

The I²C target, RC-5, USB, and reactive pin benches accept `REACTIVE_TOP` to select a compatible Tiny Tapeout top. Their default `write_reg` and `read_reg` tasks target the reactive host map. Define `DEMO_HOST_ADAPTER` as a quoted include path to supply those two tasks. They can translate each logical fixture access using `raw_write_reg` and `raw_read_reg` over the shared nibble handshake. The Arduino peer can use the same unchanged driver with a different DUT file list by setting `DEMO_RTL_FILELIST` for `build_peer.sh`. Define `DEMO_BOARD_ADAPTER` in the C++ flags to supply `Board::program` and `Board::read_register` in namespace `sensor_sim`. The supplied methods can use `write_register` and `read_raw_register` for actual host transactions.

Register the command and pass evidence in `experiments/<name>/coverage.json`. Additional profiles in the same directory can use `coverage-*.json`. The evaluator also discovers `lead/coverage*.json` for the promoted design and accepts `--adapter FILE` for a profile outside those locations. Each command is an argument list run from the repo root. The keys under `passes` are the identifiers listed by `coverage.py --help`. Each pair is a regular expression and the exact expected match count. A manifest can add suites to an existing profile by matching its name. The runner rejects duplicate suite names and coverage rows within that profile. Unlisted cases remain `UNPORTED`.

```json
{
  "name": "experiment-name",
  "suites": [
    {
      "name": "rc5",
      "command": ["python3", "experiments/experiment-name/run_rc5.py"],
      "passes": {
        "rc5": [["^PASS RC-5 core=60000000 Hz", 1], ["^PASS RC-5 core=30000000 Hz", 1]]
      }
    }
  ]
}
```
