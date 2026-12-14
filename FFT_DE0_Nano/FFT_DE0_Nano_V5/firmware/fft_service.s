.syntax unified
.arm
.text
.global _start

@ This file is the ARM assembler firmware executed in a loop by the FPGA's soft-core processor.
@ Its role is to act as an intermediary between the SPI registers (shared with the Raspberry Pi)
@ and the FFT hardware coprocessor (which cannot communicate directly with the SPI bus)
@ through defining the instructions executed by that processor.
@
@ The ARM processor is the controller, the assembly firmware is its program, and the FFT accelerator is the computing unit.

@ ==============================================================================
@ MMIO Address Map (accessed via zero-base register r0):
@   0x400        : SPI Slot 0  - Doorbell / sequence ID (Pi triggers, ARM echoes)
@   0x404        : SPI Slot 1  - Command opcode (1..6)
@   0x408        : SPI Slot 2  - Sample/bin index (0..31) or batch start (0, 8, 16, 24)
@   0x40C        : SPI Slot 3  - Single 32-bit packed complex word [16b Re | 16b Im]
@   0x410..0x42C : SPI Slots 4..11 - 8-word batch buffer (8 x 4 bytes = 32 bytes)
@   0x600        : FFT Coprocessor - Write input sample into RAM[index]
@   0x604        : FFT Coprocessor - Address/index pointer (0..31)
@   0x608        : FFT Coprocessor - Control/Status (write 1=run, 2=rearm; read bit 0=done)
@   0x60C        : FFT Coprocessor - Read output frequency bin from RAM[index]
@ ==============================================================================

// A. Initialization and wait
_start:
    sub r0, pc, pc          @ r0 = 0 (pc - pc = 0); constant zero base for absolute MMIO access
    add r1, r0, #0          @ r1 = 0; tracks the last acknowledged request sequence ID

