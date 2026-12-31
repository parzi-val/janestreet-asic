| Address | Operation |
|---|---|
| `0x00`–`0x07` | Original shifter registers. |
| `0x20` | Reactive output pin mask. Writes accepted with both engines stopped. |
| `0x40` | Bit 0 restarts the reaction engine and clears its reports. Bit 1 stops it, cancels scheduled drive, and releases its pin. STOP takes priority. |
| `0x41` | Bits 0–3 carry running, queued report, fault, and pending action. Bits 7–4 carry queued report count. |
| `0x42`, `0x43` | Program write pointer and word port. Writes at `0x43` advance the pointer modulo 256. |
| `0x45` | Read one report. Bits 19–16 carry the tag and bits 15–0 carry the payload. Reading pops the oldest report and captures its timestamp at `0x48`. |
| `0x46` | Saturating count of dropped reports after report storage fills. Timing and pin actions keep running. |
| 7 | Old or duplicate sequence. |
| 8 | 1-Wire presence pulse release deadline. |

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

