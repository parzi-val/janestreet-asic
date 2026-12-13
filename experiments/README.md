# Experiments

The original prototypes are the [dual PIO engines](pio/README.md), the [PRU-style core](pru/README.md), and the [timer and shifter](shifter/README.md). The reactive design incorporates the shifter.

[Repeatable 1-Wire faults](third-read-fault/README.md) tests how a real driver handles a bad checksum and a silent reply.

Start each new direction on a fresh branch from `main`. Keep its firmware, test fixtures, and short write-up under `experiments/<name>/`. Commit changes locally as each testable piece is ready.

The current submission candidate lives under [`reactive/`](../reactive/README.md). Use its existing test commands to compare an experiment to the verified baseline. At submission time, use a root `final/` package for the selected source revision, signed-off layout, and matching reports.
