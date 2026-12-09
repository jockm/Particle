; =============================================================================
; File: firmware/particleman/kernel/kernel_hw.asm
; Project: Particle RISC Architecture, ParticleMan
; Description: The kernel's few instructions Action has no words for
;              (kernel.md, 6: assembly where Action isn't practical). Each is
;              an `asm` routine (action-language-guide.md, 2.6): arguments in
;              R1-R4, the result in R1; R5-R10 kept.
; =============================================================================

.include "lib/common.inc"
.include "lib/particleman/abi/abi.inc"

; The cores the kernel keeps a pending notify for (kernel.act's MaxCores)
.define KMaxCores 16

; ---------------------------------------------------------------------------
; Vector 2: an MBOX (a worker's Request or Exited, or the I/O core's
; Datagram or Tick). An MBOX trap returns with RETI and must keep every register, so
; this handler is assembly, not an Action trap() handler (those return through
; R14, as a TRAP does). It records the notify word in kernel.act's
; pending[source], sets datagramWaiting, or counts a tick in _kTicks, in
; the shadow bank.
; ---------------------------------------------------------------------------
_KNotify:
    LDIS    R1, NI_MBOX_VALUE
    LD32    R1, (R1)
    LDIS    R2, NI_MBOX_SOURCE
    LD32    R2, (R2)
    LDI     R3, 0xFF
    AND     R2, R3
    LD      R3, R1                      ; The kind: the low 8 bits
    LDI     R4, 0xFF
    AND     R3, R4
    LD      R4, PmNotifyKindDatagram
    BNE     R3, R4, _kNotifyTick
    LDI     R2, _datagramWaiting
    LD      R1, 1
    ST32    (R2), R1
    BRA     _kNotifyDone
_kNotifyTick:
    LD      R4, PmNotifyKindTick
    BNE     R3, R4, _kNotifyWorker
    LDI     R2, _kTicks
    LD32    R1, (R2)
    ADD     R1, 1
    ST32    (R2), R1
    BRA     _kNotifyDone
_kNotifyWorker:
    LDI     R3, KMaxCores
    LD      R4, R2
    SLT     R4, R3
    FBRA.Z  R4, _kNotifyDone            ; Not a core the kernel knows
    SHIFTL  R2, 2
    LDI     R3, _pending
    ADD     R2, R3
    ST32    (R2), R1
_kNotifyDone:
    XCHGMOST                            ; The interrupted code's registers
    RETI

; Vector 2's slot: to the shadow bank, then _KNotify
    .align  TRAP_STRIDE_BYTES
_kNotifySlot:
    XCHGMOST
    LOAD_R14_32 _KNotify
    JMP     R14, R0
    .align  TRAP_STRIDE_BYTES

; asm void HwInstallNotify(): puts _kNotifySlot in vector 2, MBOX traps
; masked meanwhile.
_HwInstallNotify:
    DI
    LDI     R2, _kNotifySlot
    LDI     R3, PmVectorTableBase + PmVectorNotify * PmVectorStride
    LD      R4, PmVectorStride / 4
_hwInstallWord:
    LD32    R1, (R2++)
    ST32    (R3++), R1
    SUB     R4, 1
    BBRA.NZ R4, _hwInstallWord
    EI
    RRET

; asm void HwMbox(u32 value, u32 target): MBOX `value` to core target[7:0],
; vector target[11:8]. Waits while it can't be sent.
_HwMbox:
    MBOX    R1, R2
    RRET

; asm void HwConfig(u32 word): a store to NI_CONFIG (mbox_design.md, part 6).
_HwConfig:
    LDIS    R2, NI_CONFIG
    ST32    (R2), R1
    RRET

; asm void HwPut(u32 channel, u32 value): writes `value` to `channel`, waiting
; while it is full (a FIFO.W to a full channel is dropped).
_HwPut:
    LD      R13, R14                    ; FIFO.TRYW answers in R14
_hwPutAgain:
    FIFO.TRYW R2, R1
    BBRA.Z  R14, _hwPutAgain
    JMP     R13, R0

; asm u32 HwEmpty(u32 channel): 1 when `channel` has nothing to read.
_HwEmpty:
    FIFO.STAT R1, R1
    AND     R1, 1
    RRET

; asm void HwSleep(): waits for an MBOX trap unless one is pending. With MBOX
; traps masked, WAIT ends at once when one is pending; EI then takes it. The
; caller checks what the handler recorded, with traps masked (HwMask), before
; it sleeps, so none is lost.
_HwSleep:
    WAIT
    EI
    RRET

; asm u32 HwTakeDatagram(): 1 when the I/O core has said a message is coming
; since the last call (datagramWaiting), which it clears.
_HwTakeDatagram:
    LDI     R2, _datagramWaiting
    LD32    R1, (R2)
    ST32    (R2), R0
    RRET

; asm u32 HwTicks(): the I/O core's ticks so far (PmNotifyKindTick).
_HwTicks:
    LDI     R1, _kTicks
    LD32    R1, (R1)
    RRET

; asm void HwMask() / HwUnmask(): MBOX traps off, on.
_HwMask:
    DI
    RRET
_HwUnmask:
    EI
    RRET

    .align  4
; The ticks counted by _KNotify
_kTicks:
    .word   0
