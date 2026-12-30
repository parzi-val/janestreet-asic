## How it works

Resident + Reactive is a programmable peripheral emulator. An external host uploads a program after reset and connects a test device to the eight bidirectional pins. The host can then leave the time-critical work to the chip.

* Mode 0 starts with two stopped lanes. Each lane has eight fast rules for pin edges and timer deadlines. A rule can change state, set an output or shift data. A miss uses a shared table. An optional SPI configuration uses the same memory for replies or a running CRC.
* Mode 1 runs an uploaded 16-bit program alongside a programmable shifter. For example, the program can emulate a temperature sensor and intentionally send a bad checksum while the shifter generates a separate transfer.

The modes share a 256 × 16 SRAM. Stop both engines and release all outputs before changing modes. Reload shared memory after switching or losing power. The design uses a 60 MHz clock.

## How to test

1. With the DUT selected, hold HOST_REQ low and assert the active-low reset. Release reset and wait at least four clocks. Keep unused dedicated inputs low.
2. Send each nibble on dedicated inputs 0–3. Assert input 5 only for the first nibble. Set the nibble and flag at least two clocks before toggling input 4. Hold them until output 4 matches the request. Read the reply on outputs 0–3 after acknowledgment.
3. Send opcode 1 to write or 0 to read, two address nibbles, then eight data or dummy nibbles. Send least significant nibbles first. Read register 0x38 and check for zero. Write 1 to 0x38 and check that it reads back as 1.
4. For a simple firmware test, write 0 to 0x42. Write the three words 0x102A, 0x9020 and 0x0020 in order to 0x43. Write 1 to 0x40. Wait 20 clocks. Read 0x45 once and expect 0x0001002A. This program loads 42, reports it with tag 1 and halts.
5. Write 2 to both 0x40 and 0x00 to stop the engines. Write zero to 0x38 to restore the reset mode.

The [project guide](https://github.com/parzi-val/janestreet-asic/tree/main/lead) includes the register map, assemblers, example programs and board self-test.

## External hardware

The register test needs a digital host and clock only. For protocol experiments use appropriate pull-ups for open-drain signals and any required external transceiver or level shifter. Check pin ownership before connecting an external driver. The GPIOs carry digital signals only.
