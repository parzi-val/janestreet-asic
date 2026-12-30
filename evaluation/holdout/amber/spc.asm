# Two TLE4998C nodes, IDs 0 and 1, on the same open-drain line.
# F=3, 3 us unit time, fixed independent 12-bit Hall readings.
output 6
input 6
li r4, 9us
li r5, 210us
timeout r5

wait_trigger:
marklow r1
bz wait_trigger
rise r0
bz drain_trigger
sub r0, r1

# Datasheet Table 27, trimmed nominal ID windows. Endpoints inclusive.
li r2, 27us
cmp r0, r2
blt invalid_trigger
li r2, 36us
cmp r2, r0
bge node_zero
li r2, 57us
cmp r0, r2
blt invalid_trigger
li r2, 69us
cmp r2, r0
bge node_one

invalid_trigger:
now r0
li r2, 30us
add r0, r2
until r0
jmp wait_trigger

drain_trigger:
sample r0
bnz invalid_trigger
rise r0
bz drain_trigger
jmp invalid_trigger

node_zero:
ldi r6, 0
jmp sync_pulse

node_one:
ldi r6, 1

sync_pulse:
# Table 24 t_mtr is 90 UT from the trigger's first falling edge.
li r0, 270us
add r1, r0
li r0, 168us
call r7, pulse
cmpi r6, 0
bnz send_one

send_zero:
# Status 0, Hall A52, checksum 8.
li r0, 36us
call r7, pulse
li r0, 66us
call r7, pulse
li r0, 51us
call r7, pulse
li r0, 42us
call r7, pulse
li r0, 60us
call r7, pulse
jmp end_pulse

send_one:
# Status 1, Hall 37C, checksum 5.
li r0, 39us
call r7, pulse
li r0, 45us
call r7, pulse
li r0, 57us
call r7, pulse
li r0, 72us
call r7, pulse
li r0, 51us
call r7, pulse

end_pulse:
li r0, 90us
call r7, pulse
until r1
jmp wait_trigger

pulse:
# r1 start, r0 falling-edge interval. Independently release at r1+3 UT.
at r1, low
mov r3, r1
add r3, r4
at r3, release
add r1, r0
ret r7
