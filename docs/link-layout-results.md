# Autonomous Link layout comparison

Each run used 8×4 IHP CMOS5L tiles, one 256 × 16 SRAM and a 60 MHz clock. The modes are selectable after fabrication. Only one mode owns the pins at a time. Resident can use two lanes concurrently within its own mode.

## Matched buffering policy

These builds split small buffer and inverter outputs with six or more loads. Area is the sum of the final standard-cell and macro area, rounded to six decimal places. All three passed Tiny Tapeout precheck. The electrical check separately requires zero fanout, slew and capacitance violations across corners. Positive setup and hold margins alone do not satisfy that check.

| Design and run | Commit | Area (mm²) | Setup (ns) | Hold (ns) | Fanout / slew / cap violations |
|---|---|---:|---:|---:|---:|
| [Three modes](https://github.com/parzi-val/janestreet-asic/actions/runs/52382522190) | `34fe565` | 0.387077 | +5.593 | +0.107 | 0 / 0 / 0 |
| [Add USB](https://github.com/parzi-val/janestreet-asic/actions/runs/52473641356) | `2099cde` | 0.412241 | +4.682 | +0.107 | 1 / 3 / 0 |
| [Add USB and Ethernet](https://github.com/parzi-val/janestreet-asic/actions/runs/52474131873) | `9e435ee` | 0.467627 | +3.189 | +0.105 | 1 / 0 / 0 |

Adding USB increased placed cell and SRAM area by 6.5%. With both protocols the increase was 20.8%. These are changes across whole builds, including placement and buffering effects.

## What the tests demonstrate

The [USB mode](https://github.com/parzi-val/janestreet-asic/tree/2099cde/experiments/autonomous-usb) recognizes a low-speed IN token and sends NAK for a configured address and endpoint. The [combined routed replay](https://github.com/parzi-val/janestreet-asic/actions/runs/52474131873/job/162349363599) exercised a stuffed USB token, both serial receiver boundary cases, the existing Resident and shifter tests, and Ethernet through the chip pins.

[Ethernet mode 4](https://github.com/parzi-val/janestreet-asic/tree/9e435ee/experiments/ethernet-10base-t) reuses the SRAM for one frame at a time. It transmits and receives digital Manchester symbols at 10 Mb/s. The bench checked padding, FCS rejection, GPIO ownership and the 512-byte frame body limit. It rejected 513 bytes and accepted 511 bytes after recovery. The standalone streaming engine accepts up to 1,514 bytes before FCS.

These are simulations. USB enumeration, cable signaling, physical clock tolerance and interoperability with real peers remain unverified. Ethernet needs an external analog interface.

## Should the receivers share CRC logic?

The [synthesis experiment](https://github.com/parzi-val/janestreet-asic/tree/3afc187/experiments/shared-usb-ethernet) reused five Ethernet CRC registers for USB. It reduced mapped area of the two receivers from 21,517.99 to 21,119.46 µm² (1.85%). A second mapping flow saved 0.96%. The difference is small compared with the variation between physical builds. The independent circuits keep their own clock gates. Sharing would require additional control and physical validation, so the combined layout keeps them separate.
