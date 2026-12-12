    set 0x01
    oe_on 0x01
next:
    pop r0
    ldi r1, 8
    clr 0x01
    wait @UART_BIT-2
bit:
    shr r0
    putc 0
    addi r1, -1
    bz stop_bit
    wait @UART_BIT-5
    jmp bit
stop_bit:
    wait @UART_BIT-3
    set 0x01
    wait @UART_BIT
    jmp next
