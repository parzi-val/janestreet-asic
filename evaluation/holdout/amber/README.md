# Amber blind reactive-engine trial

Both firmware images receive on GPIO6 and drive only GPIO6. Every case starts
after a fresh reset and upload with the line pulled high. The firmware assembles
directly at either clock rate and uses no host service or reports.

## Infineon TLE4998C SPC with ID selection

`spc.asm` emulates two already-settled sensors with IDs 0 and 1 on one
open-drain wire. Their programmed unit time is 3 µs and their F=3 frame carries
a normal-state status nibble and three Hall nibbles. A master low of 27–36 µs
selects ID 0, and 57–69 µs selects ID 1. Both windows include their endpoints.
No other width selects a sensor. The nominal sync pulse begins 270 µs from the
trigger's first falling edge. The emitted pulse schedule represents the
digital transmitter before analog threshold and RC delays.

The sync interval is 56 units. Subsequent falling-edge intervals are 12 plus
the corresponding status, Hall or CRC nibble, in units of 3 µs. Each pulse,
including the end pulse, drives low for 9 µs. The next trigger can arrive 90 µs
after the end pulse starts. The CRC covers status and Hall, uses seed 5 and
polynomial 0xD, and is precomputed in firmware for the two fixed readings.

| Request | Status and Hall | CRC | Trace |
| --- | --- | --- | --- |
| 31.5 µs low | `0 A 5 2` | `8` | `address_0` |
| 63 µs low | `1 3 7 C` | `5` | `address_1` |
| 114 µs low | Address 2 absent | — | `missing_address_2` |

The implementation assumes a trimmed timebase, a pull-up and exclusive wire
ownership during the reply. Sensor measurements, startup flags, EEPROM and
other frame configurations are outside the trial. The longer invalid
trigger path includes a 30 µs wait after release. The 210 µs timeout drains
a stuck-low bus before accepting another trigger. Positive vectors probe each
fall and release from both sides, and the missing-address vector checks the
wire throughout the possible reply.

Source [Infineon TLE4998C3/TLE4998C4 datasheet, §13, Tables 21, 24 and 27–28, and Figures 13 and 17](https://www.infineon.com/assets/row/public/documents/30/49/infineon-tle4998c4-datasheet-en.pdf#page=34).

## Bidirectional DShot300 ESC telemetry

`dshot.asm` receives 16 inverted PWM cells, MSB first. Nominal cell length is
3⅓ µs, with 1.25 µs low for zero and 2.5 µs low for one. The receiver uses
a 1.875 µs decision threshold on the measured low interval, rejects
falling-edge intervals outside approximately 3.0–3.667 µs, and requires a
high interval long enough to arm the next edge wait. Allow at least 22 core
clocks between a one-bit rising edge and the following falling edge. A
rejected frame is followed by an 8 µs quiet-high qualification. The receiver
checks the complemented XOR checksum over the three payload nibbles.

Reply starts 30 µs after the nominal end of the request. It carries a 12-bit
electrical-period word and a complemented XOR checksum. Four 4b/5b GCR symbols
are encoded as level transitions, starting with low. The board drives both
levels for 21 cells at 375 kbit/s and releases after the last cell. This uses
the complemented reply checksum specified in the Betaflight DShot guide.
The development API page describes the same GCR format but gives a conflicting
description of the reply checksum.

This endpoint accepts stop and throttle values 48–2047 with either telemetry
request bit. It represents a stopped motor with payload 0xFFF. During throttle
operation the synthetic electrical period in µs is
`(511 - floor(throttle / 8)) << 4`, where 4 is the transmitted three-bit
exponent. There is no motor control or arming sequence. Reserved commands,
extended telemetry, a separate telemetry wire, and other bit rates are
outside the trial.

| Request | Raw reply before GCR | Trace |
| --- | --- | --- |
| Stop | `FFF0` | `motor_stop` |
| Throttle 96 | `9F3A` | `throttle_96` |
| Throttle 1376 | `9530` | `throttle_1376` |
| Corrupt request, then throttle 800 | Released, then `99B4` | `crc_recovery` |

Sources [Betaflight DShot guide, bidirectional DShot section](https://betaflight.com/docs/wiki/guides/current/Dshot#joe-lucid-took-it-further-and-introduced-bidirectional-dshot), [Betaflight development API, eRPM transmission](https://betaflight.com/docs/development/API/Dshot#erpm-transmission).

## Attempt history and limits

First submission took about six minutes. I selected the two protocols and
checked the published timing and framing, wrote both receivers and timed
transmitters, then generated the expected waveforms independently in
`vectors.py`. Before submission I changed DShot frame acquisition to
`marklow` to cover a falling edge during rearming, checked the released line
through the whole absent-address window, and added a dedicated stop case.

The supplied assembler produced 92 SPC words and 220 DShot words at each
rate. A temporary independent Python model of the documented instruction
timing, output compare, and pin synchronization passed all seven vectors
per rate, with initial timestamp offsets 0, 62,000 and 65,529. It checked
another 100 released clocks after each trace and checked for drive during
peer lows. The longest trace is 61,320 cycles. Verification used the
provided assembler and the local model. Exact synchronization and compare
cycle behavior, analog rise time, and device interoperability remain
unverified on hardware. Vector samples allow timing margin around expected
edges.
