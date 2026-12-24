# Fixed-temperature DS18B20 test target derived from experiments/reactive/examples/onewire_sensor.asm.
# FAIL_ON_READ selects a one-shot scratchpad read. Zero disables the fault.
# FAULT_KIND selects a bad CRC (0), a silent scratchpad (1), or a
# fixed bad-CRC-then-silent script on reads 3 and 4 (2).
.equ BUS_PIN 6
.equ RESET_MIN 480us
.equ PRESENCE_OFFSET 30us
.equ PRESENCE_END 150us
.equ WRITE_THRESHOLD 25us
.equ TX_ASSERT 2us
.equ SLOT_RELEASE 48us
.equ EDGE_TIMEOUT 1000us
.equ FAIL_ON_READ 3
.equ FAULT_KIND 0
.equ SILENT_FAULT 1
.equ CRC_THEN_SILENT 2
.equ SCRIPT_LAST_READ 4
.equ GOOD_CRC 0x33
.equ BAD_CRC 0x32
.equ SILENT_REPORT 0x100
.equ SCRATCHPAD_SLOTS 72

    input BUS_PIN
    output BUS_PIN
    drive release
    li r0 FAIL_ON_READ
    ldi r5 FAULT_KIND
    cmpi r5 CRC_THEN_SILENT
    bnz init_countdown
    ldi r0 SCRIPT_LAST_READ
init_countdown:
    store r0 0
    li r3 EDGE_TIMEOUT
    timeout r3
wait_reset:
    marklow r0
    bz wait_reset
    rise r1
    bz wait_reset
    mov r2 r1
    sub r2 r0
    li r3 RESET_MIN
    cmp r2 r3
    blt wait_reset

presence:
    mov r2 r1
    li r3 PRESENCE_OFFSET
    add r2 r3
    at r2 low
    li r3 PRESENCE_END
    add r1 r3
    at r1 release
    until r1
    call r7 receive_byte
    cmpi r0 0xcc
    bz function_command
    cmpi r0 0x55
    bnz wait_reset

    # Match ROM for the fixed address 28:11:22:33:44:55:66:56.
    call r7 receive_byte
    cmpi r0 0x28
    bnz wait_reset
    call r7 receive_byte
    cmpi r0 0x11
    bnz wait_reset
    call r7 receive_byte
    cmpi r0 0x22
    bnz wait_reset
    call r7 receive_byte
    cmpi r0 0x33
    bnz wait_reset
    call r7 receive_byte
    cmpi r0 0x44
    bnz wait_reset
    call r7 receive_byte
    cmpi r0 0x55
    bnz wait_reset
    call r7 receive_byte
    cmpi r0 0x66
    bnz wait_reset
    call r7 receive_byte
    cmpi r0 0x56
    bnz wait_reset

function_command:
    call r7 receive_byte
    cmpi r0 0xbe
    bnz wait_reset

    ldi r6 GOOD_CRC
    load r5 0
    ldi r0 FAULT_KIND
    cmpi r0 CRC_THEN_SILENT
    bz scripted_fault
    cmpi r5 1
    bnz payload
    cmpi r0 SILENT_FAULT
    bz silent_reply
    jmp bad_crc_reply

scripted_fault:
    # The countdown reaches 2 on the third read, then 1 on the fourth.
    cmpi r5 1
    bz silent_reply
    cmpi r5 2
    bnz payload
bad_crc_reply:
    ldi r6 BAD_CRC

payload:
    # Fixed scratchpad payload at 25 degrees Celsius.
    ldi r0 0x90
    call r7 send_byte
    ldi r0 0x01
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

    mov r0 r6
    call r7 send_byte
    jmp report_attempt

silent_reply:
    # Account for the attempted read while leaving the pin released.
    drive release
    ldi r4 SCRATCHPAD_SLOTS
    li r3 SLOT_RELEASE
silent_slot:
    fall r1
    bz wait_reset
    add r1 r3
    until r1
    addi r4 -1
    bnz silent_slot
    li r6 SILENT_REPORT

report_attempt:
    report 11 r6              # A CRC byte or SILENT_REPORT
    load r5 0
    cmpi r5 0
    bz wait_reset
    addi r5 -1
    store r5 0
    jmp wait_reset

receive_byte:
    ldi r0 0
    ldi r4 8
receive_bit:
    fall r1
    bz wait_reset
    rise r2
    bz wait_reset
    mov r5 r2
    sub r2 r1
    li r1 RESET_MIN
    cmp r2 r1
    bge reset_in_command
    li r1 WRITE_THRESHOLD
    ldi r3 0
    cmp r2 r1
    bge receive_value
    ldi r3 1
receive_value:
    shr r3
    ror8 r0
    addi r4 -1
    bnz receive_bit
    ret r7
reset_in_command:
    # The driver may reset while the target is waiting for a new ROM command.
    mov r1 r5
    jmp presence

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
