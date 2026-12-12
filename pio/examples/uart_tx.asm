; UART 115200 8N1 transmitter. TX pin 0.
.equ BIT, (CLOCK_HZ + 57600) // 115200

    set 1, 1, 1
idle:
    pull
    set 1, 0, 1
    delay BIT - 2
    setx 8
bit:
    out 0, right, 0
    delay BIT - 2
    jmp bit, x--
    set 1, 1, 1
    delay BIT
    jmp idle
