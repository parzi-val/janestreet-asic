; UART 115200 8N1 receiver. RX pin 1.
.equ BIT, (CLOCK_HZ + 57600) // 115200
.equ HALF, (BIT + 1) // 2

idle:
    wait 1, low
    delay HALF - 1
    jmp idle, high, 1
    mov isr, zero
    setx 8
    delay BIT - 3
bit:
    in 1, right, 7
    delay BIT - 2
    jmp bit, x--
    jmp framing, low, 1
    push
    jmp idle
framing:
    fault 0x82
    wait 1, high
    jmp idle
