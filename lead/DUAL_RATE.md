# Two-rate serial recovery

Run `bash lead/dual_rate.sh` with Icarus and Python 3. Both lanes sample GPIO6
with GPIO7 high, using eight UART capture rules each and the existing SRAM
framing actions. One receiver runs at 125 kbaud and the other at 250 kbaud.
The host polls both FIFOs, looks for 0x55 and three more bytes at the expected
spacing, checks CRC-8/MAXIM and tracks sequence numbers modulo 256.

The [shared peer](../experiments/reactive/tests/tb_reactive.sv) sent the same
four packets at 30 and 60 MHz. At both clocks the host delivered FE/A1,
rejected corrupt FF/55, reported two missing sequence numbers starting at FF,
delivered 01/92 at the faster rate and suppressed duplicate 01/AF.
Both lane drop counters and FIFO fault flags stayed clear. Initially the slower
lane dropped two events during faster traffic. Advancing its sample point by
one prescaler tick separated stop timeouts from the faster signal's edges in
this test. The test uses portable RTL and a single arrival phase.

This is host-assisted selection between two fixed rates. It occupies both
lanes. Reactive independently measures the period, validates training and
reports silence. Here a wrong-rate lane can produce spurious bytes. The host
filter relies on timing and CRC, and the test does not cover false matches
on arbitrary streams, malformed training or host scheduling stalls.
