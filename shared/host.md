# Tiny Tapeout host link

The demo board host sends four bits per handshake. `ui_in[3:0]` carries a nibble, `ui_in[4]` is the request toggle, and `ui_in[5]` marks the first beat of a frame. `uo_out[3:0]` carries the read reply and `uo_out[4]` echoes the accepted toggle. Other dedicated inputs and outputs are reserved. The eight `uio` pins are protocol GPIOs. I²C and other open-drain connections require external pull-ups on the corresponding lines.

1. Hold request at zero while resetting or deselecting the chip. Reset clears control state and FIFO pointers. Upload the program before starting execution after power-up or selection.
2. Set the input nibble and frame-start flag at least two core clocks before toggling request. Hold both stable until ACK matches request. Sample read data after ACK has settled with the host's GPIO input timing. Each accepted beat toggles ACK exactly once.
3. Send opcode `0` for read or `1` for write with the first-beat flag set. Send two address nibbles with the flag clear, least significant first.
4. Send eight data beats with the flag clear. Writes send the 32-bit payload least significant nibble first. Reads send eight dummy nibbles and collect the eight reply nibbles in the same order. RX FIFO reads pop once, on the first reply beat. A new first-beat flag restarts framing.

| Byte offset | Action |
|---|---|
| `0x00` | Write bit 0 to START at the entry point. Write bit 1 to STOP and release outputs. If both are set, STOP wins. |
| `0x01` | Read status. Bits 0–3 are running, TX space available, RX byte available, and fault. |
| `0x02` | Set the writable program word pointer. |
| `0x03` | Write a program word while stopped. The pointer advances after each accepted write. |
| `0x04` | Push the low byte into the TX FIFO. Poll TX space before writing. |
| `0x05` | Read and pop one RX FIFO byte. Poll RX availability before reading. |

The dual PIO implementation uses `0x10` as the base for the second lane. Candidate-specific registers and program formats are documented with each implementation. GPIO inputs are synchronized to the core clock, so external signals need enough setup and hold time for the programmed sample point. The benchmark streams preloaded four-byte SPI bursts through the pins. Sustained host throughput depends on the board host's handshake rate and FIFO service.

## Optional byte transfers

Build with `TT_HOST_BYTE_FRAMES` to add opcode `2` for an 8-bit read and opcode `3` for an 8-bit write. These use the same two address nibbles, followed by two data nibbles in low-to-high order. The byte write zero-extends the value and commits on the second data beat. The byte read returns the low eight bits of the addressed register and performs its read side effect on the first data beat. Use the full-width opcodes for accesses that need the upper bits. Both frame widths use the same request and ACK timing and can be interleaved.
