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
# Decode the opcode and PHY while the register address is arriving.
# The first eight bits after the start zero are 1, OP[1:0], PHY[4:0].
ldi r4 7
call r7 receive
shl r0
rise r1
bz seek
input 6
sample r1
input 0
or r0 r1
cmpi r0 0xc3
bz read
cmpi r0 0xa3
bnz seek
# Register 4 followed by the required 10 write turnaround.
ldi r4 7
call r7 receive
cmpi r0 18
bnz seek
ldi r4 16
call r7 receive
mov r5 r0
jmp seek
# After four address bits, only the low bit can change the response.
read: ldi r4 4
call r7 receive
cmpi r0 1
bz ids
cmpi r0 2
bnz seek
rise r1
bz seek
input 6
sample r1
input 0
bnz seek
mov r2 r5
jmp reply
ids: rise r1
bz seek
input 6
sample r1
input 0
bnz second
li r2 0x2000
jmp reply
second: li r2 0x5c90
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
