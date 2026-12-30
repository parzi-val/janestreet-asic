# Firmware pin challenges

Can one routed architecture receive unfamiliar frame formats by changing only the program? These twenty profiles run on the same Resident + Reactive RTL as the [verified layout](https://github.com/parzi-val/janestreet-asic/actions/runs/52702554854). Tests use RTL simulation. The older [12-case matrix](../README.md#recorded-results) remains separate. A profile can cover one transaction, an electrical coding pattern or one peripheral command. Adding the two counts would overstate protocol coverage.

The [Vernier firmware inventory](https://github.com/conboy/vernier/tree/d7c40385cd167aea939496867296b108e9ceaa6a/fw/heldout) supplied ideas, including DALI, audio, Microwire and Wiegand. Its 61 source files include multiple roles and variants. We used names to choose challenges and wrote our own programs and peer waveforms. We have not run Vernier binaries, reproduced its benchmarks or established identical scope. These are new directed tests of the frozen design. The firmware and peers were developed together, so these are not blind holdouts.

## Reproduce

From the repository root with Python and Icarus Verilog installed, run both commands. The SRAM run fetches checksum-pinned IHP models.

```sh
HDL_NATIVE=1 python3 evaluation/breadth/run.py --store portable
HDL_NATIVE=1 python3 evaluation/breadth/run.py --store sram
HDL_NATIVE=1 python3 evaluation/breadth/run.py --seed 19 mdio microwire sd_command
```

With the [HDL image](../README.md), omit `HDL_NATIVE=1`. Each invocation writes to `build/breadth/<store>/`. The CI artifacts contain generated assembly, upload images, input traces, expected events, actual logs and the JSON result for each trial. The default seed is 2917. Changing it varies some payloads and sensor pulse lengths. Fixed reference frames remain unchanged.

[The peer](peers.py) supplies three traces per profile. [The assembler inputs](firmware.py) depend on the profile and clock rate. None use the peer payload as a lookup key at compile time. [The bench](peer.svh) resets the chip, selects mode 1 and writes the image through the host pins. It drives a trace without polling, then checks clean halt, output release, all reports in order and zero dropped or extra events. Each profile is tested at both 30 and 60 MHz. Durations are in core ticks. The simulation clock is scaled for runtime. Pin delays, external transceivers and analog signaling are outside the test.

## Scope per image

Widths below are 16-bit instruction words out of 256. Clocked fixtures typically use 5, 4 and 3 µs half-periods. The audio fixtures use deliberately slow clocks to verify framing. No maximum-rate claim follows from these results.

| Profile | Words | What the chip must do |
|---|---:|---|
| microwire | 53 | Recognize a [93C66-style](https://ww1.microchip.com/downloads/aemDocuments/documents/MPD/ProductDocuments/DataSheets/93AA66X-93LC66X-93C66X-4-Kbit-Microwire-Compatible-Serial-EEPROM-Data-Sheet.pdf) READ and 8-bit address. Drive a dummy zero, return 16 bits of synthetic data (0xA53C XOR address) and release when deselected. No writable EEPROM. |
| mdio | 101 | Observe a [Clause 22](https://www.analog.com/media/en/technical-documentation/data-sheets/adin1200.pdf) write with full preamble, decode addresses and word, reject bad turnaround. No PHY read response. |
| sd_command | 120 | Capture [SD](https://www.sdcard.org/cms/wp-content/themes/sdcard-org/dl.php?f=Part1_Physical_Layer_Simplified_Specification_Ver5.10.pdf) SPI CMD0 and CMD8, calculate CRC7, reject altered CRC. No card initialization or block transfer. |
| swd | 39 | Check [SWD](https://developer.arm.com/-/media/Arm%20Developer%20Community/PDF/Low_Pin-Count_Debug_Interfaces_for_Multi-device_Systems.pdf) request start, stop, park and parity. Report bits in capture order. No ACK or data phase. |
| ps2 | 36 | Decode one falling-edge [keyboard byte](https://digilent.com/reference/_media/reference/programmable-logic/nexys-2/nexys2_rm.pdf) with start, odd parity and stop. Reject bad parity. |
| am2302 | 38 | Decode [40 sensor bits](https://www.alldatasheet.com/html-pdf/1132459/ETC2/DHT22/573/5/DHT22.html) by pulse width. Report four provisional bytes followed by a checksum verdict. Peer provides the response phase only. |
| wiegand26 | 39 | Capture two active-low rails, validate opposite parity halves and report two 12-bit fields. Accelerated 300 µs bit spacing. |
| dali | 38 | Decode one digital [DALI](https://www.microchip.com/content/dam/mchp/documents/OTH/ApplicationNotes/ApplicationNotes/90003200A.pdf) forward frame at 1200 bits/s. Reject a missing Manchester midpoint. |
| dmx512 | 48 | Recognize a [DMX512](https://www.microchip.com/content/dam/mchp/documents/OTH/ApplicationNotes/ApplicationNotes/01076A.pdf) break, zero start code and two 250 kbaud slots with two stops. Reject a short break. |
| lin | 70 | Decode a 20 kbaud [LIN](https://ww1.microchip.com/downloads/aemDocuments/documents/OTH/ProductDocuments/SoftwareLibraries/Firmware/LINSerialAnalyzerRev2.pdf) header with break, sync and both identifier parity bits. No data response. |
| i2s | 34 | Capture two [I²S](https://www.nxp.com/docs/en/user-manual/UM11732.pdf) 16-bit samples with the one-clock delay after the initial word-select transition. |
| tdm | 58 | Detect frame sync and collect four 16-bit audio slots with one clock of initial delay. |
| tlc5620 | 44 | Capture [DAC](https://www.ti.com/lit/ds/symlink/tlc5620.pdf) channel, range and data on falling edges, then wait for LOAD. |
| max7219 | 47 | Separate the unused nibble, digit and value of a [display write](https://www.analog.com/media/en/technical-documentation/data-sheets/max7219-max7221.pdf) at LOAD. |
| st7735 | 49 | Recognize [CASET](https://cdn-shop.adafruit.com/datasheets/ST7735.pdf) and two column coordinates. Reject another opcode. The fixture supplies D/C but the decoder assumes fixed field positions. |
| apa102 | 93 | Check the [LED](https://cdn-learn.adafruit.com/assets/assets/000/084/591/original/APA102_LED.pdf) start, brightness prefix and end frame for one pixel, reporting the packed BGR data. |
| ssi_gray | 23 | Convert a [12-bit SSI-style](https://www.analog.com/en/resources/app-notes/an-2614.html) Gray word into binary position. |
| step_dir | 16 | Accumulate signed position from 12 [STEP edges and DIR levels](https://www.ti.com/lit/ds/symlink/drv8825.pdf). |
| quadrature | 30 | Count 12 [quadrature transitions](https://ww1.microchip.com/downloads/en/DeviceDoc/Section%2016.%2070063c.pdf) in either direction and reject a two-bit jump. |
| pwm | 13 | Measure high time and period at 10, 50 and 90 percent duty. |

The longest program occupies 120 words. The SD checksum is evaluated after chip select rises. The bench allows 1,200 clocks for completion. This is a passive command check and does not establish a card response deadline.
