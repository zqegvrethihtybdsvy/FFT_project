.syntax unified
.arm
.text
.global _start
_start:
    sub r0, pc, pc          @ Constant zero for absolute MMIO accesses.
    add r1, r0, #0          @ Last acknowledged request ID.
poll:
    ldr r2, [r0, #0x400]    @ Slot 0: host writes ID after all arguments.
    subs r7, r2, r1
    beq poll
    ldr r3, [r0, #0x404]    @ Slot 1: operation.
    ldr r4, [r0, #0x408]    @ Slot 2: sample/bin index.
    subs r7, r3, #1
    beq load_sample
    subs r7, r3, #2
    beq run_fft
    subs r7, r3, #3
    beq read_bin
    subs r7, r3, #4
    beq rearm
    subs r7, r3, #5
    beq load_batch
    subs r7, r3, #6
    beq read_batch
    b poll
load_sample:
    ldr r5, [r0, #0x40c]    @ Slot 3: packed complex input.
    str r4, [r0, #0x604]
    str r5, [r0, #0x600]
    b ack
run_fft:
    add r5, r0, #1
    str r5, [r0, #0x608]
wait_done:
    ldr r5, [r0, #0x608]
    ands r7, r5, #1
    beq wait_done
    b ack
read_bin:
    str r4, [r0, #0x604]
    ldr r5, [r0, #0x60c]
    str r5, [r0, #0x40c]    @ Result is visible before acknowledgement.
    b ack
@ r4 holds the first FFT index (0, 8, 16 or 24).
@ r6 steps by bytes through slots 4..11, CPU addresses 0x410..0x42c.
@ Keep r2 intact for a single acknowledgement after the eighth word.
load_batch:
    add r6, r0, #0
load_next:
    ldr r5, [r6, #0x410]
    str r4, [r0, #0x604]
    str r5, [r0, #0x600]
    add r4, r4, #1
    add r6, r6, #4
    subs r7, r6, #32
    bne load_next
    b ack
read_batch:
    add r6, r0, #0
read_next:
    str r4, [r0, #0x604]
    ldr r5, [r0, #0x60c]
    str r5, [r6, #0x410]
    add r4, r4, #1
    add r6, r6, #4
    subs r7, r6, #32
    bne read_next
    b ack
rearm:
    add r5, r0, #2
    str r5, [r0, #0x608]
ack:
    add r1, r2, #0
    str r1, [r0, #0x400]
    b poll
