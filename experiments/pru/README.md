# PRU-style protocol emulator

Original single-core candidate. Compare its instruction-driven timing with the [current lead’s event rules](../../lead/README.md#pin-event-rules) and the [original measurements](../../docs/original-comparison.md).

The core executes one 16-bit instruction stream from 96 words of writable on-chip program memory. It has eight 8-bit registers, a small ALU, zero and carry flags, a delay counter, two four-byte host FIFOs, and direct access to eight GPIO inputs, outputs and output enables. The protocol fixtures all use this datapath.

## Build and run

From this directory, assemble a fixture with Python 3. The assembler emits one zero-extended 32-bit hexadecimal word per line, starting at address zero.

```sh
python3 tools/assemble.py examples/spi_mode0.asm -o spi_mode0.hex --clock-hz 60000000
tests/run.sh
```

Set `HDL_RUNNER` to the absolute path of the repository's `evaluation/hdl` helper to use its containerized Icarus tools. From the repository root, run the independent wrapper benchmark with `python3 evaluation/run.py pru`.

The assembler supports labels, decimal and prefixed binary or hexadecimal literals, offsets such as `@UART_BIT-4`, and comments beginning with `;` or `#`. A `.repeat COUNT` and `.endr` pair expands an instruction block without nested repeats or internal labels. The assembler derives UART and I²C wait constants from `--clock-hz`. SPI uses fixed cycle counts.

## Host interface

Stop the core, set the program address to zero, write the image words, queue the fixture's TX bytes, and write START. `host_wr` and `host_rd` pulse for one clock with valid address and data. RX read data is combinational and the read pulse removes the byte at the next rising edge.

| Offset | Access | Function |
|---|---|---|
| `00` | Write | Bit 0 starts at PC 0 and initializes execution state. Bit 1 stops and releases GPIO and takes precedence over bit 0. |
| `01` | Read | Bit 0 running, bit 1 TX room, bit 2 RX available, bit 3 sticky fault. |
| `02` | Read/write | Seven-bit program write address, writable while stopped. |
| `03` | Write | Store bits 15:0 while stopped and advance the program write address. Address 95 advances to zero. An address over 95 drops the write. |
| `04` | Write | Enqueue bits 7:0 in TX. A write while full drops the byte and sets the sticky fault. |
| `05` | Read | Read and remove the oldest RX byte. An empty read returns zero. |

Reset clears both FIFOs. START clears the fault and releases GPIO until firmware enables it. START and STOP preserve FIFO contents and program memory. Load program memory before executing it. The shared wrapper synchronizes GPIO inputs.

## ISA

An instruction, branch or call takes one clock. `wait N` occupies exactly N clocks including the instruction. `pop` holds the instruction address while TX is empty, and `push` holds it while RX is full. A call writes the next PC to the selected link register. Nested calls use separate link registers. PCs and targets are word addresses.

| Assembly | Behavior |
|---|---|
| `nop`, `halt`, `fault` | Advance, stop and release GPIO, or stop and release GPIO with sticky fault. |
| `ldi D, I`, `mov D, S` | Load an immediate byte or copy a register. |
| `add D, S`, `sub D, S`, `addi D, I` | Add or subtract modulo 256. ADD/ADDI set carry on overflow. SUB sets carry when no borrow occurs. |
| `and D, S`, `or D, S`, `xor D, S`, `andi D, I`, `ori D, I`, `xori D, I` | Bitwise ALU operations. |
| `shl D`, `shr D`, `rol D`, `ror D` | Shift or rotate through carry by one bit. The outgoing bit becomes carry. |
| `jmp L`, `bz L`, `bnz L`, `bc L`, `bnc L` | Branch unconditionally or on the indicated flag. |
| `btxe L`, `btx L`, `brxf L` | Branch on TX empty, TX nonempty or RX full. |
| `wait N` | Delay 1–4096 clocks. |
| `call D, L`, `ret D` | Call to L using D as link, or jump to the address in D. |
| `set M`, `clr M`, `flip M` | Set, clear or toggle output latch bits selected by mask M. |
| `oe_on M`, `oe_off M` | Enable or release pads selected by mask M. |
| `getc P`, `putc P` | Copy pin P's input to carry or copy carry to pin P's output latch. |
| `in D`, `out D`, `oe D` | Read the input port, write the output latch, or write the output-enable latch. |
| `pop D`, `push D` | Read a byte from host TX or submit a byte to host RX. |

Moves, ALU operations, `in` and successful `pop` update zero. Arithmetic, shifts, rotates and `getc` update carry. The major opcode is in bits 15:12. ALU operations encode D in bits 11:9, S in bits 8:6 and the function in bits 3:0. Immediate operands occupy bits 7:0. Branches use bits 11:9 for condition and bits 6:0 for target. CALL and RET use bits 11:9 for the link register. WAIT stores N minus one in bits 11:0. GPIO and FIFO operations encode their function in bits 11:8 and their operand in bits 7:0.

## Fixtures and limits

| Program | Pins | Host TX | Host RX | Behavior |
|---|---|---|---|---|
| `uart_tx.asm` | TX 0 | Bytes to send | — | UART 115200 8N1, LSB first. Uses 521 clocks per bit at 60 MHz and 260 at 30 MHz. |
| `uart_rx.asm` | RX 1 | — | Received bytes | UART 115200 8N1. Checks the midpoint of the start bit and faults on a low stop bit. |
| `spi_mode0.asm` to `spi_mode3.asm` | SCK 0, MOSI 1, MISO 2, CSn 3 | Bytes to send | One byte per TX byte | Full-duplex controller, MSB first. Six clocks per half-cycle across queued bytes, giving 5 MHz at 60 MHz or 2.5 MHz at 30 MHz. CS stays low for the queued burst. An RX FIFO stall holds SCK idle with CS asserted. |
| `i2c_read.asm` | SCL 0, SDA 1 | Seven-bit address followed by register index | One register byte | Open-drain Fast-mode combined read with repeated START, target ACK checks, clock stretching, and a controller NACK on the final byte. Target NACK produces STOP and fault. Stretch timeout faults and releases both pins. |

For the example I²C read, queue `0x50` then `0x04`. Use external pull-ups. The fixture supports a single controller and reads one byte. Stretch timeout is about 17 µs at 60 MHz or 34 µs at 30 MHz from SCL release. UART RX requires the host to service the FIFO promptly during a continuous stream.

The pin-level suite passed at both clock settings. It covers UART start rejection and framing failure, all four SPI modes at continuous clock through four queued bytes, and I²C repeated START, both directions of NACK, and clock-stretch resume and timeout. In the shared wrapper benchmark, the shortest observed I²C period was 153 clocks at 60 MHz and 78 clocks at 30 MHz, corresponding to peak rates of about 392 kHz and 385 kHz.

Generic Yosys synthesis of the core reported 5,459 cells and 1,735 flip-flops. The frequency figures describe cycle-level simulation. IHP placement, routing, pad electrical behavior and physical timing closure require separate verification.

## Shared coverage results

UART TX/RX, SPI controller modes 0–3, and I²C controller read, stretch and NACK passed at 30 and 60 MHz. The baseline also passed the programmed edge-triggered pulse test.

The [SPI target fixture](../../evaluation/spi_target.py) passed 32 full-duplex bytes in all four modes at 2 MHz SCK, with 16 arrival phases, a modeled 10 ns pad round trip and 8 core clocks of CS setup. The mode-specific program polls the peer’s clock and preloads the first MISO bit before selection. The tested programs use a configured frame length.

The [64-word DS18B20 program](examples/onewire_sensor.asm.in) passed the unmodified Arduino OneWire driver at 30 and 60 MHz. The driver received the full scratchpad, validated the good CRC, and rejected the injected bad CRC. The firmware serves Skip ROM, Convert T and Read Scratchpad through open-drain GPIO 6.

Unported fixtures include adaptive serial, the telemetry-heavy and concurrent 1-Wire cases, DallasTemperature retries, concurrent I²C target and SPI, RC-5, and the low-speed USB reply. [Coverage matrix](../../evaluation/README.md#recorded-results)
