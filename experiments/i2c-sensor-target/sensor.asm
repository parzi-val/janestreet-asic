# MCP9808 read-only subset. GPIO 6 is SCL and GPIO 7 is open-drain SDA.
# r0 carries bytes, r1 edge timestamps, r3 sampled SDA, r4 the bit count,
# r5 temporary pin samples, and r6/r7 the two levels of return addresses.
.equ SCL 6
.equ SDA 7
.equ POINTER 0
.equ TEMP_READS 1
.equ REPLY_WORD 2
.equ FAULT_TEMP_READ 0
.equ TEMPERATURE 0x0190

    output SDA
    ldi r0 0
    store r0 POINTER
    store r0 TEMP_READS
idle:
    drive release
    input SDA
    fall r1
    bz idle
    input SCL
    sample r5
    bz idle
start:
    # A START arrives with SCL high. Skip the high period before address bit 7.
    input SCL
start_high:
    sample r5
    bnz start_high
    call r7 receive_byte
    cmpi r0 0x30
    bz write_pointer
    cmpi r0 0x31
    bnz idle
    load r0 POINTER
    cmpi r0 5
    bz temperature_read
    cmpi r0 6
    bz manufacturer_read
    cmpi r0 7
    bnz idle
    li r0 0x0400
    jmp reply
manufacturer_read:
    li r0 0x0054
    jmp reply
temperature_read:
    # Count only qualified temperature read addresses. Stop counting after
    # injecting the optional NACK, so the next transaction can recover.
    load r2 TEMP_READS
    cmpi r2 255
    bz temperature_value
    addi r2 1
    store r2 TEMP_READS
    cmpi r2 FAULT_TEMP_READ
    bnz temperature_value
    ldi r2 255
    store r2 TEMP_READS
    jmp idle
temperature_value:
    li r0 TEMPERATURE
reply:
    store r0 REPLY_WORD
    call r7 acknowledge
    load r0 REPLY_WORD
    swap r0
    call r7 send_byte
    bnz idle
    load r0 REPLY_WORD
    call r7 send_byte
    jmp idle

write_pointer:
    call r7 acknowledge
    call r7 receive_byte
    cmpi r0 5
    blt idle
    cmpi r0 8
    bge idle
    store r0 POINTER
    call r7 acknowledge
    # A STOP or repeated START can follow a pointer-only write.
    jmp idle

acknowledge:
    drive low
    call r6 capture_high
    call r6 wait_low
    drive release
    ret r7

receive_byte:
    ldi r0 0
    ldi r4 8
receive_bit:
    call r6 capture_high
    shl r0
    or r0 r3
    call r6 wait_low
    addi r4 -1
    bnz receive_bit
    ret r7

send_byte:
    # Shift the low byte to bits 15:8; shl then presents it MSB first.
    swap r0
    ldi r4 8
send_bit:
    shl r0
    bbit send_one
    drive low
    jmp send_clock
send_one:
    drive release
send_clock:
    call r6 capture_high
    call r6 wait_low
    addi r4 -1
    bnz send_bit
    drive release
    call r6 capture_high
    call r6 wait_low
    cmpi r3 0
    ret r7

capture_high:
    input SCL
    rise r1
    bz capture_high
    input SDA
    sample r3
    ret r6

wait_low:
    # While SCL is high, an SDA change is a bus boundary. Recheck SCL
    # after sampling SDA so a change after the falling clock is data.
    input SCL
    sample r5
    bz low
    input SDA
    sample r5
    cmp r5 r3
    bz wait_low
    input SCL
    sample r2
    bz low
    cmpi r5 0
    bz start
    jmp idle
low:
    ret r6
