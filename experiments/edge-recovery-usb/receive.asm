# The sampler returns the sampled differential pair, an end event, or an error.
# Packet parsing, address filtering, CRC5, and the response decision stay in firmware.
.equ TOKEN_ADDR_ENDP, 0
.equ END_EVENT, 4
.equ K_SYMBOL, 2

    output 2
start:
    ldi r4, 0
    ldi r5, 8
sync:
    recv r1
    cmpi r1, END_EVENT
    bge bad
    ror8 r4
    addi r5, -1
    bnz sync
    cmpi r4, 0xd5
    bnz drain
    ldi r3, K_SYMBOL
    ldi r6, 1  # The last SYNC bit is the first one in the run.
    ldi r4, 0
    ldi r5, 24
receive:
    recv r1
    cmpi r1, END_EVENT
    bge bad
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
    bz drain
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
    bnz delimiter
    recv r1
    cmpi r1, END_EVENT
    bge bad
    cmp r1, r3
    bz drain
delimiter:
    recv r1
    cmpi r1, END_EVENT
    blt drain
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
ignore:
    report 1, r4
    jmp start
drain:
    recv r1
    cmpi r1, END_EVENT
    blt drain
bad:
    report 2, r4
    jmp start
