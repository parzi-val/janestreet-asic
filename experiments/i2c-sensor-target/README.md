# I²C temperature sensor target

This demo exercises [Reactive](../../reactive/README.md). The current lead has a separate [addressed I²C and UART test](../../lead/README.md#concurrent-demos) with a smaller target interface.

The reactive engine emulates the read-only path of an MCP9808 at address `0x18` on a 100 kHz I²C bus. GPIO 6 receives SCL and GPIO 7 supplies open-drain SDA. Fit pull-ups to both lines on a board. The firmware acknowledges the address, accepts a register pointer, handles repeated START and STOP, and returns the manufacturer ID, device ID, and ambient temperature registers. It occupies 112 of the 256 available words. The pin tests use an ideal digital bus and an external controller clock. [Microchip register reference](https://onlinedocs.microchip.com/oxy/GUID-E22726BA-F321-4F22-9A99-2F3CADEC9AAB-en-US-1/GUID-E3B6C1D7-1A2E-4A30-80EB-5C4FDA227C4F.html) · [NXP I²C specification](https://www.nxp.com/docs/en/user-guide/UM10204.pdf)

The stock CircuitPython driver probes the address, checks both ID registers, and reads the temperature five times. Its I²C calls drive the simulated pads through a transport shim. Changing `FAULT_TEMP_READ` to 3 makes the target withhold the acknowledgment for the third temperature read address. The driver raises `OSError` for that read and returns 25 °C on the next call. The test observes the address NACK on SDA and checks that the target releases the bus through STOP. [MCP9808 driver 3.2.0](https://github.com/adafruit/Adafruit_CircuitPython_MCP9808/tree/48abed6a8613031e6becd2ef9f4e7eba8d3e16f5) · [BusDevice 4.3.0](https://github.com/adafruit/Adafruit_CircuitPython_BusDevice/tree/3abe3b753fbcd960a77d30682d0654f708a14e83)

During the first temperature data byte, the shifter transmits a four-byte SPI mode 0 burst on GPIOs 0–3. The bench verifies all 32 transmitted bits, spacing between SPI clocks, four received bytes, and overlap with at least one I²C clock rise. It also checks open-drain behavior and that the target never drives SCL or a controller data or acknowledgment slot. The nominal and fault runs pass with both program stores at 30 and 60 MHz. SPI runs at 2.5 and 5 MHz respectively.

The nominal and fault scenarios also passed at 60 MHz in zero-delay functional simulation of the exact routed GitHub submission netlist. [Tiny Tapeout build and precheck](https://github.com/parzi-val/janestreet-asic/actions/runs/49086478177)

The register model serves fixed values and supports the pointer writes used by the test. The full sensor register file, alert output, clock stretching by the target, and hardware electrical timing are outside this experiment.

## Run the pin tests

From the workspace root, use the existing HDL Docker image.

```sh
python3 experiments/i2c-sensor-target/run.py
python3 experiments/i2c-sensor-target/run.py --sram
```

The runner fetches the pinned Python sources and, for the SRAM configuration, the same functional models used by protocol CI. Results appear on stdout and temporary files go under `build/i2c-sensor-target/`.

## Shared coverage results

The shared evaluation passed the nominal read and third-read NACK scenarios at both core clock settings with portable and IHP SRAM-backed program stores. Both also verified overlap with a full-duplex SPI burst. The other evaluated architectures have no port of this MCP9808 target and concurrent SPI fixture. [Coverage matrix](../../evaluation/README.md#recorded-results)
