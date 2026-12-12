# DS18B20 target subset: standard-speed reset/presence, Skip ROM,
# Convert T (immediately available) and Read Scratchpad. Uses open drain.
.equ BUS_PIN 6
.equ RESET_MIN 480us
.equ PRESENCE_OFFSET 30us
.equ PRESENCE_END 150us
.equ RX_SAMPLE 25us
.equ TX_ASSERT 2us
.equ SLOT_RELEASE 48us
.equ EDGE_TIMEOUT 1000us
.equ SCRATCH_CRC 0x1c

    input BUS_PIN
    output BUS_PIN
    drive release
    li r3 EDGE_TIMEOUT
    timeout r3
wait_reset:
    fall r0
    bz wait_reset
    rise r1
    bz wait_reset
    mov r2 r1
    sub r2 r0
    li r3 RESET_MIN
    cmp r2 r3
    blt wait_reset
    mov r2 r1
    li r3 PRESENCE_OFFSET
    add r2 r3
    at r2 low
    li r3 PRESENCE_END
    add r1 r3
    at r1 release
    until r1
    report 8 r1
    call r7 receive_byte
    cmpi r0 0xcc
    bnz wait_reset
    call r7 receive_byte
    cmpi r0 0x44
    bz wait_reset
    cmpi r0 0xbe
    bnz wait_reset
    ldi r0 0x50
    call r7 send_byte
    ldi r0 0x05
    call r7 send_byte
    ldi r0 0x4b
    call r7 send_byte
    ldi r0 0x46
    call r7 send_byte
    ldi r0 0x7f
    call r7 send_byte
    ldi r0 0xff
    call r7 send_byte
    ldi r0 0x0c
    call r7 send_byte
    ldi r0 0x10
    call r7 send_byte
    ldi r0 SCRATCH_CRC
    call r7 send_byte
    jmp wait_reset

receive_byte:
    ldi r0 0
    ldi r4 8
    li r3 RX_SAMPLE
receive_bit:
    fall r1
    bz wait_reset
    add r1 r3
    until r1
    sample r2
    ror8 r0
    addi r4 -1
    bnz receive_bit
    ret r7

send_byte:
    ldi r4 8
send_bit:
    fall r1
    bz wait_reset
    shr r0
    bbit release_slot
    mov r2 r1
    li r3 TX_ASSERT
    add r2 r3
    at r2 low
release_slot:
    li r3 SLOT_RELEASE
    add r1 r3
    at r1 release
    until r1
    addi r4 -1
    bnz send_bit
    ret r7
