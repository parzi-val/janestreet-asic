# Fail on the third sensor read

This firmware turns the reactive chip into a fixed-temperature DS18B20 test target on GPIO 6. The default profile returns 25 °C twice, corrupts the checksum on the third scratchpad reply, and then returns normal replies. Set `FAIL_ON_READ` at assembly time to move the fault. Set it to zero for a fault-free control. Restarting the firmware resets the countdown.

## Driver results

The test calls `getTempC` in unmodified DallasTemperature v4.0.5 through OneWire v2.3.8. It knows the sensor's ROM address and uploads firmware once per replay. It reads the chip's diagnostic records after the last sample. A separate pin-level run uses OneWire to check the raw scratchpad, including each checksum byte, and checks that a different ROM address leaves the bus released. [DallasTemperature source](https://github.com/milesburton/Arduino-Temperature-Control-Library/tree/b548703ee8587482e3bb872454c616a3b0c27b1f) · [OneWire source](https://github.com/PaulStoffregen/OneWire/tree/72249e22ef9092b0750e303d266199965a89e500)

| Profile | What the application sees | Scratchpad replies |
|---|---|---|
| No fault | Five readings of 25 °C | Five valid replies |
| Third reply, default driver behavior | 25, 25, disconnected, 25, 25 | Five replies, with the third checksum invalid |
| Third reply, one driver retry | Five readings of 25 °C | Six replies, with the third checksum invalid |
| Fifth reply, default driver behavior | 25, 25, 25, 25, disconnected | Five replies, with the fifth checksum invalid |

Both replays of each profile check the same result. The application's disconnected value is `-127`. The expected scratchpad CRC is `0x33`. The fault sends `0x32` with the original eight payload bytes.

## Run

Build the HDL Docker image as described in the [root README](../../README.md). From the repository root, run the portable simulation and then the SRAM simulation.

```sh
sh experiments/third-read-fault/run.sh
python3 evaluation/fetch_sram_models.py
REACTIVE_SRAM_MODELS=build/sram-models sh experiments/third-read-fault/run.sh --sram
```

Both suites use 30 MHz and 60 MHz core clocks. The 133-word program supports standard-speed reset, presence, Skip ROM, Match ROM for one fixed address, and Read Scratchpad. Temperature conversion and ROM address discovery are outside the experiment. The simulations exercise the existing RTL through the chip's GPIO and host pins. [DS18B20 datasheet](https://www.analog.com/media/en/technical-documentation/data-sheets/ds18b20.pdf#page=15)
