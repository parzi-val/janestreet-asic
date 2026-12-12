start_scan:
    getc 1
    bc start_scan
    wait @UART_HALF-2
    getc 1
    bc start_scan
    ldi r0, 0
    ldi r1, 8
next_bit:
    wait @UART_BIT-4
    getc 1
    ror r0
    addi r1, -1
    bnz next_bit
    wait @UART_BIT-4
    getc 1
    bnc framing_error
    push r0
    jmp start_scan
framing_error:
    fault
