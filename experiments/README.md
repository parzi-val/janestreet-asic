# Experiments

The original prototypes are the [dual PIO engines](pio/README.md), the [PRU-style core](pru/README.md), and the [timer and shifter](shifter/README.md). The reactive design incorporates the shifter. [Resident pin rules](resident-pin-rules/README.md) explore fast edge handling and SPI target streaming.

The reactive demos include [repeatable 1-Wire faults and retries](third-read-fault/README.md), a [concurrent I²C target and SPI workload](i2c-sensor-target/README.md), and a [low-speed USB IN-to-NAK reply](usb-ls-in-nak/README.md).

[Edge-aligned receive sampling](edge-recovery/README.md) tests a programmable timing block against NRZI and Manchester streams. The [reactive USB variant](edge-recovery-usb/README.md) feeds that sampler into the token-to-NAK firmware path.

Start each new direction on a fresh branch from `main`. Keep its firmware, test fixtures, and short write-up under `experiments/<name>/`. Commit changes locally as each testable piece is ready.

The current submission candidate lives under [`reactive/`](../reactive/README.md). Use the [shared coverage runner](../evaluation/README.md) to compare an experiment against its baseline and demos. At submission time, use a root `final/` package for the selected source revision, signed-off layout, and matching reports.
