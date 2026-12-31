# A break, 0x55 at the current baud, then sequence, payload and CRC8.
# Framing and the recovery policy live in this program.
.equ RX_PIN 6
.equ BREAK_MIN 160us
.equ MIN_PERIOD 2500ns
.equ MAX_PERIOD 10us
.equ FIXED_PERIOD 0
.equ IDLE 900us
.equ BYTE_GAP 120us

    input RX_PIN
    ldi r0 0
    store r0 4              # 0 cold, 1 tracking, 2 waiting for a new session
    store r0 5              # current verified rate
    store r0 6              # idle-loss event already sent
seek_break:
    li r3 IDLE
    timeout r3
    marklow r0
    bz idle_high
    rise r1
    bz idle_timeout
    sub r1 r0
    li r3 BREAK_MIN
    cmp r1 r3
    blt seek_break

    li r3 BYTE_GAP
    timeout r3
    fall r0
    bz bad_training
    rise r1
    bz bad_training
    # Track the shortest and longest of the nine training intervals. Measure
    # the baud over eight intervals between like-polarity (rising) edges
    # so a fixed rise/fall delay difference does not bias the estimate.
    mov r2 r1
    mov r5 r1
    sub r5 r0
    mov r6 r5
    ldi r4 8
train:
    edge r0
    bz bad_training
    mov r3 r0
    sub r3 r1
    cmp r3 r5
    bge check_max
    mov r5 r3
check_max:
    cmp r6 r3
    bge next_edge
    mov r6 r3
next_edge:
    mov r1 r0
    addi r4 -1
    bnz train

    sub r0 r2
    addi r0 4
    shr r0
    shr r0
    shr r0
    mov r2 r0
    li r3 MIN_PERIOD
    cmp r2 r3
    blt bad_training
    li r3 MAX_PERIOD
    cmp r3 r2
    blt bad_training

    # Every edge interval must be within floor(period / 16) clocks.
    mov r7 r2
    shr r7
    shr r7
    shr r7
    shr r7
    mov r3 r2
    sub r3 r7
    cmp r5 r3
    blt bad_training
    mov r3 r2
    add r3 r7
    cmp r3 r6
    blt bad_training

    li r3 FIXED_PERIOD
    cmpi r3 0
    bz trained
    mov r2 r3
trained:
    store r2 3
    call r7 receive_byte
    store r0 0
    call r7 receive_byte
    store r0 1
    call r7 receive_byte
    store r0 2
    ldi r0 0
    load r1 0
    xor r0 r1
    call r6 crc_byte
    load r1 1
    xor r0 r1
    call r6 crc_byte
    load r1 2
    cmp r0 r1
    bnz bad_checksum

    load r0 4
    cmpi r0 1
    bnz accept_frame
    load r0 0
    load r1 7
    mov r2 r0
    sub r2 r1
    ldi r3 255
    and r2 r3
    bz accept_frame
    cmpi r2 128
    bge stale_frame
    swap r1
    or r1 r2
    report 3 r1             # first missing sequence number and distance
accept_frame:
    load r0 0
    addi r0 1
    ldi r3 255
    and r0 r3
    store r0 7
    load r2 3
    load r0 5
    cmp r2 r0
    bz payload
    report 1 r2             # timing accepted only with a valid frame
    store r2 5
payload:
    load r1 0
    swap r1
    load r0 1
    or r0 r1
    load r1 4
    cmpi r1 2
    bz resumed
    report 2 r0
    jmp tracked
resumed:
    report 9 r0             # session boundary and payload share one FIFO entry
tracked:
    ldi r0 1
    store r0 4
    ldi r0 0
    store r0 6
    jmp seek_break
stale_frame:
    load r0 0
    report 7 r0
    jmp seek_break
bad_checksum:
    report 4 r1             # observed CRC, sequence field remains untrusted
    jmp seek_break
bad_training:
    ldi r0 1
    report 5 r0
    jmp seek_break
bad_character:
    ldi r0 2
    report 5 r0
    jmp seek_break
idle_high:
    load r0 4
    cmpi r0 0
    bz idle_timeout         # no prior session at power-up
    ldi r0 2
    store r0 4              # preserved until a valid frame, even over more timeouts
idle_timeout:
    load r0 6
    cmpi r0 0
    bnz seek_break
    ldi r0 1
    store r0 6
    report 6 r0
    jmp seek_break

# Returns an 8N1 byte. Sample at an absolute deadline calculated from the start edge.
receive_byte:
    fall r1
    bz bad_character
    load r2 3
    mov r3 r2
    shr r3
    add r1 r3
    until r1
    sample r5
    bbit bad_character
    ldi r0 0
    ldi r4 8
read_bits:
    add r1 r2
    until r1
    sample r5
    ror8 r0
    addi r4 -1
    bnz read_bits
    add r1 r2
    until r1
    sample r5
    bnbit bad_character
    ret r7

# Bitwise CRC-8/MAXIM-DOW over sequence and payload, reflected polynomial 0x8c.
crc_byte:
    ldi r3 0x8c
    ldi r4 8
crc_bit:
    shr r0
    bnbit crc_next
    xor r0 r3
crc_next:
    addi r4 -1
    bnz crc_bit
    ret r6
