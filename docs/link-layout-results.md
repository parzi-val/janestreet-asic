# Autonomous Link layout comparison

Each run below used 8×4 IHP CMOS5L tiles, one 256 × 16 SRAM and a 60 MHz clock. The modes are selectable after fabrication. Only one mode owns the pins at a time. Resident can use two lanes concurrently within its own mode.

## Five-mode electrical sign-off

[Five-mode build 5860f01](https://github.com/parzi-val/janestreet-asic/actions/runs/52500909332) passed electrical checks, Tiny Tapeout precheck and [routed replay](https://github.com/parzi-val/janestreet-asic/actions/runs/52500909332/job/162442057573). The cell and SRAM area was 0.438891 mm². Worst setup and hold margins were +4.504 ns and +0.105 ns. All three corners reported zero fanout, capacitance and slew violations.

The previous layout had a short buffer net with seven logic loads. One protection diode pushed it over the seven-load limit. The [updated layout script](https://github.com/parzi-val/janestreet-asic/blob/5860f01/evaluation/resident_buffers/resident_buffers.tcl) splits off three loads on local seven-load nets and distributes groups of up to three on longer routes starting at 180 µm. The RTL is identical to `53d52c9`. The additional area relative to the three-mode lead is 35.7%, including the change in buffering.

### Input robustness

[Pin-level probes](https://github.com/parzi-val/janestreet-asic/blob/77319f5/lead/review.md) reproduced the same limitations on portable three-mode RTL and both the three-mode and five-mode functional netlists. The five-mode netlist SHA-256 is `6b1040352ee7a53c0542928badd502bb36eaf543547d4e5ed8f16a7ed878f623`.

* At 115,200 baud, a 100 ns low pulse produced a false UART byte. With a real `42` sent 20 µs later the receiver returned `09 FF`.
* At 125 kbaud and 60 MHz, a five-phase sweep delivered five frames with symmetric edges, three with 25 ns added rising-edge delay and zero with 33 ns. This models asymmetric delays in simulation. It does not establish a measured board tolerance.
* The receiver flags sequence numbers 0 through 19 as stale after packet 100. Stop and re-arm on a known transmitter restart. A sender reboot and a delayed replay can otherwise be indistinguishable.

## Earlier compact layouts

All three compact designs completed routing, passed Tiny Tapeout precheck and passed functional replay on their respective submission netlists. **Only the three-mode lead passed electrical sign-off in this earlier comparison.** The other two remain experiments. No physical board measurements have been made.

| Design and run | Commit | Area (mm²) | Setup (ns) | Hold (ns) | Fanout / slew / cap violations |
|---|---|---:|---:|---:|---:|
| [Three modes on main](https://github.com/parzi-val/janestreet-asic/actions/runs/52477017719) | `1964712` | 0.323335 | +5.482 | +0.108 | 0 / 0 / 0 |
| [Add USB](https://github.com/parzi-val/janestreet-asic/actions/runs/52490764425) | `85fb9ad` | 0.347360 | +5.073 | +0.106 | 1 / 0 / 0 |
| [Add USB and Ethernet](https://github.com/parzi-val/janestreet-asic/actions/runs/52487696938) | `53d52c9` | 0.400416 | +4.177 | +0.105 | 1 / 0 / 0 |

The compact lead removes 2,746 additional signal buffers and saves 16.5% of cell and SRAM area relative to the first corrected layout. It preserves the same RTL and 8×4 allocation. The compact USB variant adds buffers at weak NOR4 outputs. The combined variant uses smaller groups on dispersed nets. These physical differences affect area along with protocol logic.

The final timing reports under `*-openroad-stapostpnr/*/checks.rpt` show one overloaded driver in each experimental build across all three corners. USB pin `_20889_/X` drives ten loads. The combined design's `_22460_/X` drives eight. Both have a limit of seven. These identifiers apply only to the listed runs. A successful precheck alone would miss these violations.

## Matched buffering policy

These builds split small buffer and inverter outputs with six or more loads. Area is the sum of the final standard-cell and macro area, rounded to six decimal places. All three passed Tiny Tapeout precheck. The electrical check separately requires zero fanout, slew and capacitance violations across corners. Positive setup and hold margins alone do not satisfy that check.

| Design and run | Commit | Area (mm²) | Setup (ns) | Hold (ns) | Fanout / slew / cap violations |
|---|---|---:|---:|---:|---:|
| [Three modes](https://github.com/parzi-val/janestreet-asic/actions/runs/52382522190) | `34fe565` | 0.387077 | +5.593 | +0.107 | 0 / 0 / 0 |
| [Add USB](https://github.com/parzi-val/janestreet-asic/actions/runs/52473641356) | `2099cde` | 0.412241 | +4.682 | +0.107 | 1 / 3 / 0 |
| [Add USB and Ethernet](https://github.com/parzi-val/janestreet-asic/actions/runs/52474131873) | `9e435ee` | 0.467627 | +3.189 | +0.105 | 1 / 0 / 0 |

Adding USB increased placed cell and SRAM area by 6.5%. With both protocols the increase was 20.8%. These are changes across whole builds, including placement and buffering effects.

## What the tests demonstrate

The [USB mode](https://github.com/parzi-val/janestreet-asic/tree/85fb9ad/experiments/autonomous-usb) recognizes a low-speed IN token and sends NAK for a configured address and endpoint. The [combined routed replay](https://github.com/parzi-val/janestreet-asic/actions/runs/52474131873/job/162349363599) exercised a stuffed USB token, both serial receiver boundary cases, the existing Resident and shifter tests, and Ethernet through the chip pins.

[Ethernet mode 4](https://github.com/parzi-val/janestreet-asic/tree/5860f01/experiments/ethernet-10base-t) reuses the SRAM for one frame at a time. It transmits and receives digital Manchester symbols at 10 Mb/s. The bench checked padding, FCS rejection, GPIO ownership and the 512-byte frame body limit. It rejected 513 bytes and accepted 511 bytes after recovery. The standalone streaming engine accepts up to 1,514 bytes before FCS.

These are simulations. USB enumeration, cable signaling, physical clock tolerance and interoperability with real peers remain unverified. Ethernet needs an external analog interface.

## Should the receivers share CRC logic?

The [synthesis experiment](https://github.com/parzi-val/janestreet-asic/tree/3afc187/experiments/shared-usb-ethernet) reused five Ethernet CRC registers for USB. It reduced mapped area of the two receivers from 21,517.99 to 21,119.46 µm² (1.85%). A second mapping flow saved 0.96%. The difference is small compared with the variation between physical builds. The independent circuits keep their own clock gates. Sharing would require additional control and physical validation, so the combined layout keeps them separate.
