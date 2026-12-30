# Reactive protocol emulator

Reactive was the previous lead. It remains the reference for adaptive reception, driver fault injection and the RC-5 holdout. [Resident + Reactive](../../lead/README.md) is the current lead. [Compare candidates](../../README.md#all-candidates).

This candidate pairs the verified timer and shifter with a separately programmable reaction engine. The shifter keeps steady transfers running. The reaction engine timestamps synchronized pin transitions, runs short programs against the clock, and schedules a GPIO action for an absolute deadline. Each engine has its own program store and can own a disjoint group of output pins. Either engine can observe all eight inputs.

## Demonstrations

- `examples/adaptive_link.asm` receives a numbered, checksummed serial link that can change speed between messages. Each packet starts with a long low break and an 8N1 `0x55` training byte, followed by 8N1 sequence, payload, and CRC-8/MAXIM-DOW bytes. It measures the period across eight bit times between rising edges and checks all nine training intervals against that estimate. It accepts 2.5–10 µs per bit, with each interval within one sixteenth of the estimated period, rounded down to whole core clocks. It publishes a rate change only after a valid frame. A fixed-rate build uses the same packet format and checks. Set `-D FIXED_PERIOD=8us` to run that control.
- `examples/onewire_sensor.asm` impersonates a scoped DS18B20 target using open-drain GPIO 6. The program recognizes a standard-speed reset, schedules a presence pulse, and implements Skip ROM followed by Convert T or Read Scratchpad. It returns the fixed 85 °C scratchpad. Set `-D SCRATCH_CRC=0x1d` to load a fault scenario with the same data and a deliberately wrong checksum. This subset covers a single addressed test device using Skip ROM. ROM search, address matching, scratchpad writes, alarm search, overdrive, and parasite power are outside the demonstrated coverage.

Within a session the adaptive program updates its sequence anchor only after a verified frame. It treats modulo-256 forward distances of 1–127 as gaps and distances of 128–255 as old or duplicate traffic. A checksum failure and a subsequent gap can describe the same message. To restart at any sequence number, the sender leaves the line high for at least the configured `IDLE` window (900 µs by default) while the receiver waits for a break. The next CRC-valid frame establishes a new anchor. If the receiver had already accepted traffic, it delivers this frame as tag 9 instead of tag 2, even when the sequence and payload match the previous packet. A host can reject that possible duplicate or accept a restart. No gap is inferred across this boundary. Update host decoders when loading this firmware. A held-low line can trigger the same timeout report and preserves the existing anchor. The firmware reports at most one timeout between accepted frames. The peer supplies a new training header after every break.

## Recovery result

The peer sent a valid packet at 125 kbaud, a corrupt one at that rate, a valid packet at 250 kbaud after skipping one sequence number, and a duplicate at 250 kbaud. The host left the emulator alone through the entire sequence and the subsequent silence. At each core frequency, the adaptive receiver delivered both verified packets and the fixed 125 kbaud build delivered one. Neither delivered corrupt or duplicate data in this test. The adaptive receiver rejected the corrupt packet, reported two missing sequence numbers starting at 255, and delivered the first valid packet at the new rate 174 µs after its training start at a 60 MHz core clock and 178 µs at 30 MHz. Missing payloads would need to be retransmitted by the peer.

The stock OneWire v2.3.8 driver completed reset, Skip ROM, Convert T, and Read Scratchpad against the simulated GPIOs. Its checksum check accepted the good profile and rejected the faulty profile at both core frequencies. The Arduino API shim provides pin and time functions. [OneWire source revision](https://github.com/PaulStoffregen/OneWire/tree/72249e22ef9092b0750e303d266199965a89e500)

## Firmware holdout

An independent implementer chose [Philips RC-5](holdout/README.md) after the instruction set and pin timing were frozen. The 47-word program receives a demodulated infrared signal. It checks Manchester transitions, reports the address, command and toggle bits, and re-arms after a missing midpoint. It passed nominal, toggle, extended-command and malformed-frame cases with the same firmware at 30 MHz and 60 MHz. The host uploaded the program once and left the receiver alone until the entire four-frame sequence completed.

## Program and inspect through the host link

Use the shared Tiny Tapeout nibble handshake. Write an ownership mask at `0x20` with both engines stopped, then use the selected engine's host registers. For either example, the mask is `0x40` for GPIO 6. In the adaptive receiver the pin is used as input. Assemble a program at the board clock frequency, write zero to `0x42`, write each 16-bit instruction through `0x43` while stopped, and write 1 to `0x40` to start.

```sh
python3 experiments/reactive/tools/assemble.py experiments/reactive/examples/onewire_sensor.asm -o build/onewire.hex
```

| Address | Operation |
|---|---|
| `0x00`–`0x07` | Original shifter registers. |
| `0x20` | Reactive output pin mask. Writes accepted with both engines stopped. |
| `0x40` | Bit 0 restarts the reaction engine and clears its reports. Bit 1 stops it, cancels scheduled drive, and releases its pin. STOP takes priority. |
| `0x41` | Bits 0–3 carry running, queued report, fault, and pending action. Bits 7–4 carry queued report count. |
| `0x42`, `0x43` | Program write pointer and word port. Writes at `0x43` advance the pointer modulo 256. |
| `0x45` | Read one report. Bits 19–16 carry the tag and bits 15–0 carry the payload. Reading pops the oldest report and captures its timestamp at `0x48`. |
| `0x46` | Saturating count of dropped reports after report storage fills. Timing and pin actions keep running. |
| `0x47` | Timestamp of the last successfully awaited edge. |
| `0x48`, `0x49` | Timestamp of the last popped report and the live clock counter. |

| Example tag | Event data |
|---|---|
| 1 | New validated bit period in core clocks. |
| 2 | Accepted sequence and payload byte. |
| 3 | First missing sequence and number of missing values. |
| 4 | Checksum failure and received checksum. |
| 5 | Rejected training (`1`) or character framing (`2`). |
| 6 | No new frame during the configured idle window. |
| 7 | Old or duplicate sequence. |
| 8 | 1-Wire presence pulse release deadline. |
| 9 | First valid packet after losing a prior sequence anchor to high idle. Same fields as tag 2, with no extra FIFO entry. |

Reports use an eight-entry FIFO. Absolute times are 16-bit core-clock timestamps and wrap. When calculating an absolute wait or scheduled action, keep the requested time within 32,767 clocks of its issue. A late request executes immediately. At most one pin action is queued. Scheduling a second action waits for the first slot to clear. An immediate drive overrides a pending action. Stalls on input edges or scheduling do not stop the independent output compare. All inputs have the shared two-flop synchronizer. An edge wait starts when the engine executes that instruction. Each program initializes the scratch words it uses.

## Firmware instruction reference

The reaction engine has eight 16-bit registers, sixteen 16-bit scratch words, and 256 writable 16-bit instructions. Each instruction has a fetch cycle and an execution cycle. Waits can extend the execution cycle. In operands, `r0` through `r7` refer to registers. `li` expands to two words. `.equ` defines a constant. Time operands accept an integer number of cycles or an integer value with `ns`, `us`, or `ms`, rounded up at the assembly clock.

| Instructions | Behavior |
|---|---|
| `li R, N`, `ldi R, N`, `lhi R, N`, `addi R, N` | Load a 16-bit word, load and zero-extend its low byte, replace its high byte, or add a signed byte. `addi` sets zero. |
| `mov/add/sub/xor/and/or R, S`, `cmp R, S`, `cmpi R, N` | Register arithmetic, or comparison with a register or unsigned byte. Set zero. Subtraction and comparison also set unsigned less-than. |
| `shr/shl/ror/ror8/swap R` | Shift, rotate through the last-bit flag, or swap bytes. `ror8` rotates the low eight bits through the flag and clears the high byte. Shifts and rotates put the shifted-out bit in the flag. |
| `input P`, `output P`, `sample R` | Select the input and output pins, or sample the selected input into `R`, zero, and last-bit. Selecting an output releases it. |
| `drive release/low/high`, `drivebit R` | Drive the selected pin in a chosen mode, or drive low for bit 0 and release for bit 1. |
| `now R`, `timeout R`, `rise/fall/edge R`, `marklow R` | Read the clock, configure the edge-wait limit, or await and timestamp an edge. `marklow` also returns the saved falling-edge timestamp when the wire is already low. This lets firmware find the start of a break that arrived during its previous packet processing. Edge waits set zero on timeout. An edge on the expiry clock takes priority. |
| `until R`, `at R, release/low/high` | Wait until an absolute time, or arm the independent pin action for that time. |
| `jmp/bz/bnz/blt/bge/bbit/bnbit LABEL` | Jump unconditionally or on zero, nonzero, unsigned less-than, greater-or-equal, last bit set, or last bit clear. |
| `call R, LABEL`, `ret R` | Jump through a subroutine while storing or using the return address in the supplied register. |
| `load R, SLOT`, `store R, SLOT`, `report TAG, R` | Read or write a scratch word, or emit a monitoring record. |
| `nop`, `halt`, `fault` | Advance, stop safely, or stop safely with a host-visible fault. |

## Reproduce

From the workspace root, run `python3 experiments/reactive/tests/verify.py` and `bash experiments/reactive/tests/arduino.sh` using the HDL Docker environment described in the root README. The serial peer tests the supported rate endpoints, rate changes, bad checksum, sequence gap across wrap, duplicate, silence, and malformed training. It also checks seeded variations in baud, phase, payload, and rising-edge delay, including 25 ns and 33 ns delays at 125 kbaud. The restart test drives sequence 100 followed by 0 before and after high idle. The 1-Wire peer also exercises continued replies with a saturated report FIFO and a four-byte SPI transfer during a presence pulse. The runner exercises all nine shared shifter cases on the same combined top. Test code drives the protocol pads and uploads the programs through the host pins. Use `verify.py --netlist PATH` for a zero-delay IHP netlist from the physical flow.

## IHP SRAM implementation

The two implementations share the same instruction set, fetch and execute schedule, size, host registers, and firmware images. The portable program store uses standard cells. The IHP option uses the foundry's 256 × 16 single-port SRAM to register the currently fetched instruction. The host writes only while the reaction engine is stopped, so fetch and upload use the same port. Each demo loads its program after hardware reset.

```sh
python3 evaluation/export_tt.py reactive --sram --output build/reactive-tapeout
python3 experiments/reactive/tests/verify.py --sram
bash experiments/reactive/tests/arduino.sh --sram
python3 experiments/reactive/holdout/run.py --sram
```

The SRAM tests use the IHP functional models under `build/physical-pdk/ihp-sg13cmos5l/libs.ref`. The exporter stages the macro placement, black box, and power-stripe plugin from a pinned Tiny Tapeout example. For local hardening, attach the Tiny Tapeout support tools as `tt/`, run `python tt/tt_tool.py --pdk ihp-sg13cmos5l --create-user-config`, and launch LibreLane from the staged project root with that directory on `PYTHONPATH` so it discovers the plugin. [Tiny Tapeout CMOS5L SRAM example](https://github.com/TinyTapeout/ttihp-cmos5l-sram-example/tree/15ac9bc8560384d1ca7b24e5df0b7b82357d98db)

## Shared coverage results

The portable and IHP SRAM-backed simulations passed all 12 coverage rows. They passed UART TX/RX, SPI controller modes 0–3, I²C controller read, stretch and NACK, adaptive serial, and the 1-Wire wire and stock-driver cases. They also passed concurrent 1-Wire and SPI, DallasTemperature retries, the stock-driver I²C target during SPI, RC-5, and low-speed USB IN-to-NAK. The shared shifter firmware added 32-byte SPI target streaming at 2 MHz in all four modes, with a 60 MHz core clock and modeled pin delays. [Coverage matrix](../../evaluation/README.md#recorded-results)

## Physical verification

The 8×4 IHP SG13CMOS5L SRAM layout routed at 60 MHz in LibreLane 3.1.0rc1. Extracted timing across three process corners gave +1.125 ns worst setup slack and +0.083 ns worst hold slack. OpenROAD reported zero final routing violations and zero antenna-violating nets. The routed layout uses 0.215 mm² of standard cells and 0.028 mm² of SRAM. The KLayout GDS SHA-256 is `96be54b05cb1a3cb9c5dbf9b7bbccef49ad72bc4792d340c72219fe281b8a15a`.

Netgen matched the extracted top-level circuit to the schematic with the SRAM represented as a foundry macro. OpenROAD's post-clock-tree power checker flagged nine VPWR shapes and Magic extraction reported 22 obstruction overlaps at the SRAM. A KLayout geometry inspection found zero drawing-metal overlap in every flagged rectangle in the foundry macro GDS. The exported GDS passed all ten Tiny Tapeout prechecks locally. The IHP SG13CMOS5L rule deck reported zero violations. The [original shifter verification report](../../docs/shifter-signoff.md) covers the prechecked alternative.

## Rebuilding the Reactive reference

The [Reactive GDS workflow](../../.github/workflows/tinytapeout-gds.yml) stages the 8×4 SRAM design at 60 MHz. It uses the official Tiny Tapeout action and pins LibreLane to `3.1.0.dev4` following the [passing SRAM example](https://github.com/TinyTapeout/ttihp-cmos5l-sram-example/actions/runs/42110088562). The historical physical verification above describes the earlier build.

If hardening reaches the runner time limit, use the Tiny Tapeout flow locally. On a separate branch place the matching files at `gds/tt_um_js_protocol_emulator_reactive.gds` and `lef/tt_um_js_protocol_emulator_reactive.lef`. Start **Tiny Tapeout GDS** with **Package GDS and LEF from the selected ref** checked. The custom GDS action packages those files for precheck. This option applies to Reactive. [Jane Street design guidance](https://blog.janestreet.com/protocol-emulator-asic-competition/#design)
