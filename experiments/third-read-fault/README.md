# Repeatable 1-Wire faults

This firmware turns the reactive chip into a fixed-temperature DS18B20 test target on GPIO 6. It can corrupt a scratchpad checksum or leave the data line released for an entire read. Set `FAIL_ON_READ` to choose which read fails, or use zero for a fault-free control. Set `FAULT_KIND` to zero for a bad checksum or one for a silent read. Restarting the firmware resets the countdown.

## Driver results

The test calls `getTempC` in unmodified DallasTemperature v4.0.5 through OneWire v2.3.8. It knows the sensor's ROM address and uploads firmware once per replay. It reads the chip's diagnostic records after the last sample. A separate pin-level run reads the raw scratchpad, checks its checksum byte, and counts the clocks when the target drives the pin. Silent reads and reads addressed to another device both leave the pin released and return nine `0xff` bytes through the pull-up. [DallasTemperature source](https://github.com/milesburton/Arduino-Temperature-Control-Library/tree/b548703ee8587482e3bb872454c616a3b0c27b1f) · [OneWire source](https://github.com/PaulStoffregen/OneWire/tree/72249e22ef9092b0750e303d266199965a89e500)

| Profile | What the application sees | Bus reads |
|---|---|---|
| No fault | Five readings of 25 °C | Five valid replies |
| Bad checksum on read three, retries off | 25, 25, disconnected, 25, 25 | Five reads, with an invalid checksum on the third |
| Bad checksum on read three, one retry | Five readings of 25 °C | Six reads, with an invalid checksum on the third |
| Silent on read three, retries off | 25, 25, disconnected, 25, 25 | Five reads, with the target silent on the third |
| Silent on read three, one retry | Five readings of 25 °C | Six reads, with the target silent on the third |
| Either fault on read five, retries off | 25, 25, 25, 25, disconnected | Five reads, with the selected fault on the fifth |

Both replays of each profile produce the same result. The application's disconnected value is `-127`. The expected scratchpad CRC is `0x33`. The bad-checksum fault sends `0x32` with the original eight payload bytes. The silent fault keeps the line released for all 72 scratchpad read slots, following a normal presence pulse.

## Run

Build the HDL Docker image as described in the [root README](../../README.md). From the repository root, compare the driver with retries off and on.

```sh
sh experiments/third-read-fault/run.sh --fault silent --read 3 --retries 0
sh experiments/third-read-fault/run.sh --fault silent --read 3 --retries 1
```

Each command runs five application reads. Choose `bad-crc` or `silent`, a read number from 1 to 5, and a retry count of 0 or 1. Read number zero disables the fault. Run the complete portable and SRAM suites with the following commands.

```sh
sh experiments/third-read-fault/run.sh
python3 evaluation/fetch_sram_models.py
REACTIVE_SRAM_MODELS=build/sram-models sh experiments/third-read-fault/run.sh --sram
```

Both suites use 30 MHz and 60 MHz core clocks. The 150-word program supports standard-speed reset, presence, Skip ROM, Match ROM for one fixed address, and Read Scratchpad. Temperature conversion and ROM address discovery are outside the experiment. The simulations exercise the existing RTL through the chip's GPIO and host pins. [DS18B20 datasheet](https://www.analog.com/media/en/technical-documentation/data-sheets/ds18b20.pdf#page=15)
