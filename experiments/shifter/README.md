# Configurable hardware shifter

Original candidate and the transfer engine used by [Reactive](../../reactive/README.md). [Resident Lookahead](../../lead/README.md) is the current lead. [Compare the architectures](../../README.md#all-candidates).

The supervisor loads a transfer into a shared timer and shift engine. The engine launches and samples cells, handles optional framing, and transfers bytes through independent four-entry TX and RX FIFOs. It can shift up to 4096 words per instruction. The supervisor handles pin-level transitions such as START, STOP, and chip select, plus branches on sampled tails.

Each cell has a first interval at the idle clock level and a second interval at the active level. The engine launches the output bit before the first interval or at the leading transition. It samples the configured input at the leading or trailing transition. Clock feedback can hold the second interval until the synchronized pad reaches the active level. A word can contain 1–8 data bits, a constant prefix that can qualify the start, and a constant tail with an independent expected receive level. Clock and data pins have independent output enables and push-pull or open-drain settings. The GPIO samples are synchronized by the shared top.

## Run the firmware

```sh
python3 tools/assemble.py examples/spi_mode0.asm -o /tmp/spi.hex --clock-hz 60000000
```

The output contains one 32-bit hex word per line. The instruction occupies the low 16 bits. While stopped, write 0 to the program pointer and upload the image one word at a time. Preload any required TX bytes and write START.

| Example | Setup and result |
| --- | --- |
| `uart_tx.asm` | Queue UART payload bytes before or after START. Transmits 115200 baud 8N1 on GPIO 0 until host STOP. |
| `uart_rx.asm` | Reads 115200 baud 8N1 on GPIO 1. Drain received bytes from the RX FIFO. The receiver rejects a pulse that ends before the center of the start cell, and stores a byte with an invalid stop cell while setting the tail-error flag. |
| `spi_mode0.asm` through `spi_mode3.asm` | Preload four TX bytes and read four simultaneous RX bytes. SCK, MOSI, MISO, and active-low CS are GPIOs 0–3. The shifter keeps all 32 clocks evenly spaced with CS asserted. |
| `i2c_read.asm` | Preload a 7-bit target address, then a register index. For example, queue `0x50` and `0x04`. The script emits START, target write address, index, repeated START, target read address, one data byte, controller NACK, and STOP. It handles target clock stretching and ends with STOP if the target NACKs any of the three controller writes. Use external pull-ups on GPIOs 0 and 1. |
| `framed_link.asm` | Preload two TX bytes. Each word sends a high prefix, eight data bits, and a low tail. GPIO 4 is a push-pull active-low strobe, GPIO 5 is open-drain TX with an external pull-up, and GPIO 6 receives the peer's data and checks its high tail. The two programmable clock intervals are seven and four core cycles. |

SPI examples use six core cycles per edge interval, giving 5 MHz at 60 MHz and 2.5 MHz at 30 MHz. To stream beyond four words, increase the `shift` operand and refill TX and drain RX during the burst. The SPI rate at 60 MHz consumes and produces 625,000 bytes per second. End-to-end streaming depends on the host sustaining both transfers and keeping the FIFO service latency within the available entries.

I²C uses `1500ns` low and `1000ns` high timer intervals. Synchronized clock feedback, bus rise time, and any clock stretch extend the period. UART sets both intervals to 260 cycles at 60 MHz or 130 at 30 MHz, giving about 115385 baud in both configurations.

## Core host registers

Reads show combinational data before the clock edge that applies any read side effect.

| Offset | Access | Contents |
| --- | --- | --- |
| `0x00` | W | Bit 0 START resets the PC and clears faults. Bit 1 STOP takes priority and disables all output drivers. Both preserve the FIFOs. |
| `0x01` | R | Bits 0–3 indicate running, TX room, RX available, and any fault. |
| `0x02` | W | Set the five-bit program write pointer. |
| `0x03` | W | Write the low 16 data bits to program memory and increment the pointer modulo 32. Writes take effect while stopped. |
| `0x04` | W | Enqueue the low byte in TX. |
| `0x05` | R | Dequeue the oldest RX byte. An empty read returns zero. |
| `0x06` | R | Sticky detail bits 0 TX underflow, 1 RX overrun, 2 branchable tail mismatch such as I²C target NACK, 3 other tail mismatch such as UART framing, 4 rejected TX write, 5 undefined opcode. |
| `0x07` | R | Bits 2:0 hold the TX count. Bits 5:3 hold the RX count. |

A shift waits for its first required TX byte before issuing any cell. If a subsequent word in the same instruction needs a TX byte and the queue is empty at the word boundary, the engine faults and returns to the next instruction. If an RX byte cannot fit, the engine preserves queued bytes, drops that result, sets the fault, and returns at the same boundary. A simultaneous RX pop makes room. A TX refill must be resident at the boundary. The SPI firmware deasserts CS on return from the transfer, including either error path.

Pin and clock-feedback waits have no autonomous timeout. Host STOP aborts the instruction and releases all output drivers at the accepting core edge. STOP during I²C may interrupt a byte without generating an I²C STOP condition. An external device can still hold a line low. The controller does not send bus-clear pulses. An explicit reset clears both FIFO counts for a fresh transaction. Firmware can read queued RX bytes after STOP. UART TX and RX examples run separately. The I²C example implements a single-controller transaction without arbitration.

## Instruction encoding

Programs contain up to 32 instructions. Branches use an absolute word address or a label. Numbers accept decimal and Python-style radix prefixes. Time operands accept cycles, an integer nanosecond suffix rounded up, `baud=N` rounded to the nearest half-bit interval, or `spi` for the example SPI interval. The hardware accepts 1–4096 cycles per timer interval.

| Bits 15:12 | Assembly | Bits 11:0 or behavior |
| --- | --- | --- |
| `0` | `halt` | Stop the supervisor and retain its current output levels and enables. |
| `1` | `format spi/i2c/uart/raw [options]` | Choose profile in bits 1:0 (0–3 in order), SPI CPOL in bit 2 and CPHA in bit 3, LSB-first in bit 4, TX FIFO source in bit 5, RX FIFO sink in bit 6, width minus one in bits 9:7, tail enable in bit 10 and output level in bit 11. Omitting TX sends ones as payload. Omitting RX discards payload samples. |
| `2`, `3` | `first time`, `second time` | Store interval in cycles minus one. |
| `4` | `pins mask [halt]` | Set clock, data, and select output levels from bits 0, 1, and 2. Bit 3 also halts. An open-drain level of 1 releases the line. |
| `5` | `delay time` | Wait the encoded cycles minus one plus one, then resume the supervisor. |
| `6` | `waitpin pin level` | Hold until the synchronized input indexed by bits 2:0 equals bit 3. |
| `7` | `shift count` | Shift the encoded number of words minus one plus one using the selected FIFOs. |
| `8`, `9` | `jump label`, `jnack label` | Jump to bits 4:0 unconditionally or when the last shift had a branchable tail mismatch. |
| `A` | `latch` | Dequeue one TX byte into a reusable register. Wait if TX is empty. |
| `B` | `shiftlatched byte/shl0/shl1/shr0/shr1` | Shift one word from the latched value, optionally shifting it left or right by one and inserting a constant bit. Bits 2:0 encode 0, 4, 5, 6, or 7 respectively. |
| `C` | `phases [options]` | Replace the phase, framing, and data-drive controls using the bit mapping below. Sets the clock to its configured idle level. |
| `D` | `route sample=N [clock=N] [data=N] [clock-od]` | Sample pin in bits 2:0, clock pin in 5:3, data pin in 8:6, clock enable in bit 9, clock open-drain in bit 10, and data enable in bit 11. |

`format` options are `mode=0` through `mode=3` for SPI, `lsb`, `bits=1` through `bits=8`, `tx`, `rx`, and `tail0` or `tail1`. The profiles initialize the same adjustable hardware controls. UART presets use a low prefix and high tail. The UART receive profile qualifies the prefix and checks the tail. The I²C profile sets open-drain clock feedback and checks a tail on writes. The raw profile leaves all drivers off until configured. Configure raw programs with `format`, then `phases`, then `route`, as in the framed-link example. Output roles need distinct pins. The optional select output occupies GPIO 3.

| Phase operand bit | Assembly option |
| --- | --- |
| 0 | `invert` sets clock idle high. |
| 1 | `launch-leading` sets data at the leading clock transition. |
| 2 | `sample-trailing` samples at the trailing transition. |
| 3 | `clock-feedback` waits for the clock pin to reach the active level after the leading transition. |
| 4–5 | `prefix0` or `prefix1` inserts a prefix and sets its level. |
| 6 | `qualify-prefix` waits for that level on the sample pin and validates it during the prefix cell. |
| 7–8 | `check0` or `check1` checks a configured tail against the chosen level on the sample pin. |
| 9 | `branch-on-tail` makes a tail mismatch terminate the burst and become visible to `jnack`. |
| 10 | `data-od` sets independent open-drain data drive. |
| 11 | `select` enables the manual push-pull select output. |

## Verification

```sh
make test
make test CLOCK_HZ=30000000
make synth
```

From this directory, these targets use Icarus Verilog and Yosys from PATH. With the workspace tool container use `HDL=../../evaluation/hdl`. The candidate suite checks four- and twelve-byte SPI bursts in every mode, FIFO underflow and overrun, stretched I²C repeated START and each target-NACK path, host STOP during a stretch, UART TX/RX framing, and the independent framed-link configuration. The peer models feed a two-stage input synchronizer. The tests establish the clock-cycle behavior in simulation. Synthesis checks the core's structural validity. Physical area, pad timing, and routed timing require the target flow.

## Shared coverage results

### Host-assisted I²C target

`examples/i2c_target_read.asm` serves a one-byte read on a 100 kHz bus. GPIO0 observes SCL. GPIO1 is open-drain SDA. Fit pull-ups on both lines and arm the program from bus idle.

The shifter captures the address byte into the RX FIFO. During the address-to-ACK window, the host reads that byte and enqueues `0x00` to ACK or `0xff` to NACK. For an accepted read the host immediately queues the response byte. The shifter holds SDA through the high phase, sends the response, and releases SDA for the controller's NACK and STOP. After a rejected request the program waits for host STOP. The host starts the program again for the next transaction.

The address `0x42` test returned `0xa7` and rejected both an adjacent address and the write direction. The fixture checked open-drain operation and SDA stability during high SCL. All three cases passed at 30 and 60 MHz in RTL and zero-delay simulation of the original routed shifter. This demo depends on the host meeting the ACK deadline. The tests used a simulated host and covered a single read. [Original routed shifter](../../docs/shifter-signoff.md)

### 1-Wire presence

The 25-word `examples/onewire_presence.asm` program answers a 1-Wire reset on open-drain GPIO6. It qualifies the low reset with a sample near 470 µs, waits for release, then emits a presence pulse. The fixture rejects a 100 µs pulse and answers successive 480 and 600 µs resets. At 60 MHz the routed replay measured about 20.08 µs from reset release to presence and a 120.05 µs low pulse. The RTL and original routed netlist also passed at 30 MHz. A short pulse that fails qualification sets the existing branchable tail-fault bit. This demo covers reset and presence. [Original routed shifter](../../docs/shifter-signoff.md)

Run this fixture with the shared test runner.

```sh
python3 evaluation/run.py shifter --sim-only
```

UART TX/RX, SPI controller modes 0–3, and I²C controller read, stretch and NACK passed at 30 and 60 MHz. The baseline also passed the independent two-word framed link.

The [SPI target fixture](../../evaluation/spi_target.py) passed 32 full-duplex bytes in all four modes at 2 MHz SCK, with 16 arrival phases, a modeled 10 ns pad round trip and 15 core clocks of CS setup. The program follows the external SCK using clock feedback and timer offsets calibrated to the peer rate. The tested programs use a configured frame length.

Unported fixtures include adaptive serial, full 1-Wire sensor replies and driver fault demos, concurrent I²C target and SPI, RC-5, and the low-speed USB reply. [Coverage matrix](../../evaluation/README.md#recorded-results)
