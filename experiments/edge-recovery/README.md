# Edge-aligned receive sampler

This is a standalone timing experiment. Its NRZI and Manchester tests are independent of the [Resident + Reactive](../../lead/README.md) protocol results.

This receiver moves bit timing into a small configurable datapath. It synchronizes a digital differential pair and emits a sampled symbol at the center of each configured interval. With alignment enabled, each J↔K transition restarts the sample timer. Firmware can consume the strobes and implement framing, addressing, or checksums. The same datapath can run with a free-running timer for comparison.

Configure the idle polarity, symbol period, and delimiter limits while disabled. The symbol period is in core clocks and supports 2–255. The 1–255 clock delimiter limits define the accepted duration of a both-low symbol before return to idle. A both-high symbol during a frame raises an error. The delimiter counter retains an overflow state past 255 cycles. The block rearms when the pair settles to idle.

The [existing low-speed USB prototype](../usb-ls-in-nak/README.md) decoded and answered IN tokens in firmware, but its receiver missed a shortened 680 ns end-of-packet test and some clock-offset stress cases. This experiment measures symbol recovery on both USB-style NRZI and synthetic Manchester stimulus. It uses the same bounds-based delimiter logic for the fixed and edge-aligned runs, so the comparison isolates timer alignment. [USB-IF specification](https://www.usb.org/document-library/usb-20-specification)

## Results

The core runs at approximately 60 MHz in simulation. Every setting uses 16 start phases and deterministic symbol-period variation of up to 2 ns. Each pass requires the entire sampled-symbol sequence and the delimiter result to match the peer. The RTL and zero-delay mapped simulations agreed.

| Peer workload | Clock offset | Fixed sampling | Edge-aligned sampling |
|---|---:|---:|---:|
| 1.5 Mbaud USB-style NRZI, three bytes with nominal or 680 ns delimiter | −500, 0, +500 ppm | 96/96 | 96/96 |
| 1.5 Mbaud USB-style NRZI, 20 bytes with 680 ns delimiter | ±1.5% | 0/32 | 32/32 |
| 10 Mbaud synthetic NRZI, 20 bytes | ±1.5% | 0/32 | 32/32 |
| Synthetic Manchester, 10 Mb/s data and 20 Mbaud half-symbols | ±1.5% | 0/32 | 32/32 |

The sampler rejected all 16 short 200 ns delimiters and 16 illegal both-high endings. The directed tests rearmed on the next frame, accepted a 255-clock delimiter, and rejected a 300-clock delimiter when the configured maximum was 255. Standalone IHP mapping used 264 cells and 3,982 µm². Slow-corner setup slack was +13.475 ns against a 60 MHz clock in pre-route OpenSTA with ideal clocks.

The tests resolve a digital pair with coordinated transitions. Pad skew, electrical behavior, complete packet parsing, firmware integration, and routed timing remain open. The fast Manchester stimulus demonstrates symbol capture at the relevant cadence. An Ethernet link would also require the rest of its receive and transmit paths and board interface.

## Reproduce

```sh
python3 experiments/edge-recovery/run.py --mapped
```

Use the repository’s HDL Docker image. This command runs the RTL test, maps against the pinned IHP library, estimates timing, and replays the same tests on the mapped netlist. Logs and the mapped netlist are written to `build/edge-recovery/`.
