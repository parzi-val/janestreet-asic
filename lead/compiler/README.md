# Resident protocol compiler

Write protocol behavior as named state transitions in Python and emit register writes for the two Resident lanes. The compiler assigns state IDs, places rules in the eight resident rows or the lane’s half of SRAM, and clears any unused resident rows from the previous program.

From the repository root, with Python 3.9 or newer, generate a write file and a placement report.

```sh
python3 -m lead.compiler --report i2c-read --address 0x42 --data 0xa7 > i2c.hex
python3 -m lead.compiler spi --mode 3 --crc8 > spi-crc.hex
python3 -m lead.compiler uart-tx --baud 115200 --data 4200a5ff > uart.hex
```

The write format is two hexadecimal columns per line for register address and value. The report goes to standard error and lists state IDs, explicit rule placement and the number of implicit SRAM self-loops. Run `python3 -m lead.compiler --help` for the full example list.

## Write a protocol

This program mirrors incoming high and low pulses from GPIO0 onto GPIO1. The output starts released and begins driving after the first input edge.

```python
from lead.compiler import Drive, Event, Protocol, Rule, compile_protocol

program = compile_protocol(Protocol(
    lane=0, input_pin=0, output_pin=1, initial="waiting",
    rules=(
        Rule("waiting", Event.RISE, "waiting", Drive.HIGH),
        Rule("waiting", Event.FALL, "waiting", Drive.LOW),
    ),
))
print(program.hex_writes(), end="")
```

A rule specifies its source state, event and target state. Set `timer=N` to reload the timer for N ticks, `timer=0` to disarm it, or leave it unspecified to preserve the countdown. Set the protocol’s `divider` for clocks per tick and `initial_timer` for ticks at START. Reloads use the running divider phase, so the first tick after a reload can arrive early. An input edge wins if it coincides with timer expiry.

Set `open_drain=True` to use `Drive.LOW` and `Drive.RELEASE` with a pull-up. The `secondary_pin` option disables the timer and enables both secondary edge events while the primary pin is high. A rule can set `sample=(expected_level, mismatch_state)` to choose a different state if the sampled secondary level differs. The I²C example uses this to match a read address and the controller’s ACK.

Use `"*"` as a source for an event shared by all states. An exact resident rule wins over a wildcard for the same event. Place exact rules in SRAM with `sram=True` when the wire timing allows an arbitrated lookup. Rules that shift bits must be resident. An SRAM rule cannot override a resident wildcard. The compiler reports a conflict or overflow with the affected state and event.

For framed UART receive, set `check_start=True` on the SRAM timeout rule that samples the center of the start bit. A high primary input returns the lane to `initial` and disarms the timer. A low input applies the rule normally.

For an unhandled state and event, ordinary lanes execute an SRAM self-loop that keeps the timer and pin drive. These loops count as retired events and can cause a closely following event to drop while SRAM is busy. Use explicit resident rules for fast paths, including any ignored pin edges that must retire promptly. The placement report describes resource use. Confirm protocol timing with pin simulation.

## Load a program

Select Resident mode 0 using register `0x38` on the combined device. Stop both lanes before programming the shared SRAM. When changing from Autonomous Link receive, drain its reports and stop the receiver before changing modes. Any resident program that uses SRAM must be reloaded after receiver use.

Pass `program.writes` to the [board host’s `load` method](../board/resident_host.py) or to another host implementing the [nibble handshake](../../shared/host.md). Run the Python compiler on your development machine. Its resulting register list can be transferred to the MicroPython host. Send the address/value pair `program.start` once the peer is ready. To run two protocols concurrently, compile a program for each lane, load both lists, and then send both START writes. Each lane owns output GPIOs 0–3 or 4–7 and can observe either bank. Account for shared wires when choosing pins.

The [examples](examples.py) cover FIFO SPI target and autonomous lookup, UART receive and transmit, read-only I²C, and 1-Wire reset and presence. An SPI response table takes the lane’s entire 128-word SRAM bank and requires resident coverage for incoming events. CRC feedback indexes the table with the input byte XOR the previous result. UART uses 8N1 and an active-high qualifier. The one-wire example assumes a 60 MHz core and an external pull-up.

## Verify

```sh
python3 -m unittest lead.compiler.test_compiler
python3 -m lead.compiler.test_pins
python3 -m lead.compiler.test_pins --models build/sram-models
```

The pin tests use `iverilog` and `vvp` on PATH. With `--models`, the runner also verifies the pinned IHP SRAM models, fetching them when absent. The existing Resident bench loads compiler output through the Tiny Tapeout interface on the combined top and checks actual GPIO activity. It covers all SPI modes in both bit orders, simultaneous dual-lane SPI lookup and CRC, UART RX and TX, start glitches, and concurrent echo at two baud rates, addressed I²C at 100 and 400 kHz, and recurring 1-Wire presence pulses.
