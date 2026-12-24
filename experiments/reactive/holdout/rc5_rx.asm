# Philips RC-5 at the digital output of an active-low IR demodulator.
# Tag 9 carries the raw 14-bit word. Tag 10 carries a rejected partial word.

.equ IDLE_SLICE 500us
.equ WAIT_SLICE 444us
.equ MIDPOINT_TIMEOUT 525us
.equ MIN_MIDPOINT_DELAY 275us

    input 6

qualify_idle:
    li r3 IDLE_SLICE
    timeout r3
    ldi r7 4
idle_window:
    sample r5
    bz qualify_idle
    fall r1
    bnz qualify_idle
    addi r7 -1
    bnz idle_window

first_midpoint:
    fall r1
    bz first_midpoint
    ldi r2 1
    ldi r7 13
    li r4 WAIT_SLICE
    li r3 MIDPOINT_TIMEOUT
    timeout r3

next_bit:
    # At nominal timing, the next bit starts 889 us after the last midpoint.
    # Sample 1,332 us after the last midpoint, then verify the incoming edge.
    # Three waits keep each deadline in the signed 16-bit timer's range.
    mov r6 r1
    add r6 r4
    until r6
    add r6 r4
    until r6
    add r6 r4
    until r6
    sample r5
    edge r1
    bz reject
    mov r0 r1
    sub r0 r6
    li r3 MIN_MIDPOINT_DELAY
    cmp r0 r3
    blt reject

    # A burst pulls the demodulator low. Bit 1 begins high and falls.
    sample r0
    xor r0 r5
    bz reject
    shl r2
    or r2 r5
    addi r7 -1
    bnz next_bit
    report 9 r2
    jmp qualify_idle

reject:
    report 10 r2
    jmp qualify_idle
