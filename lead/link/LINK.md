# Autonomous serial receiver

This experiment adds a third engine selection to Gated Combined. A host
selects a receive pin, CRC polynomial and timing bounds once. The receiver
then measures the speed of each packet, samples bytes, verifies checksums
and emits timestamped reports while the host stays idle.

**Scope.** The device must speak the [existing training protocol](../../experiments/reactive/examples/adaptive_link.asm).
It can change baud between packets. The receiver assumes idle high, 8N1
and least-significant bit first. It cannot infer an arbitrary protocol,
correct corrupted data or reconstruct missing payloads.

## Wire format

1. Hold the line low for at least 160 µs. Return high for two bit periods.
2. Send 0x55. The first interval gives the bit period. The remaining eight
   intervals must be in range and within two core clocks of that first value.
3. Send one sequence byte, one payload byte and CRC-8/MAXIM over those
   two bytes. The example uses reflected polynomial 0x8C with an initial
   value of zero. The fixture allows two high bit periods after each byte,
   including the stop bit.

The decoder samples the start bit at half a bit time and each subsequent
bit at one-bit intervals. A new break rearms it after malformed traffic.
Only accepted frames change the published period or sequence anchor. A
modulo-256 offset from the next expected sequence in the range 1–127
reports a gap. Offsets 128–255 are treated as stale or duplicate packets.
A gap may include an earlier CRC failure. The two events describe different
observations and should not be added to estimate total loss.

## Hardware cost and ownership

Mode register 0x38 selects Resident (0), shifter (1) or autonomous receive
(2) while all engines are stopped and pins are released. Reset selects
Resident. The new engine has its own clock gate. It takes the existing
256 × 16 SRAM and stores 64 reports in four-word slots. A record contains
data, a timestamp, a tag and one unused word. A full ring preserves unread
entries and increments a saturating dropped-report count. **Reload Resident
tables before using them again.** The receiver cannot run alongside either
other engine.

## Programming

The [RP2350 helper](../../lead/board/autonomous_link.py) accepts an initialized
ResidentHost. Set the core frequency to match the actual clock. The default
input is GPIO6 on the protocol side of the chip.

```python
import autonomous_link as link

link.arm(host, clock_hz=60000000, pin=6)
# The peer can now send a burst while the host is idle.
reports, dropped = link.stop(host)
```

The [single-board demonstration](../board/README.md#single-board-autonomous-link-demonstration)
drives the receiver locally from the RP2350B. Use `link.drain(host)` during a long run to avoid filling the ring. Each
result includes the 16-bit core tick count at report creation, modulo 65536.
Subtract timestamps modulo 65536 only for intervals shorter than one wrap.

| Register | Meaning in mode 2 |
|---|---|
| 0x40 | Write 1 to start a fresh run, 2 to stop. Drain before changing modes. |
| 0x41 | Running bit 0, front ready bit 1, overflow bit 2, queue depth bits 10–4 |
| 0x42 | While stopped, set minimum period bits 9–0, maximum bits 19–10, GPIO bits 22–20 and reflected polynomial bits 30–23 |
| 0x43 | While stopped, set minimum break clocks in the low 16 bits and silence clocks in the high 16 bits |
| 0x45 | Pop a report when ready. Bits 19–16 give the tag, bits 15–0 the value |
| 0x46 | Dropped reports since start, distinct from missing wire packets |
| 0x48 | Timestamp of last popped report |
| 0x49 | Current 16-bit tick count while running |

Tags 1–7 follow the shared fixture. They report verified period in clocks,
accepted sequence and payload, first missing sequence and count, rejected
CRC byte, malformed training or framing, 900 µs of silence after reception,
and stale sequence. For two-byte values the sequence occupies the high byte.

## Reproduction

From the repository root, run `bash lead/link/test_link.sh`
with Icarus and Python 3. This uses the same host configuration generator as
the board helper and tests both portable RTL and the functional SRAM model.
For the existing Resident and shifter regressions run
`python3 lead/run.py --native --fifo-exchange --lookahead --controller`.
The Resident electrical workflow stages this branch's combined design,
then runs the routed tests against its exact submission netlist.

## Verified results

The [corrected 8×4 layout](https://github.com/parzi-val/janestreet-asic/actions/runs/52477017719)
at `1964712` passed precheck, routed protocol replay, LVS, routing, power
connectivity and electrical checks. Setup and hold margins at 60 MHz were
+5.482 ns and +0.108 ns. All three corners had zero fanout, capacitance
and slew violations. Six receiver cases including both boundary regressions
passed on the routed netlist at each of 30 and 60 MHz.

The standard cells and SRAM occupy 0.323335 mm². This saves 16.5%
relative to the [first corrected layout](https://github.com/parzi-val/janestreet-asic/actions/runs/52382522190)
at 0.387077 mm². Both use the same RTL and 8×4 footprint. The earlier
layout split every small buffer and inverter output with six or more
loads to leave room for protection diodes. The compact layout keeps short
local branches intact and retains extra buffering at SRAM outputs and
on longer routes. The number of extra signal buffers fell from 3,068 to
322. Both [board program replays](../board/README.md) passed.
Physical measurements are pending.

### Earlier receiver layout

The [8×4 Tiny Tapeout build](https://github.com/parzi-val/janestreet-asic/actions/runs/52082975622)
at `065c151` passed precheck, timing, electrical checks, routing, LVS, power
connectivity and routed functional replay. Standard cells and SRAM occupy
0.321153 mm², up 17.2% from [Gated Combined](https://github.com/parzi-val/janestreet-asic/actions/runs/52049602501).
At 60 MHz the worst setup and hold margins were +4.884 ns and +0.114 ns.
Fanout, capacitance and slew violation counts were all zero.

The routed receiver passed the adaptive, malformed training and rate range
fixtures at both 30 and 60 MHz. After a change from 125 to 250 kbaud it
reported the first verified packet 10,211 cycles after training began at
60 MHz (170.2 µs) and 5,111 cycles at 30 MHz (170.4 µs). The host stayed
idle during the burst. Both runs delivered two valid packets, rejected
the corrupt and duplicate packets and reported a two-packet gap starting
at sequence 255. The same layout passed 29 shifter and eight Lookahead
checks.

The later recovery and ring stress fixtures passed in portable and SRAM
RTL simulation. They were added after this layout run. No physical board
measurements have been made.

## Receiver boundary revision

The revised receiver fixes two boundary cases. Once publication of a verified packet begins, STOP lets the
receiver finish the gap, rate and packet sequence. A full queue can still
drop individual reports. Check the drop counter. A STOP earlier in reception
can still discard the incomplete frame. Wait for running to clear before
switching modes.

If the silence threshold expires during malformed training, the receiver
reports silence once when it returns to idle and the line is still high.
The minimum legal 256/257-clock break and silence pair exercises this case.
Run `bash lead/link/test_link.sh` for these two cases, concurrent polling
through timestamp wrap, mid-frame reset and the original fixtures.
