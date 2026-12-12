; Lane 1 owns pin 5, but asks to drive pin 4 low as well.
    set 0x30, 0, 0x30
blocked:
    pull
    mov isr, osr
    push
    jmp blocked
