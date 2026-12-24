# Dual-lane PIO protocol engine

Original two-lane candidate. Compare instruction streams here with the [current lead’s two rule-based lanes](../../lead/README.md#pin-event-rules). See the [shared tests](../../evaluation/README.md).

Two independent lanes execute GPIO programs on the system clock. Each lane has a 64-word writable instruction memory, a four-byte TX FIFO, a four-byte RX FIFO, and its own shifters, counters, program counter, and stall state. The lanes share pad inputs, a cycle counter, and a programmable pad ownership map. There is no scheduler or arbitration on instruction execution.

## Running the examples

From the repository root, assemble a program at the system clock frequency. Each output line contains one 32-bit host transfer with a 20-bit instruction.

```sh
python3 experiments/pio/tools/assemble.py experiments/pio/examples/i2c_read.asm -o i2c.hex --clock-hz 60000000
```

Stop the selected lane, set its program address to zero, and write the words in order. The write address increments automatically. Queue TX bytes, start the lane, and read RX bytes while the status shows data available. The default pad assignment gives lane 0 all pins. For lane 1, assign its output pins at register `0x20` while both lanes are stopped. Both lanes may sample any pad.

| Example | Pins | Host data |
| --- | --- | --- |
| `uart_tx.asm` | TX 0 | Queue each byte to transmit at 115200 baud, 8N1, LSB first. TX stays high while waiting for data. |
| `uart_rx.asm` | RX 1 | Read each received byte. The program validates the start and stop bits. An invalid stop sets fault `0x82`, discards that byte, and waits for idle high before rearming. |
| `spi_mode0.asm` through `spi_mode3.asm` | SCK 0, MOSI 1, MISO 2, CSn 3 | Queue four bytes and read four bytes in the same order. The controller sends MSB first and keeps CSn asserted across the burst. |
| `i2c_read.asm` | SCL 0, SDA 1 | Queue the 7-bit address and then the register byte. For example, enqueue `0x50` then `0x04`. Read back one byte. |

SPI uses a six-cycle half-period within each byte, giving 5 MHz at 60 MHz or 2.5 MHz at 30 MHz. There is a five-cycle interbyte pause in a preloaded burst with room in the RX FIFO. In both phase settings, the engine reads synchronized MISO one system cycle after the designated sampling edge. If the host supplies fewer TX bytes than the programmed burst length or allows the RX FIFO to fill, the engine may pause with CSn asserted. The `BYTES` constant in the shared SPI source sets the burst length.

The I²C source performs START, address plus write, register, repeated START, address plus read, one data byte, controller NACK, and STOP. The fixture drives zero to pull the bus low and releases the pads for high, so use external pull-ups. It waits for sampled SCL high on every released clock to support stretching. Target NACK sets sticky fault `0x81`, generates STOP, and halts. A stretch or occupied-bus timeout after approximately 200 µs sets fault `0x01` and releases both pins. Stop and clear the FIFOs before retrying a failed transaction because a queued register byte may remain. The fixture implements a single controller with no arbitration or bus recovery.

## Host registers

Lane 0 uses base `0x00` and lane 1 uses base `0x10`. The core takes synchronous one-cycle host requests. Read data is combinational and must be captured before the edge that consumes it.

| Offset | Access | Fields |
| --- | --- | --- |
| `0x0` | Write | Bit 0 starts or restarts at the entry address and clears execution state and fault. Bit 1 stops and releases that lane's pads, taking priority over START. Bit 2 clears both FIFOs if the lane is already stopped. START and STOP preserve FIFO contents by themselves. |
| `0x1` | Read | Bits 0–3 are running, TX space, RX data available, and sticky fault. |
| `0x2` | Read/write | Six-bit program write address. Writes are accepted while stopped. |
| `0x3` | Write | Program word in bits 19–0. Writes are accepted while stopped, then advance the address modulo 64. |
| `0x4` | Write | Push bits 7–0 to TX. A push with no available slot is dropped. |
| `0x5` | Read | Pop one byte from RX into bits 7–0. An empty read returns zero. |
| `0x6` | Read/write | Six-bit entry address, default zero. Writes are accepted while stopped. |
| `0x7` | Read | Timestamp from the last successful WAIT or STAMP. |
| `0x8` | Read | Bits 7–0 are the first fault code, bits 10–8 the TX count, bits 13–11 the RX count, and bits 19–14 the current PC. |

Global register `0x20` holds assigned pad mask in bits 15–8 and lane 1 owner mask in bits 7–0. A set owner bit gives that assigned pad to lane 1, a clear owner bit gives it to lane 0, and an unassigned pad is high impedance. Writes take effect only while both lanes are stopped. The reset value is `0xFF00`. Each pad's value and output enable come exclusively from its assigned lane. Reset, STOP, HALT, and illegal return or nested call release the affected outputs.

## Instruction set

Words use opcode bits 19–16 and operand bits 15–0. In the table `b[k]` refers to operand bit `k`. Each ordinary instruction occupies one cycle. The PC advances modulo 64 unless it branches, halts, or stalls. Load every reachable program word before starting a lane. Program RAM and the FIFO payload arrays have no reset, while execution state and FIFO pointers reset.

| Opcode | Assembly | Operands and behavior |
| --- | --- | --- |
| `0` | `halt` | Stop execution, release the lane's pads, and leave the PC at HALT. |
| `1` | `set mask, value, oe` | Two operand bits per pin, starting at pin 0 in bits 1–0. Encoding `00` keeps the pin unchanged, `01` releases it and holds its stored value, `10` drives low, and `11` drives high. All selected pins update together. |
| `2` | `out pin, right\|left, bit[, value\|oe[, invert]]` | Pin in bits 2–0, direction in bit 3 (1 for left), source bit index in bits 8–4, destination OE in bit 9 (0 for value), and invert in bit 10. Copy the selected OSR bit to the selected latch and shift OSR one position with zero fill. |
| `3` | `in pin, right\|left, bit` | Pin, direction, and bit index as for OUT. Shift ISR one position with zero fill and replace the indexed bit of that result with the synchronized pad value. |
| `4` | `wait pin, low\|high\|rise\|fall[, expired]` | Pin in bits 2–0 and condition in bits 4–3 (0 to 3). An optional expiry branch sets bit 5 and puts the target in bits 11–6. A matched WAIT captures the cycle counter and advances. A timed WAIT branches and records fault `0x01` if no match by the configured number of cycles. A match takes priority on the final cycle. |
| `5` | `jmp target[, condition[, pin]]` | Target in bits 5–0. Conditions 0 to 7 are `always`, `low`, `high`, `x--`, `y--`, `osr`, `isr`, and `fault`. Pin conditions use bits 11–9. Register conditions test the low bit or nonzero fault. A decrement condition decrements a nonzero counter and branches if its prior value exceeded one. |
| `6` | `delay cycles` | Occupy the specified number of cycles, 1 to 65,535, in the entire operand. |
| `7` | `pull` | Wait until TX is nonempty, then load the next byte, zero extended, into OSR. |
| `8` | `push` | Wait until RX has room, then enqueue the low byte of ISR. |
| `9`, `A` | `setx byte`, `sety byte` | Set the selected eight-bit loop counter from bits 7–0. |
| `B` | `mov dst, src[, none\|left\|left1\|right]` | Destination in bits 1–0, source in bits 3–2. Register numbers 0 to 2 are OSR, ISR, and scratch. Source 3 is zero. Bits 5–4 select no shift, zero-filled left, left inserting one, or zero-filled right. |
| `C`, `D` | `call target`, `ret` | CALL saves the next PC in a one-level return register and jumps to the target in bits 5–0. RET consumes the saved return address. A nested CALL, unmatched RET, or reserved MOV destination halts and sets fault `0x02`. |
| `E` | `stamp`, `fault code` | Operand bit 8 clear records the free-running 32-bit cycle counter. Bit 8 set records the fault code from bits 7–0. The first fault wins until START. |
| `F` | `timeout cycles` | Set the 16-bit limit for subsequent timed WAIT instructions. A timed WAIT before configuration expires on its first unmatched cycle. WAIT without an expiry target may block indefinitely. |

OSR, ISR, and scratch are 32 bits. Host FIFO transfers are eight bits. OUT can set a value while the pin is released, or change OE without disturbing the value. This supports open drain by storing zero and shifting into OE. Labels, integer constants with `.equ`, relative `.include`, `.if`/`.else`/`.endif`, and the predefined `CLOCK_HZ` constant are supported by the assembler. Comments begin with `;`.

## Timing and verification

An armed WAIT observes the synchronized sample for one cycle. Its following SET takes effect one clock later. With the shared wrapper's two-flop input synchronizer, the SET takes effect three clocks after the first clock that samples the raw edge in RTL. The first sampling clock depends on the phase of the external edge. Input pulses must survive synchronization and occur while the lane is armed. The recorded timestamp is the cycle when WAIT recognizes the event, with a common epoch from reset.

```sh
experiments/pio/tests/run.sh
python3 evaluation/run.py pio
```

The first command runs the independent lane test. It loads [the response program](tests/programs/respond.asm) into lane 0 and [the blocking program](tests/programs/block.asm) into lane 1, assigns pins 4 and 5 with `0x20 = 0x3020`, starts both lanes, and toggles pin 6 at different phases while lane 1 is blocked in PULL. It checks the exact response cycle, both edge timestamps, contention prevention, rejected ownership updates while running, FIFO resume, and timeout isolation. The second command runs shared pin-level protocol trials through the host bridge at 60 MHz and 30 MHz and runs generic synthesis. Set `HDL_RUNNER=` for locally installed HDL tools.

The shared RTL bench measures six SCK cycles per half-bit and 11 cycles at the byte boundaries. For stretched I²C at 60 MHz it measures minimum SCL low/high periods of 92/63 cycles and a minimum complete clock period of 156 cycles. At 30 MHz the minima are 47/33/81. Those are RTL cycle measurements. The 8×4 IHP target and 60 MHz operating point require PDK-mapped placement, routing, and timing checks.

## Shared coverage results

UART TX/RX, SPI controller modes 0–3, and I²C controller read, stretch and NACK passed at 30 and 60 MHz. The baseline also passed the programmed pulse test with the second lane waiting on its FIFO.

The [SPI target fixture](../../evaluation/spi_target.py) passed 32 full-duplex bytes in all four modes at 2 MHz SCK, with 16 arrival phases, a modeled 10 ns pad round trip and 6 core clocks of CS setup. The mode-specific program waits on the peer’s SCK levels and uses the lane’s shift registers and FIFOs. The tested programs use a configured frame length.

The [concurrent 1-Wire fixture](tests/onewire/run.py) passed at 30 and 60 MHz with separate firmware on each lane. The peer observed all 32 SPI clocks during the 120 µs presence pulse.

Unported fixtures include adaptive serial, full 1-Wire sensor replies and the driver fault demos, concurrent I²C target and SPI, RC-5, and the low-speed USB reply. [Coverage matrix](../../evaluation/README.md#recorded-results)
