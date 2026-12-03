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
rearm:
    add r5, r0, #2
    str r5, [r0, #0x608]
ack:
    add r1, r2, #0
    str r1, [r0, #0x400]
    b poll
