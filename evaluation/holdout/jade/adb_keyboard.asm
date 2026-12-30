# Apple Standard Keyboard at fixed address 2, Talk registers 2 and 3.
.equ FIRST_WINDOW 500us
.equ SECOND_WINDOW 355us
.equ ATTENTION_MIN 775us
.equ ATTENTION_MAX 825us
.equ SYNC_MIN 62us
.equ SYNC_MAX 68us
.equ EDGE_LIMIT 110us
.equ CELL_MIN 96us
.equ CELL_MAX 104us
.equ ONE_MIN 25us
.equ ONE_MAX 45us
.equ ZERO_MIN 55us
.equ ZERO_MAX 75us
.equ STOP_MIN 67us
.equ STOP_MAX 73us
.equ TURNAROUND 160us
.equ SEND_CELL 80us
.equ SEND_ONE 28us
.equ SEND_ZERO 52us
.equ SEND_STOP 56us

output 6
input 6
seek_attention:
    li r5, FIRST_WINDOW
    timeout r5
    marklow r2
    bz seek_attention
    rise r3
    bnz check_attention
    li r5, SECOND_WINDOW
    timeout r5
    rise r3
    bz discard_long_low
check_attention:
    mov r1, r3
    sub r1, r2
    li r4, ATTENTION_MIN
    cmp r1, r4
    blt seek_attention
    li r4, ATTENTION_MAX
    cmp r4, r1
    blt seek_attention

    li r5, EDGE_LIMIT
    timeout r5
    fall r2
    bz seek_attention
    mov r1, r2
    sub r1, r3
    li r4, SYNC_MIN
    cmp r1, r4
    blt seek_attention
    li r4, SYNC_MAX
    cmp r4, r1
    blt seek_attention

    ldi r6, 0                  # Accumulate command MSB first.
    ldi r7, 8
read_bit:
    rise r3
    bz seek_attention
    mov r1, r3
    sub r1, r2
    shl r6
    li r4, ONE_MIN
    cmp r1, r4
    blt seek_attention
    li r4, ONE_MAX
    cmp r4, r1
    blt read_zero
    addi r6, 1
    jmp read_period
read_zero:
    li r4, ZERO_MIN
    cmp r1, r4
    blt seek_attention
    li r4, ZERO_MAX
    cmp r4, r1
    blt seek_attention
read_period:
    fall r3
    bz seek_attention
    mov r1, r3
    sub r1, r2
    li r4, CELL_MIN
    cmp r1, r4
    blt seek_attention
    li r4, CELL_MAX
    cmp r4, r1
    blt seek_attention
    mov r2, r3
    addi r7, -1
    bnz read_bit

    rise r3
    bz seek_attention
    mov r1, r3
    sub r1, r2
    li r4, STOP_MIN
    cmp r1, r4
    blt seek_attention
    li r4, STOP_MAX
    cmp r4, r1
    blt seek_attention

    cmpi r6, 0x2f              # Talk 3: fixed address, handler ID 1, SRQ disabled.
    bz identity
    cmpi r6, 0x2e              # Talk 2: modifier status; GPIO0 is active-low Shift.
    bnz seek_attention
    mov r2, r3
    li r6, 0xffff
    input 0
    sample r1
    input 6
    cmpi r1, 0
    bnz start_reply
    lhi r6, 0xfb
    jmp start_reply
identity:
    mov r2, r3
    li r6, 0x4201
    jmp start_reply

discard_long_low:
    rise r3
    bz discard_long_low
    jmp seek_attention

start_reply:
    li r4, TURNAROUND
    add r2, r4
    until r2
    sample r1
    bz seek_attention          # Bus must still be free at turnaround.
    li r5, SEND_CELL
    li r4, SEND_ONE
    call r0, send_pulse        # Start bit is one.
    ldi r7, 16
send_bit:
    shl r6
    bbit send_one
    li r4, SEND_ZERO
    jmp emit_bit
send_one:
    li r4, SEND_ONE
emit_bit:
    call r0, send_pulse
    addi r7, -1
    bnz send_bit
    li r4, SEND_STOP
    call r0, send_pulse
    until r3                  # Let the queued final release happen.
    jmp seek_attention

send_pulse:
    at r2, low
    mov r3, r2
    add r3, r4
    at r3, release
    add r2, r5
    ret r0
