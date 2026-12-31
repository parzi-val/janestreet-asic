# Nintendo 64 Joybus, standard controller without an accessory.
# GPIO6 is open drain and serves as both input and output.
.equ IDLE_TIMEOUT, 200us
.equ CELL_TIMEOUT, 6us
.equ CELL_TIME, 4us
.equ SHORT_LOW, 1us
.equ STOP_LOW, 2us
.equ LONG_LOW, 3us
.equ REPLY_DELAY, 5us

    output 6
    input 6
listen:
    li r2, IDLE_TIMEOUT
    timeout r2
    fall r1
    bz listen
    li r2, CELL_TIMEOUT
    timeout r2
    li r4, STOP_LOW
    ldi r0, 0
    ldi r3, 8

# Read eight MSB-first bits. r1 and r2 are the edges of the low pulse.
read_low:
    rise r2
    bz listen
    sub r2, r1
    shl r0
    cmp r2, r4
    bge read_next
    addi r0, 1
read_next:
    addi r3, -1
    bz request_done
    fall r1
    bz listen
    jmp read_low

request_done:
    cmpi r0, 0x00
    bz read_stop
    cmpi r0, 0x01
    bz read_stop
    cmpi r0, 0xff
    bnz discard
read_stop:
    fall r1
    bz listen
    rise r2
    bz listen
    sub r2, r1
    cmp r2, r4
    bge discard
    li r2, REPLY_DELAY
    add r1, r2
    li r4, CELL_TIME
    li r5, SHORT_LOW
    li r6, LONG_LOW
    cmpi r0, 0x01
    bz input_status

# Identifier 0x0500, status 0x02 (empty accessory port).
    li r0, 0x0500
    call r7, send_byte
    ldi r0, 0
    call r7, send_byte
    li r0, 0x0200
    call r7, send_byte
    jmp send_stop

# A held, L held, X = +18, Y = -24.
input_status:
    li r0, 0x8000
    call r7, send_byte
    li r0, 0x2000
    call r7, send_byte
    li r0, 0x1200
    call r7, send_byte
    li r0, 0xe800
    call r7, send_byte

send_stop:
    at r1, low
    mov r2, r1
    li r3, STOP_LOW
    add r2, r3
    at r2, release
    add r1, r4
    until r1
    jmp listen

# Extra bytes of unrecognized commands are discarded until bus silence.
discard:
    fall r1
    bnz discard
    jmp listen

# r0 high byte transmits MSB first. r1 is the absolute time of the
# next falling edge. Queue release and advance r1 from the prior bit.
send_byte:
    ldi r3, 8
send_bit:
    at r1, low
    mov r2, r1
    shl r0
    bbit send_one
    add r2, r6
    jmp end_low
send_one:
    add r2, r5
end_low:
    at r2, release
    add r1, r4
    addi r3, -1
    bnz send_bit
    ret r7
