# Bidirectional DShot300 ESC telemetry endpoint on GPIO6.
# r1 holds the current receive bit start. r0 becomes the first transmit time.
output 6
input 6

find_gap:
# Distinguish a new frame from the trailing bits of a rejected frame.
li r0, 8us
timeout r0
sample r2
bnz quiet_high
rise r2
bz find_gap
quiet_high:
fall r2
bnz find_gap

seek_frame:
li r0, 100us
timeout r0
marklow r1
bz seek_frame
li r0, 4us
timeout r0
li r6, 1875ns
ldi r3, 0
ldi r4, 16

read_bit:
rise r2
bz find_gap
sub r2, r1
shl r3
cmp r2, r6
blt bit_zero
addi r3, 1
bit_zero:
addi r4, -1
bz packet_ready

# Nominal receive falling-edge interval is 3.333 us.
mov r0, r1
fall r1
bz find_gap
mov r5, r1
sub r5, r0
li r0, 3000ns
sub r5, r0
li r0, 667ns
cmp r5, r0
bge find_gap
jmp read_bit

packet_ready:
li r0, 33333ns
add r0, r1
mov r2, r3
call r7, xor_nibbles
cmpi r5, 15
bnz find_gap

# 0 is motor stop. Commands 1 through 47 lie outside the emulated subset.
shr r2
shr r2
shr r2
shr r2
shr r2
cmpi r2, 0
bz stopped
cmpi r2, 48
blt find_gap

# Synthetic speed response: exponent 4, mantissa 511 - floor(throttle/8).
shr r2
shr r2
shr r2
li r5, 0x9ff
sub r5, r2
mov r2, r5
jmp make_reply

stopped:
li r2, 0xfff

make_reply:
shl r2
shl r2
shl r2
shl r2
call r7, xor_nibbles
ldi r6, 15
xor r5, r6
or r2, r5

# Prepare all four GCR symbols before the first output deadline.
call r7, encode_nibble
store r5, 0
call r7, encode_nibble
store r5, 1
call r7, encode_nibble
store r5, 2
call r7, encode_nibble
store r5, 3

# 375 kbit/s: 80 clocks at 30 MHz and 160 at 60 MHz.
li r1, 2666ns
ldi r3, 0
ldi r4, 1
at r0, low
add r0, r1
load r5, 0
call r7, send_symbol
load r5, 1
call r7, send_symbol
load r5, 2
call r7, send_symbol
load r5, 3
call r7, send_symbol
at r0, release
until r0
jmp find_gap

xor_nibbles:
mov r5, r2
swap r5
xor r5, r2
mov r6, r5
shr r6
shr r6
shr r6
shr r6
xor r5, r6
ldi r6, 15
and r5, r6
ret r7

send_symbol:
ldi r6, 5
send_cell:
shl r5
bnbit hold_level
xor r3, r4
hold_level:
cmpi r3, 0
bz send_low
at r0, high
jmp advance
send_low:
at r0, low
advance:
add r0, r1
addi r6, -1
bnz send_cell
ret r7

encode_nibble:
# Shift out one raw nibble and return the five GCR bits at the top of r5.
mov r5, r2
swap r5
shr r5
shr r5
shr r5
shr r5
ldi r6, 15
and r5, r6
shl r2
shl r2
shl r2
shl r2
cmpi r5, 0
bz gcr_0
cmpi r5, 1
bz gcr_1
cmpi r5, 2
bz gcr_2
cmpi r5, 3
bz gcr_3
cmpi r5, 4
bz gcr_4
cmpi r5, 5
bz gcr_5
cmpi r5, 6
bz gcr_6
cmpi r5, 7
bz gcr_7
cmpi r5, 8
bz gcr_8
cmpi r5, 9
bz gcr_9
cmpi r5, 10
bz gcr_a
cmpi r5, 11
bz gcr_b
cmpi r5, 12
bz gcr_c
cmpi r5, 13
bz gcr_d
cmpi r5, 14
bz gcr_e
jmp gcr_f

gcr_0:
li r5, 0xc800
ret r7

gcr_1:
li r5, 0xd800
ret r7

gcr_2:
li r5, 0x9000
ret r7

gcr_3:
li r5, 0x9800
ret r7

gcr_4:
li r5, 0xe800
ret r7

gcr_5:
li r5, 0xa800
ret r7

gcr_6:
li r5, 0xb000
ret r7

gcr_7:
li r5, 0xb800
ret r7

gcr_8:
li r5, 0xd000
ret r7

gcr_9:
li r5, 0x4800
ret r7

gcr_a:
li r5, 0x5000
ret r7

gcr_b:
li r5, 0x5800
ret r7

gcr_c:
li r5, 0xf000
ret r7

gcr_d:
li r5, 0x6800
ret r7

gcr_e:
li r5, 0x7000
ret r7

gcr_f:
li r5, 0x7800
ret r7
