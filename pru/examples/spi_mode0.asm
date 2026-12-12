    set 0x08
    oe_on 0x0b
idle:
    pop r0
    clr 0x08
    shl r0
    putc 1
    jmp first_leading
finish:
    wait 3
    set 0x08
    jmp idle

; Spend the final half-cycle delivering RX and picking up the next TX byte.
last_trailing:
    flip 0x01
    push r1
    btxe finish
    pop r0
    shl r0
    putc 1
first_leading:
    .repeat 7
        flip 0x01
        wait 2
        getc 2
        rol r1
        nop
        flip 0x01
        shl r0
        putc 1
        wait 3
    .endr
    flip 0x01
    wait 2
    getc 2
    rol r1
    jmp last_trailing
