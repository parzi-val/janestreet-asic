# Cobalt firmware trial

Both programs run at 30 MHz and 60 MHz with GPIO6 as their only output. Both sink GPIO6 or release it to an external pull-up. Neither emits reports. The same image at each rate handles every request for that protocol.

## Nintendo 64 Joybus

[Joybus protocol documentation](https://sites.google.com/site/consoleprotocols/home/nintendo-joy-bus-documentation) specifies an open-drain bus; the [standard controller reference](https://sites.google.com/site/consoleprotocols/home/nintendo-joy-bus-documentation/n64-specific/standardcontroller) identifies the poll command and reply fields.

GPIO6 is the bidirectional DATA line. Firmware receives one eight-bit MSB-first opcode by measuring the low pulse against a 2 µs threshold. Nominal data cells are 4 µs with a 1 µs low for one or a 3 µs low for zero. The host stop is 1 µs low plus 2 µs high. The firmware accepts a short stop pulse and begins its reply 5 µs after the synchronized host stop falling edge. It schedules each reply cell relative to that timestamp, followed by a 2 µs low and 2 µs released controller stop. The vectors check four points in every reply cell, including the stop cell.

- `00` and `FF` return `05 00 02` for a standard controller with an empty accessory port. The controller has fixed input values and no accessory state to reset.
- `01` returns `80 20 12 E8`: A and L held, with signed X/Y positions +18 and −24.
- Unsupported commands and long stop pulses are discarded until a 6 µs gap between falling edges. The vectors send `7F`, check for silence, and then poll.

The receiver expects a clean waveform. It classifies low pulses by duration with a timeout and accepts a stop below the threshold. It does not enforce independent minimum pulse widths or exact high widths. Pak transfers are outside this implementation's scope.

## PlayStation DualShock DAT lane

[GamesX PlayStation controller documentation](https://nakardo.github.io/emu-docs/PlayStation/psxcont/) describes the serial timing. [psx-spx configuration commands](https://psx-spx.consoledev.net/dev/ps1/sio/controllersandmemorycards/controllers-configuration-commands/) and [PS2Tek controller command tables](https://israpps.github.io/ps2tek/PS2/IOP/SIO2/ControllerCMDs.html) document the DualShock configuration transactions and model values.

GPIO0 is active-low ATT, GPIO1 is CLK, GPIO2 is CMD, and GPIO6 is DAT. CLK idles high. Firmware changes DAT after the falling edge and samples CMD after the rising edge. The vectors use 2 µs low and 2 µs high per bit, LSB first, with an 8 µs inter-byte gap and a clock master that continues independently of ACK. ATT frames each command. Firmware bounds each CLK edge wait to 100 µs and samples ATT on both edges. On early deselection the firmware releases DAT when it detects ATT high or when the CLK edge wait expires.

- Device address `01` and digital poll `42` return `FF 41 5A FF 7F`, with Square held. Here `FF` denotes eight released DAT bits.
- Normal-mode `43` with argument `01` gives the poll reply and activates configuration mode when all five bytes have been transferred. The configuration replies for `45` (model) and `47` (parameters) are `FF F3 5A 01 02 00 02 01 00` and `FF F3 5A 00 00 02 00 01 00`, respectively.
- Configuration-mode `43` with argument `00` returns to digital mode after the complete nine-byte exchange. The vectors cover entry, model, and parameters.
- Wrong addresses leave DAT released for the frame. A vector follows one with a valid poll.

Only the DAT lane is implemented under the GPIO6 constraint. A console that waits for a separate ACK pulse requires that signal from another device. Analog state, rumble, config watchdog, and commands outside the listed subset are outside this implementation's scope.

## Attempt history and checks

1. Selected Joybus and PlayStation controller transactions from public wire descriptions. Refined PlayStation scope to DualShock so distinct requests produce distinct payloads on DAT.
2. Assembled both instruction streams at both rates using the supplied assembler. Joybus occupies 96 words. PlayStation occupies 123 words.
3. The first waveform validator run found that local Python rejects the `zip(strict=True)` keyword. Replaced it with an explicit equal-length assertion.
4. Ran a temporary Python model of the documented ISA and both synchronizer sampling phases. All 16 cases passed from fresh state with initial timestamp offsets of 0, 1, and 65,500. The model checked every explicit drive expectation, contention on externally driven GPIO6, zero reports, and release after 100 extra clocks. The test includes 100 startup clocks with idle external levels. The longest trace occupies 36,960 clocks at 60 MHz. The model checks documented instruction behavior only. Hardware execution, physical electrical levels, and interoperability with a console remain unverified.

The work covered protocol reference review, two firmware programs, waveform construction, and local ISA modeling. No external firmware implementation or other project file was used.
