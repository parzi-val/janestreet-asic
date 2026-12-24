# Repeatable 1-Wire faults

This [Reactive](../../reactive/README.md) test covers driver retry behavior. [Resident Lookahead](../../lead/README.md) currently exercises 1-Wire reset and presence only.

This firmware turns the reactive chip into a fixed-temperature DS18B20 test target on GPIO 6. It can corrupt a scratchpad checksum or leave the data line released for an entire read. Set `FAIL_ON_READ` to choose which read fails, or use zero for a fault-free control. Set `FAULT_KIND` to zero for a bad checksum or one for a silent read. Set it to two for a fixed script with a bad checksum on bus read three, silence on bus read four, and valid replies afterward. Restarting the firmware resets the countdown.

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
| Scripted faults, retries off | 25, 25, disconnected, disconnected, 25 | Five reads |
| Scripted faults, one retry | 25, 25, disconnected, 25, 25 | Six reads |
| Scripted faults, two retries | Five readings of 25 °C | Seven reads |

Both replays of each profile produce the same result. The application's disconnected value is `-127`. The expected scratchpad CRC is `0x33`. The bad-checksum fault sends `0x32` with the original eight payload bytes. The silent fault keeps the line released for all 72 scratchpad read slots, following a normal presence pulse.

The scripted runs use the same firmware image at each clock rate. With retries off, logical reads three and four each encounter one fault. With one retry, logical read three consumes both faults and exhausts its attempts. With two retries, its third attempt gets a valid response on bus read five. The raw pin check verifies seven replies in sequence, and the target's diagnostic records confirm the order and number of completed scratchpad attempts during each driver replay.

## Run

Build the HDL Docker image as described in the [root README](../../README.md). From the repository root, compare the driver with retries off and on.

```sh
sh experiments/third-read-fault/run.sh --fault silent --read 3 --retries 0
sh experiments/third-read-fault/run.sh --fault silent --read 3 --retries 1
```

Each command runs five application reads. For a single fault, choose `bad-crc` or `silent` and a read number from 1 to 5. Read number zero disables a single fault. Use `crc-then-silent` for the fixed script, with the default start at read three. Retry counts of 0, 1 and 2 are available for all profiles.

```sh
for retries in 0 1 2; do
    sh experiments/third-read-fault/run.sh --fault crc-then-silent --retries "$retries"
done
```

Run the complete portable and SRAM suites, including all three scripted budgets, with the following commands.

```sh
sh experiments/third-read-fault/run.sh
python3 evaluation/fetch_sram_models.py
REACTIVE_SRAM_MODELS=build/sram-models sh experiments/third-read-fault/run.sh --sram
```

Both suites use 30 MHz and 60 MHz core clocks. The 161-word program supports standard-speed reset, presence, Skip ROM, Match ROM for one fixed address, and Read Scratchpad. Temperature conversion and ROM address discovery are outside the experiment. The simulations exercise the existing RTL through the chip's GPIO and host pins. [DS18B20 datasheet](https://www.analog.com/media/en/technical-documentation/data-sheets/ds18b20.pdf#page=15)

## Shared coverage results

The shared evaluation passed all ten driver profiles at each of 30 and 60 MHz with both program stores. It included corrupt CRC, silent read, consecutive faults, retry exhaustion, and successful recovery. The other evaluated architectures have no port of these DallasTemperature fixtures. [Coverage matrix](../../evaluation/README.md#recorded-results)