@ --- MAIN POLLING LOOP: Wait for the Raspberry Pi to ring the doorbell (Slot 0) ---
poll:
    ldr r2, [r0, #0x400]    @ Read Slot 0 (current sequence ID written by host after arguments)
    subs r7, r2, r1         @ Compare new ID (r2) with last acknowledged ID (r1); r7 is scratch
    beq poll                @ If r2 == r1, no new command has arrived -> keep polling

    ldr r3, [r0, #0x404]    @ r3 = Slot 1 (command opcode: 1..6)
    ldr r4, [r0, #0x408]    @ r4 = Slot 2 (sample/bin index 0..31, or batch start 0, 8, 16, 24)

    @ Decode command opcode in r3 and branch to the corresponding handler
    subs r7, r3, #1
    beq load_sample         @ Opcode 1: Load 1 input sample from Slot 3
    subs r7, r3, #2
    beq run_fft             @ Opcode 2: Execute the 32-point FFT
    subs r7, r3, #3
    beq read_bin            @ Opcode 3: Read 1 output frequency bin into Slot 3
    subs r7, r3, #4
    beq rearm               @ Opcode 4: Reset/rearm the FFT coprocessor
    subs r7, r3, #5
    beq load_batch          @ Opcode 5: Load 8 input samples from Slots 4..11
    subs r7, r3, #6
    beq read_batch          @ Opcode 6: Read 8 output bins into Slots 4..11
    b poll                  @ Ignore invalid opcodes and return to polling

@ --- OPCODE 1: Copy 1 complex sample from Slot 3 into the FFT coprocessor ---
load_sample:
    ldr r5, [r0, #0x40c]    @ Read 32-bit packed complex sample [Re|Im] from Slot 3
    str r4, [r0, #0x604]    @ Set destination index (r4) in FFT coprocessor
    str r5, [r0, #0x600]    @ Write sample into coprocessor input RAM
    b ack                   @ Acknowledge completion

@ --- OPCODE 2: Trigger the 5-stage FFT and wait until hardware finishes ---
run_fft:
    add r5, r0, #1          @ r5 = 1 (Start command bit)
    str r5, [r0, #0x608]    @ Write 1 to coprocessor control register to start computation
wait_done:
    ldr r5, [r0, #0x608]    @ Poll coprocessor status register
    ands r7, r5, #1         @ Test bit 0 (done flag: 0 = busy, 1 = finished)
    beq wait_done           @ Loop while bit 0 is 0
    b ack                   @ FFT complete -> acknowledge completion

@ --- OPCODE 3: Copy 1 output frequency bin from the FFT coprocessor into Slot 3 ---
read_bin:
    str r4, [r0, #0x604]    @ Set source bin index (r4) in FFT coprocessor
    ldr r5, [r0, #0x60c]    @ Read 32-bit packed output bin X[r4] from coprocessor
    str r5, [r0, #0x40c]    @ Write result to Slot 3 BEFORE ack so it is ready when Pi sees ack
    b ack                   @ Acknowledge completion

@ --- OPCODE 5: Copy 8 samples from Slots 4..11 (0x410..0x42c) into FFT input RAM ---
@ r4 holds the first FFT index (0, 8, 16, or 24) and increments after each word.
@ r6 steps by 4 bytes (0, 4, 8, ..., 28) across Slots 4..11 (0x410..0x42c).
@ r2 is kept intact so a single acknowledgement is sent after all 8 words transfer.
load_batch:
    add r6, r0, #0          @ r6 = 0 (byte offset starting at Slot 4 = 0x410)
load_next:
    ldr r5, [r6, #0x410]    @ Read sample from Slot (4 + r6/4) at address (0x410 + r6)
    str r4, [r0, #0x604]    @ Set destination index (r4) in FFT coprocessor
    str r5, [r0, #0x600]    @ Write sample into coprocessor input RAM
    add r4, r4, #1          @ Advance FFT sample index (index + 1)
    add r6, r6, #4          @ Advance byte offset by 4 bytes (next 32-bit slot)
    subs r7, r6, #32        @ Check if 8 words (8 * 4 = 32 bytes) have been transferred
    bne load_next           @ If r6 != 32, copy the next sample
    b ack                   @ All 8 samples loaded -> send single acknowledgement

@ --- OPCODE 6: Copy 8 output bins from FFT output RAM into Slots 4..11 (0x410..0x42c) ---
read_batch:
    add r6, r0, #0          @ r6 = 0 (byte offset starting at Slot 4 = 0x410)
read_next:
    str r4, [r0, #0x604]    @ Set source bin index (r4) in FFT coprocessor
    ldr r5, [r0, #0x60c]    @ Read 32-bit packed output bin X[r4] from coprocessor
    str r5, [r6, #0x410]    @ Write bin into Slot (4 + r6/4) at address (0x410 + r6)
    add r4, r4, #1          @ Advance FFT bin index (index + 1)
    add r6, r6, #4          @ Advance byte offset by 4 bytes (next 32-bit slot)
    subs r7, r6, #32        @ Check if 8 words (8 * 4 = 32 bytes) have been transferred
    bne read_next           @ If r6 != 32, copy the next bin
    b ack                   @ All 8 bins written to Slots 4..11 -> send single acknowledgement

@ --- OPCODE 4: Reset/rearm the FFT coprocessor before a new 32-sample frame ---
rearm:
    add r5, r0, #2          @ r5 = 2 (Rearm/reset command bit)
    str r5, [r0, #0x608]    @ Write 2 to coprocessor control register (falls through into ack)

@ --- ACKNOWLEDGE: Echo sequence ID back to Slot 0 to notify the Raspberry Pi ---
ack:
    add r1, r2, #0          @ Update last acknowledged ID (r1 = r2)
    str r1, [r0, #0x400]    @ Write ID back to Slot 0 so Pi exits its polling loop
    b poll                  @ Return to polling loop for the next host command