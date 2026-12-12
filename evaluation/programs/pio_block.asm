    set 0x30, 0, 0x30
blocked:
    pull
    mov isr, osr
    push
    jmp blocked
