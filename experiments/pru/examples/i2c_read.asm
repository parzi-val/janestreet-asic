    clr 0x03
    oe_off 0x03
request:
    pop r0
    pop r3
    shl r0
    mov r5, r0
    ori r5, 1

    call r7, scl_high
    getc 1
    bnc abort
    wait @I2_FREE
    oe_on 2
    wait @I2_HOLD
    oe_on 1

    call r6, send_byte
    bc address_nack
    mov r0, r3
    call r6, send_byte
    bc address_nack

    ; SDA is released after ACK. Let it rise before the repeated START.
    wait @I2_LOW
    call r7, scl_high
    getc 1
    bnc abort
    oe_on 2
    wait @I2_HOLD
    oe_on 1
    mov r0, r5
    call r6, send_byte
    bc address_nack

    ldi r2, 0
    ldi r1, 8
read_bit:
    wait @I2_LOW
    call r7, scl_high
    getc 1
    rol r2
    oe_on 1
    addi r1, -1
    bnz read_bit

    ; SDA stays released for the ninth clock, which sends NACK.
    wait @I2_LOW
    call r7, scl_high
    oe_on 1
    call r6, send_stop
    push r2
    jmp request

address_nack:
    call r6, send_stop
abort:
    fault

send_byte:
    ldi r1, 8
write_bit:
    shl r0
    oe_off 2
    bc data_ready
    oe_on 2
data_ready:
    wait @I2_LOW
    call r7, scl_high
    oe_on 1
    addi r1, -1
    bnz write_bit
    oe_off 2
    wait @I2_LOW
    call r7, scl_high
    getc 1
    oe_on 1
    ret r6

send_stop:
    oe_on 2
    wait @I2_LOW
    call r7, scl_high
    oe_off 2
    ret r6

scl_high:
    ldi r4, 255
    oe_off 1
    wait 2
stretch:
    getc 0
    bc scl_ready
    addi r4, -1
    bnz stretch
    jmp abort
scl_ready:
    wait @I2_HIGH
    ret r7
