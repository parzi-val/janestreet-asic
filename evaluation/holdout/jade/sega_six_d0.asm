# Sega Mega Drive six-button pad, DE-9 pin 1 (D0) lane.
# GPIO0 is TH, GPIO1 is active-low Up, GPIO2 is active-low Z.
.equ WATCHDOG_SLICE 500us

output 6
input 0
li r7, WATCHDOG_SLICE
timeout r7
sample r1
restart_phase:
    ldi r2, 0                 # TH high is the usual between-acquisition state.
    cmpi r1, 0
    bnz normal
    ldi r2, 7                 # The next TH rise starts a fresh sequence.
normal:
    input 1
    jmp button
extended:
    input 2
button:
    sample r5
    drivebit r5
    jmp watch
identify:
    drive low
    jmp watch
eighth:
    drive release

watch:
    input 0
    ldi r6, 3
wait_slice:
    sample r4                 # Reconcile edges across timeout/setup instructions.
    cmp r4, r1
    bnz advance
    edge r3
    bnz edge_arrived
    addi r6, -1
    bnz wait_slice
    sample r4
    cmp r4, r1
    bnz advance
    jmp restart_phase

edge_arrived:
    sample r4
    cmp r4, r1
    bz wait_slice
advance:
    mov r1, r4
    addi r2, 1
    cmpi r2, 5
    bz identify
    cmpi r2, 6
    bz extended
    cmpi r2, 7
    bz eighth
    cmpi r2, 8
    bnz normal
    ldi r2, 0
    jmp normal
