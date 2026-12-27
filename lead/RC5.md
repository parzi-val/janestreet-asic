# Host-assisted RC-5

Run `bash lead/rc5.sh` from the repository with Python 3 and Icarus.
The [Reactive holdout](../experiments/reactive/holdout/) supplies the same four
frames, timing and input-only pin assertion. Both 30 and 60 MHz portable RTL
runs decoded 0x36a9 and 0x3ea9, flagged the missing midpoint and recovered
0x28d2. The lane reported zero dropped events.

On GPIO6 the first falling edge marks a one. A rising midpoint marks a zero.
Two rules identify the direction, four preserve the state through boundary
edges, and two rearm after 1.3 ms. All eight rows on lane 0 are used.
The host samples status register 1 roughly every 100 µs through the nibble
link. It checks midpoint spacing, groups bits after a 3.7 ms midpoint gap
and rejects malformed frames. The trial covers 870–910 µs half-symbols
with the fixture's 3 ms interframe pause. It does not establish general
noise tolerance or autonomous reception. Reactive buffers complete reports
while its host stays idle. Resident needs timely polling and host decoding.
