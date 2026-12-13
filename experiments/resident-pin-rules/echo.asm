# Incumbent reaction engine for the matched pin-stream comparison.
    input 0
    output 1
again:
    rise r0
    drive low
    fall r0
    drive high
    jmp again
