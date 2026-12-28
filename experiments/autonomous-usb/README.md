# Autonomous low-speed USB IN-to-NAK

This optional fourth mode of [Autonomous Link](../lookahead-controller/LINK.md)
answers a low-speed USB IN token addressed to one configured address and
endpoint. The host sets the target and starts the engine. Each reply is
generated using hardware alone while the host is idle.

The mode runs at a 60 MHz core clock and maps D− to GPIO 0 and D+ to GPIO 1.
The [edge sampler](../edge-recovery/README.md) aligns to J/K transitions
and measures the SE0 delimiter. The USB state machine checks SYNC, decodes
NRZI and bit stuffing, and verifies the token length, IN PID and CRC5.
The transmitter waits 84 core clocks after accepting the delimiter and
cancels the pending response if the sampled pair leaves J before transmit.
It drives the two pins together for SYNC, the NAK PID, two bit times of SE0
and one bit time of J. It then releases the pair. The receiver ignores the
local transmission. The mode has its own clock gate and uses no program
store or SRAM.

## Host registers

Write 3 to mode register `0x38` while the other engines are stopped and
their pins are released. These registers are then available over the
existing nibble host link.

| Register | Meaning in mode 3 |
| --- | --- |
| `0x40` | Write 1 to start and clear counters, or 2 to stop and release the pins. |
| `0x41` | Running in bit 0, response pending or driving in bit 1. |
| `0x42` | While stopped, set address in bits 6–0 and endpoint in bits 10–7. |
| `0x45` | Saturating counts of completed replies in bits 15–0 and rejected packets in bits 31–16. |

Valid IN tokens for other targets are ignored. Stop before selecting
another mode. The pin fixture verifies that host attempts to change mode
or reconfigure the target while running are ignored.

## Reproduce

With Icarus Verilog and Python 3 on the path, run from the repository root.

```sh
bash experiments/autonomous-usb/run.sh
```

The portable and IHP SRAM-backed RTL simulations each replay 16 launch
phases, five peer rate offsets from −1.5% through +1.5%, and nominal and
680 ns accepted delimiters. Each 128-token sweep produces exactly 16 NAKs
and rejects 80 malformed packets, including a bad CRC, a bad PID, a short
delimiter, a truncated token and extra data before the delimiter. The bench
checks every response symbol and pin-release cycle, checks for simultaneous
drive, and retargets the responder to address 1 and to the stuffed token at
address 127 endpoint 15. The measured turnaround from peer SE0-to-J to
device J-to-K is 1.483–1.500 µs.

The Tiny Tapeout export explicitly opts into this mode.

```sh
python3 evaluation/export_tt.py resident-pin-rules --sram --byte-frames \
  --fifo-exchange --repair --output build/tt-autonomous-usb
python3 experiments/lookahead-controller/stage.py build/tt-autonomous-usb --usb
```

The Resident electrical workflow enables USB and replays the same pin
fixture on the final submission netlist. After `lead/run.py` stages the
netlist and functional cell models for the resident replay, run
`bash experiments/autonomous-usb/run.sh --routed` to repeat the USB replay.

The staged RTL replay with IHP integrated clock-gate and SRAM functional
models passed the −1.5% peer-rate sweep with the 680 ns delimiter. Evidence
covers one transaction on simulated digital pads. Routing, board electrical
behavior, bus reset, enumeration and USB-host interoperability remain unverified.
