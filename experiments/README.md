# Experiments

**[Resident Lookahead](../lead/README.md) is the current lead.** Its source, tests and board demo live together under `lead/`. [Reactive](reactive/README.md) remains the reference for the extended driver and recovery demos. See the [candidate comparison](../README.md#all-candidates) for the full design history.

## Candidate architectures

| Design | Question it explores |
|---|---|
| [Dual PIO](pio/README.md) | Can one lane keep precise timing while another waits for input? |
| [PRU-style core](pru/README.md) | How much protocol behavior can one small programmable processor handle? |
| [Timer and shifter](shifter/README.md) | How much logic can dedicated transfer hardware save? |
| [Reactive](reactive/README.md) | How can a second engine react to edges and deadlines while the shifter handles a transfer? |

## Protocol and timing experiments

| Experiment | Runs on | Scope |
|---|---|---|
| [Repeatable 1-Wire faults](third-read-fault/README.md) | Reactive | Bad checksums, silence and driver retries |
| [I²C temperature target](i2c-sensor-target/README.md) | Reactive | MCP9808 driver, injected NACK and concurrent SPI |
| [Low-speed USB reply](usb-ls-in-nak/README.md) | Reactive | One IN-to-NAK transaction and malformed inputs |
| [Edge-aligned sampling](edge-recovery/README.md) | Standalone block | Timing drift in NRZI and Manchester streams |
| [RC-5 holdout](reactive/holdout/README.md) | Reactive | A new firmware task after the instruction set was frozen |

## Starting a direction

Branch from `main`. Keep the source, examples, fixtures and README together in `experiments/<name>/`. Use the [shared coverage runner](../evaluation/README.md) when a comparable fixture exists. Record the clock, role, test limits and whether each result came from RTL, mapped gates, a routed layout or hardware.

The current lead is a working selection. A future `final/` package will hold the chosen submission revision, matching layout and verification reports.
