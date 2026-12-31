# Interactive devices on the hybrid

These two firmware images extend the [passive frame challenges](../breadth/README.md) into active devices. The host selects mode 1, assigns GPIO6 to Reactive and uploads one program through the normal host pins. It stays idle while a driver makes multiple requests. No chip RTL changes or private state access are required.

| Program | Words out of 256 | Peer | Observed behavior |
|---|---:|---|---|
| [AM2302 / DHT22](dht22.asm) | 82 | [Adafruit DHT library 1.4.6](https://github.com/adafruit/DHT-sensor-library/tree/2295fe471c38d5e649a7b68cecccc42193c8e41c) | Short request ignored, 23.4 °C and 55.5% RH, rejected checksum, then −4.7 °C and 61.2% RH |
| [MDIO Clause 22](mdio.asm) | 93 | [Linux v6.12 MDIO bit-bang driver](https://github.com/torvalds/linux/blob/v6.12/drivers/net/mdio/mdio-bitbang.c) | Synthetic PHY IDs, six write/read values, wrong-address isolation, absent device and recovery |

## Reproduction

Run from the repository root with Docker. The runner downloads the upstream sources into the ignored build directory, verifies their SHA-256 hashes and compiles them unchanged against small Arduino and Linux API shims. The driver code executes on the simulation host. No Linux kernel or Arduino board is required.

```sh
docker build -t janestreet-asic-hdl -f evaluation/Dockerfile evaluation
python3 evaluation/devices/run.py --store portable
python3 evaluation/devices/run.py --store sram
```

Both memory models passed both drivers at 30 and 60 MHz. The [workflow](../../.github/workflows/hybrid.yml) compares all four pairs of traces byte for byte. Each trace records the reset, host stimulus, peer levels, peer output enable, expected host replies and expected low drive after each rising edge. Consecutive identical rows are stored once with a repetition count.

For zero-delay replay with local Icarus Verilog, use the SRAM run above, the Verilog netlist under `tt_submission` from [layout 52702554854](https://github.com/parzi-val/janestreet-asic/actions/runs/52702554854) and that PDK revision's cell model directory containing `sg13cmos5l_stdcell.v` and `sg13cmos5l_udp.v`.

```sh
python3 evaluation/devices/replay.py "$netlist" "$cells" --clock 60
```

The replay resolves the bus from external stimulus and the actual netlist output. It checks every clock against the saved RTL responses, including the initial upload and final return to Resident. These are functional simulations. The pull-up is ideal and no analog rise times or pad delays are modeled.

The local 60 MHz replay passed 81,648 clocks for fast MDIO and 1,533,973 clocks for the combined trace. The [reference manifest](../../final/submission.sha256) pins the Verilog netlist with SHA-256 `c8cc92e503e6b41c3e7856057fe4053d95acf99534518b046a885d6d0595c835`.

## Sensor behavior

The program samples the low request after 500 and 1,000 µs and waits for release. The bench sends a 100 µs glitch, then issues three forced driver reads without a reset. Each humidity read uses the driver's cache from the temperature transaction. The second response contains all 40 bits and an intentionally incorrect additive checksum. The bench reconstructs the bytes from the chip's 27 and 70 µs high pulses to distinguish a real checksum error from a timeout. The third response tests sign-magnitude conversion. After the three transactions the host drains the three scenario reports and checks for drops.

This is an accelerated scripted sensor. It does not model physical conversion time or the sensor's recommended sample interval. The two request samples do not establish continuous low time under arbitrary noise.

## Register behavior and timing

MDC is GPIO0. MDIO is open-drain GPIO6. The program expects a full 32-one preamble and PHY address 3. Registers 2 and 3 return fixed identification words 0x2000 and 0x5C90. Register 4 starts at 0x01E1 and stores 16-bit writes until the program restarts. All other addresses receive no acknowledgement. The driver sees 0xFFFF on a missing turnaround. A valid stored 0xFFFF looks identical in software, so the bench checks that the target actually drove the acknowledgement. It also checks that writes to a different PHY and to a read-only ID leave state intact.

The decoder processes the opcode and PHY address while register bits arrive. After four register bits, it can prepare the final selection before the turnaround. The test checks for overlapping drivers, non-open-drain output and data agreement between the rising edge and the driver's sample.

| Core | Extra GPIO time per MDC edge | Write clock | Read data clock |
|---|---:|---:|---:|
| 30 MHz | 1 µs | 395 kHz | 380 kHz |
| 60 MHz | 1 µs | 400 kHz | 385 kHz |
| 30 MHz | 250 ns | 938 kHz | 857 kHz |
| 60 MHz | 0 | 2 MHz | 1.67 MHz |

Rates follow the driver delays rounded up to whole core ticks, with the GPIO overhead rounded separately. They are tested points, not measured hardware limits. The device models the register management interface only. There is no Ethernet data path, link negotiation, Clause 45 support or preamble suppression.
