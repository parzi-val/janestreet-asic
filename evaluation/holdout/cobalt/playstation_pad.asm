# Sony DualShock-compatible response on the PlayStation controller DAT lane.
# GPIO0 = /ATT, GPIO1 = CLK, GPIO2 = CMD, GPIO6 = open-drain DAT.
# The ACK lane is outside this single-output implementation.
.equ EDGE_TIMEOUT, 100us
.equ SELECT_TIMEOUT, 200us
.equ CONFIG, 0

    output 6
    ldi r0, 0
    store r0, CONFIG

wait_select:
    drive release
    input 0
    li r0, SELECT_TIMEOUT
    timeout r0
    sample r0
    bz wait_deselect
    fall r0
    bz wait_select
    li r0, EDGE_TIMEOUT
    timeout r0

    ldi r0, 0xff
    call r7, transfer
    cmpi r1, 0x01
    bnz wait_select

    load r4, CONFIG
    cmpi r4, 0
    bnz config_command
    ldi r0, 0x41
    call r7, transfer
    cmpi r1, 0x43
    bz enter_config
    cmpi r1, 0x42
    bnz wait_select

    ldi r0, 0x5a
    call r7, transfer
    ldi r0, 0xff
    call r7, transfer
    ldi r0, 0x7f
    call r7, transfer
    jmp wait_select

enter_config:
    ldi r0, 0x5a
    call r7, transfer
    ldi r0, 0xff
    call r7, transfer
    mov r5, r1
    ldi r0, 0x7f
    call r7, transfer
    cmpi r5, 1
    bnz wait_select
    store r5, CONFIG
    jmp wait_select

config_command:
    ldi r0, 0xf3
    call r7, transfer
    cmpi r1, 0x45
    bz query_model
    cmpi r1, 0x47
    bz query_parameters
    cmpi r1, 0x43
    bz exit_config
    jmp wait_select

query_model:
    ldi r0, 0x5a
    call r7, transfer
    ldi r0, 0x01
    call r7, transfer
    ldi r0, 0x02
    call r7, transfer
    ldi r0, 0
    call r7, transfer
    ldi r0, 0x02
    call r7, transfer
    ldi r0, 0x01
    call r7, transfer
    ldi r0, 0
    call r7, transfer
    jmp wait_select

query_parameters:
    ldi r0, 0x5a
    call r7, transfer
    ldi r0, 0
    call r7, transfer
    ldi r0, 0
    call r7, transfer
    ldi r0, 0x02
    call r7, transfer
    ldi r0, 0
    call r7, transfer
    ldi r0, 0x01
    call r7, transfer
    ldi r0, 0
    call r7, transfer
    jmp wait_select

exit_config:
    ldi r0, 0x5a
    call r7, transfer
    ldi r0, 0
    call r7, transfer
    mov r5, r1
    ldi r6, 5
exit_padding:
    ldi r0, 0
    call r7, transfer
    addi r6, -1
    bnz exit_padding
    cmpi r5, 0
    bnz wait_select
    store r5, CONFIG
    jmp wait_select

wait_deselect:
    rise r0
    jmp wait_select

# Exchange one byte, LSB first. r0 = outgoing, r1 = incoming.
# An absent edge or early /ATT deassertion discards the current frame.
transfer:
    ldi r1, 0
    ldi r2, 8
transfer_bit:
    input 1
    fall r3
    bz wait_select
    input 0
    sample r3
    bnz wait_select
    drivebit r0
    shr r0
    input 1
    rise r3
    bz wait_select
    input 0
    sample r3
    bnz wait_select
    input 2
    sample r3
    ror8 r1
    addi r2, -1
    bnz transfer_bit
    ret r7
