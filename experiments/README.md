# Experiments

The original prototypes are the [dual PIO engines](pio/README.md), the [PRU-style core](pru/README.md), and the [timer and shifter](shifter/README.md). The reactive design incorporates the shifter.

[Fail on the third sensor read](third-read-fault/README.md) tests how a real 1-Wire driver handles a reproducible checksum fault.

Start each new direction on a fresh branch from `main`. Keep its firmware, test fixtures, and short write-up under `experiments/<name>/`. Commit changes locally as each testable piece is ready.

The current submission candidate lives under [`reactive/`](../reactive/README.md). Use its existing test commands to compare an experiment to the verified baseline. At submission time, use a root `final/` package for the selected source revision, signed-off layout, and matching reports.
