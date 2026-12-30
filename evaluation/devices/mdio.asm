# Clause 22 management interface, MDC on 0 and MDIO on 6.
# Require 32 preamble ones to resynchronize after a missed address or timeout.
# r5 holds the writable register between requests. No host service.
input 0
output 6
li r5 0x01e1
seek: drive release
input 0
ldi r4 32
preamble: rise r1
bz seek
input 6
sample r1
input 0
bz seek
addi r4 -1
bnz preamble
start: rise r1
bz seek
input 6
sample r1
input 0
bnz start
# Remaining start bit, opcode, PHY and register address.
ldi r4 13
call r7 receive
mov r2 r0
li r3 0x1fe0
and r2 r3
li r3 0x1860
cmp r2 r3
bz read
li r3 0x1460
cmp r2 r3
bnz seek
ldi r3 31
and r0 r3
cmpi r0 4
bnz seek
ldi r4 2
call r7 receive
cmpi r0 2
bnz seek
ldi r4 16
call r7 receive
mov r5 r0
jmp seek
read: ldi r3 31
and r0 r3
li r2 0x2000
cmpi r0 2
bz reply
li r2 0x5c90
cmpi r0 3
bz reply
cmpi r0 4
bnz seek
mov r2 r5
reply:
# Wait until the controller has relinquished MDIO before acknowledging.
marklow r1
bz seek
drive low
ldi r4 16
send: fall r1
bz seek
shl r2
bbit one
drive low
jmp next
one: drive release
next: addi r4 -1
bnz send
fall r1
jmp seek

receive: ldi r0 0
bit: rise r1
bz seek
input 6
sample r1
input 0
shl r0
or r0 r1
addi r4 -1
bnz bit
ret r7
