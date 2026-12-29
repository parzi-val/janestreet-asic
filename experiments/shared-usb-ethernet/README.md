# Shared USB and Ethernet receive CRC

This experiment compares two 60 MHz dual-mode receivers built from the low-speed USB IN/NAK target and the 10BASE-T frame receiver. The USB target includes the NAK response driver. The area measurement covers those two blocks and their mode selection. The Ethernet transmitter participates in loopback tests and sits outside the measured partition.

`SHARED_CRC=0` gives the USB and Ethernet parsers independent CRC state. `SHARED_CRC=1` reuses the low five bits of Ethernet's CRC-32 for USB's CRC-5. The Ethernet polynomial has no taps in those bits. Mode selection controls whether Ethernet's bit five shifts into that slice or the USB taps supply feedback. It also selects the seed and update strobes for the slice. The upper 27 bits follow the Ethernet receiver's strobes. Both variants retain the same per-bit timing.

Supply a clock-synchronous `ethernet_mode` and change modes between transactions. Ethernet mode resets the USB target, releases its driver, and clears its address and endpoint configuration. USB mode holds the Ethernet receiver in reset. The USB parser seeds its CRC when stopped and the Ethernet parser seeds its CRC again at the start frame delimiter. The interface uses separate digital input pairs and one active receiver at a time. Supporting concurrent reception would require independent CRC state.

## Synthesis

Yosys 0.72+post at `ce77108c5df1` with ABC mapped the flattened receiver partition to IHP SG13CMOS5L at 1.20 V and 25 °C.

| Configuration | Sequential bits | Generic cells | Mapped cells | Mapped cell area (µm²) |
| --- | ---: | ---: | ---: | ---: |
| Independent CRC | 247 | 1,375 | 1,281 | 21,517.99 |
| Shared CRC | 242 | 1,398 | 1,238 | 21,119.46 |
| Shared minus independent | −5 | +23 | −43 | −398.53 |

The shared variant saves 1.85% of the mapped receiver area in this run. The generic cell count rises because the shared state requires mode-dependent routing. Mapping with Yosys hierarchy metadata retained until the area report gave 21,251.84 µm² and 21,047.95 µm², a 0.96% reduction. The five-register saving is structural. The combinational area changes with the mapping flow. These measurements are standard-cell area estimates from synthesis. Timing, power, and routed chip area remain unmeasured.

## Reproduce

Run from the repository root with Python 3, Icarus Verilog, and Yosys.

```sh
experiments/shared-usb-ethernet/run.sh
python3 evaluation/fetch_pdk.py
experiments/shared-usb-ethernet/run.sh \
  build/pdk/1deb10be0fc4dcf7e0e96db6dc8cf40b1f51b838/sg13cmos5l_stdcell_typ_1p20V_25C.lib
```

If Yosys needs a custom ABC executable, set `YOSYS_ABC` to its absolute path. Reports and generic netlists are placed in `build/shared-usb-ethernet-results/`.

The bench runs both variants at RTL and on zero-delay generic Yosys netlists. It exercises USB → Ethernet → USB → Ethernet without resetting the whole block, checks bad USB CRC rejection and exact NAK waveforms for ordinary and bit-stuffed tokens, and checks Ethernet loopback, minimum and maximum frames, 48 phase/rate cases, malformed frames, and recovery. Python's `zlib.crc32` supplies the independent Ethernet frame vectors. With a Liberty file supplied, the script also checks both mapped designs for structural errors.
