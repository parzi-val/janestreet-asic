# GPIO[1:0] is {D+, D-}. GPIO 2 starts the shifter through pad feedback.
# Report 1 carries an accepted token word. Report 2 records a rejected packet.
.equ TOKEN_ADDR_ENDP, 0  # Endpoint in bits 10:7, address in bits 6:0.
.equ BIT_TICKS, 40

    output 2
start:
    input 1
    rise r0
    addi r0, 16
    ldi r4, 0
    ldi r5, 8
sync:
    until r0
    sample r1
    ror8 r4
    addi r0, BIT_TICKS
    addi r5, -1
    bnz sync
    cmpi r4, 0xd5
    bnz bad
    ldi r3, 1
    ldi r6, 1  # The last SYNC bit starts the run of ones.
    ldi r4, 0
    ldi r5, 24
receive:
    until r0
    input 1
    sample r1
    input 0
    sample r2
    xor r2, r1
    bz bad
    addi r0, BIT_TICKS
    cmp r1, r3
    bz no_transition
    mov r3, r1
    cmpi r6, 6
    ldi r6, 0
    bz receive
    shr r4
    jmp accepted
no_transition:
    addi r6, 1
    cmpi r6, 7
    bz bad
    ldi r2, 1
    shr r2
    ror r4
accepted:
    addi r5, -1
    bz trailing_stuff
    cmpi r5, 16
    bnz receive
    swap r4
    store r4, 0
    ldi r4, 0
    jmp receive
trailing_stuff:
    cmpi r6, 6
    bnz eop
    until r0
    input 1
    sample r1
    input 0
    sample r2
    xor r2, r1
    bz bad
    cmp r1, r3
    bz bad
    addi r0, BIT_TICKS
eop:
    until r0
    input 1
    sample r1
    input 0
    sample r2
    or r2, r1
    bnz bad
    addi r0, BIT_TICKS
    until r0
    input 1
    sample r1
    input 0
    sample r2
    or r2, r1
    bnz bad
    addi r0, BIT_TICKS
    until r0
    input 1
    sample r1
    input 0
    sample r2
    cmpi r1, 0
    bnz bad
    cmpi r2, 1
    bnz bad
    load r1, 0
    cmpi r1, 0x69
    bnz bad
    # Fold the reflected CRC5 seed into the received word before division.
    mov r3, r4
    ldi r5, 16
    ldi r7, 31
    xor r3, r7
    ldi r6, 0x14
crc:
    shr r3
    bnbit crc_advance
    xor r3, r6
crc_advance:
    addi r5, -1
    bnz crc
    cmpi r3, 6
    bnz bad
    mov r2, r4
    li r3, 0x07ff
    and r2, r3
    li r3, TOKEN_ADDR_ENDP
    cmp r2, r3
    bnz ignore
    drive high
    now r0
    addi r0, 8
    until r0
    drive release
    # Re-arm after the reply has released both lines.
    li r3, 770
    add r0, r3
    until r0
ignore:
    report 1, r4
    jmp start
bad:
    report 2, r4
    jmp start
