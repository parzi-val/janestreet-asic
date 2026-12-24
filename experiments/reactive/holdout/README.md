# Firmware holdout — Philips RC-5

This holdout tests the [Reactive architecture](../README.md). The current [Resident Lookahead](../../../lead/README.md) has a separate pin suite. RC-5 is outside its verified coverage.

The reactive engine receives the active-low digital envelope from an infrared demodulator on GPIO 6. RC-5 uses a 36 kHz carrier and 889 µs nominal half-symbols. A carrier burst in the first half of a symbol encodes zero, and a burst in the second half encodes one. [Philips SAA3010 specification, Figures 4–5](https://handsontec.com/pdf_files/SAA3010.pdf#page=7) · [STMicroelectronics AN4834, section 1.1](https://www.st.com/resource/en/application_note/an4834-implementation-of-transmitters-and-receivers-for-infrared-remote-control-protocols-with-stm32cube-stmicroelectronics.pdf#page=6) · [Vishay TSOP382/384 datasheet, Figure 1](https://www.vishay.com/docs/82491/tsop382.pdf#page=3)

The firmware waits for an idle interval, finds the falling midpoint of the mandatory start bit, and checks the following 13 Manchester transitions. Every detected midpoint anchors the timing of the next symbol. The firmware divides long timer waits into 444 µs steps to respect the 16-bit timer's signed deadline range at a 60 MHz core clock.

The host loads 47 instruction words through the normal nibble link and starts the engine at register `0x40`. It reads reports from register `0x45`. Tag 9 contains the raw word, with the start, field, and toggle in bits 13–11, address in bits 10–6, and low command bits in bits 5–0. A field of zero selects commands 64–127. Tag 10 contains the partial word from a rejected frame. The receiver re-arms on an idle-high interval of approximately 2 ms. It leaves all GPIOs in input mode.

From the workspace root, run `python3 experiments/reactive/holdout/run.py` using the existing HDL Docker image. The independent pin stimulus uploads the same assembly at 30 and 60 MHz core clocks and sends the following sequence. The host reads all four reports after the last frame.

| Pin stimulus | Half-symbol | Expected report |
|---|---:|---|
| Standard address 26, command 41, toggle 0 | 889 µs | Tag 9, word `0x36a9` |
| Same address and command, toggle 1 | 870 µs | Tag 9, word `0x3ea9` |
| Standard frame with the eighth bit's midpoint removed | 889 µs | One tag 10 |
| Extended address 3, command 82, toggle 1 | 910 µs | Tag 9, word `0x28d2` |

The bench checks GPIO direction, exact report counts and accepted words, engine health, and absence of report drops. The nominal frame spans more than ten 16-bit timer periods at 30 MHz and more than twenty at 60 MHz. The scope is pin-level reception with the clean and malformed envelopes above. Optical demodulation, RC-5 transmit, a full timing tolerance sweep, and nominal transmitter repeat spacing are outside this test.

Run `python3 experiments/reactive/holdout/run.py --sram` to use the IHP SRAM functional model from the local physical PDK. Both memory configurations passed at 30 and 60 MHz.
