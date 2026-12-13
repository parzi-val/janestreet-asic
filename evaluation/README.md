# Protocol and demo coverage

Run the pin-level fixtures against every candidate with the repository's HDL Docker image. The shared baseline covers UART TX/RX, all four SPI controller modes, and an I²C controller read with clock stretching and NACK handling. The extra demo rows cover adaptive reception, 1-Wire faults and concurrent SPI, an I²C target driven by the stock MCP9808 library, the RC-5 holdout, and the scoped low-speed USB reply. SPI target streaming has its own row because the peer supplies the clock.

```sh
docker build --tag janestreet-asic-hdl --file evaluation/Dockerfile evaluation
python3 evaluation/coverage.py
python3 evaluation/coverage.py reactive-sram shifter --case driver-faults --case i2c-target-spi
```

The report goes to `build/protocol-coverage/results.md` and `results.json`, with a log per profile and suite. `PASS` means the fixture returned successfully and supplied the expected evidence for the row. `FAIL` means an attempted suite failed or its expected evidence was incomplete. `UNPORTED` means the profile has no equivalent implementation of that scenario in this evaluation. The runner exits nonzero for `FAIL`. UART, SPI controller, I²C controller, and the reactive demos use 30 MHz and 60 MHz core settings. The USB reply fixture uses 60 MHz and three peer rate offsets. These coverage rows describe simulation. Routed builds and silicon measurements have separate evidence.

## Recorded results

PIO, PRU and timer/shifter produced the same shared coverage, shown in one column. Both reactive program stores passed the same scenarios. Both resident-rule variants passed the SPI target fixture. The individual candidate pages retain their architecture-specific benchmarks.

| Scenario | PIO, PRU and timer/shifter | Reactive portable and IHP SRAM | Resident rules, both host formats |
|---|---|---|---|
| UART TX/RX | Pass | Pass | Unported |
| SPI controller modes 0–3 | Pass | Pass | Unported |
| I²C controller read, stretch and NACK | Pass | Pass | Unported |
| SPI target streaming | Unported | Unported | Pass |
| Adaptive serial and packet-loss reports | Unported | Pass | Unported |
| 1-Wire sensor and checksum cases | Unported | Pass | Unported |
| 1-Wire presence during SPI | Unported | Pass | Unported |
| Stock Arduino OneWire driver | Unported | Pass | Unported |
| DallasTemperature CRC, silence and retries | Unported | Pass | Unported |
| MCP9808 target, injected NACK and concurrent SPI | Unported | Pass | Unported |
| RC-5 holdout | Unported | Pass | Unported |
| Low-speed USB IN-to-NAK | Unported | Pass | Unported |

## Add an experiment

Port the demo firmware to the candidate's ISA and preserve the same peer, wire vectors, expected behavior, and timing checks. Use the candidate's normal Tiny Tapeout top and load programs through its documented host interface. The original tests provide the contracts for pin assignment, start/stop, and any required telemetry.

| Coverage | Shared fixture |
|---|---|
| UART, SPI controller, I²C controller | [Baseline pin bench](tb_protocols.sv) and [runner](run.py) |
| Adaptive receive, 1-Wire wire traffic and concurrent SPI | [Reactive pin bench](../reactive/tests/tb_reactive.sv) |
| Stock OneWire and DallasTemperature driver | [Simulated Arduino board](../reactive/tests/arduino/board.cpp) and [DallasTemperature peer](../experiments/third-read-fault/dallas_peer.cpp) |
| MCP9808 I²C target with concurrent SPI | [Stock-driver harness](../experiments/i2c-sensor-target/run.py) and [pin bench](../experiments/i2c-sensor-target/tb_target.sv) |
| RC-5 and USB | [RC-5 pin bench](../reactive/holdout/tb_rc5.sv) and [USB pin bench](../experiments/usb-ls-in-nak/tb_usb_reply.sv) |

The I²C target, RC-5, USB, and reactive pin benches accept `REACTIVE_TOP` to select a compatible Tiny Tapeout top. Their default `write_reg` and `read_reg` tasks target the reactive host map. Define `DEMO_HOST_ADAPTER` as a quoted include path to supply those two tasks. They can translate each logical fixture access using `raw_write_reg` and `raw_read_reg` over the shared nibble handshake. The Arduino peer can use the same unchanged driver with a different DUT file list by setting `DEMO_RTL_FILELIST` for `build_peer.sh`. Define `DEMO_BOARD_ADAPTER` in the C++ flags to supply `Board::program` and `Board::read_register` in namespace `sensor_sim`. The supplied methods can use `write_register` and `read_raw_register` for actual host transactions.

Register the command and pass evidence in `experiments/<name>/coverage.json`. Additional profiles in the same directory can use `coverage-*.json`. The evaluator discovers these files and accepts `--adapter FILE` for a profile outside those locations. Each command is an argument list run from the repo root. The keys under `passes` are the identifiers listed by `coverage.py --help`. Each pair is a regular expression and the exact expected match count. Unlisted cases remain `UNPORTED`.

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
