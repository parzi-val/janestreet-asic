# AM2302 on GPIO6. Three successive reads: normal, checksum fault, recovery.
# r0 = absolute edge deadline, r6 = scenario state, r7 = byte return address.
input 6
output 6
ldi r6 0
listen: fall r0
bz listen
# Qualify a 1ms request in two windows (the signed timer spans 546us at 60MHz).
li r1 500us
add r0 r1
until r0
sample r2
bnz listen
add r0 r1
until r0
sample r2
bnz listen
rise r0
bz listen
li r1 25us
add r0 r1
at r0 low
li r1 80us
add r0 r1
at r0 release
add r0 r1
at r0 low
ldi r5 0
cmpi r6 2
bz recovered
# 55.5 % RH, 23.4 C
ldi r2 2
call r7 byte
ldi r2 43
call r7 byte
ldi r2 0
call r7 byte
ldi r2 234
call r7 byte
jmp checksum
recovered:
# 61.2 % RH, -4.7 C (sign/magnitude)
ldi r2 2
call r7 byte
ldi r2 100
call r7 byte
ldi r2 128
call r7 byte
ldi r2 47
call r7 byte
checksum:
mov r2 r5
cmpi r6 1
bnz send_sum
addi r2 1
send_sum: call r7 byte
li r1 50us
add r0 r1
at r0 release
until r0
report 1 r6
addi r6 1
cmpi r6 3
bnz listen
ldi r6 0
jmp listen

byte: add r5 r2
swap r2
ldi r3 8
bit: li r1 50us
add r0 r1
at r0 release
shl r2
bbit one
li r1 27us
jmp high
one: li r1 70us
high: add r0 r1
at r0 low
addi r3 -1
bnz bit
ret r7
