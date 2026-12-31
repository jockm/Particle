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

; How many times a reader looks for the notify of a message whose words are
; there, before it goes on without it
.define KNotifyTries 64

; ---------------------------------------------------------------------------
; Vector 2: an MBOX (a worker's Request or Exited, or the I/O core's
; Datagram or Tick). An MBOX trap returns with RETI and must keep every register, so
; this handler is assembly, not an Action trap() handler (those return through
; R14, as a TRAP does). It records the notify word in kernel.act's
; pending[source], counts a message coming in datagramWaiting, or counts a
; tick in _kTicks, in the shadow bank. datagramWaiting is the messages the I/O
; core has said are coming (its notify comes before each message's words)
; that nobody has started to read yet: whoever reads a message's head takes
; one off (HwGotMessage, or HwStream itself). A notify still on its way, or
; pending while traps are masked, when its message's words are read already
; would be counted after them, and never taken off: so they wait for it a
; little when there is none to take (KNotifyTries).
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
    LEA     R2, _datagramWaiting
    LD32    R1, (R2)
    ADD     R1, 1
    ST32    (R2), R1
    BRA     _kNotifyDone
_kNotifyTick:
    LD      R4, PmNotifyKindTick
    BNE     R3, R4, _kNotifyWorker
    LEA     R2, _kTicks
    LD32    R1, (R2)
    ADD     R1, 1
    ST32    (R2), R1
    BRA     _kNotifyNews
_kNotifyWorker:
    LD      R4, PmNotifyKindPatched
    BNE     R3, R4, _kNotifyCall
    LD      R1, 1                       ; A bit for the core (HwPatched)
    SHIFTL  R1, R2
    LEA     R2, _kPatched
    LD32    R3, (R2)
    OR      R3, R1
    ST32    (R2), R3
    BRA     _kNotifyDone
_kNotifyCall:
    LDI     R3, KMaxCores
    LD      R4, R2
    SLT     R4, R3
    FBRA.Z  R4, _kNotifyDone            ; Not a core the kernel knows
    SHIFTL  R2, 2
    LOAD32  R3, _pending                ; The kernel's BSS: past LDI's reach
    ADD     R2, R3
    ST32    (R2), R1
_kNotifyNews:
    LD      R1, 1
    LEA     R2, _kNews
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
    LEA     R2, _kNotifySlot
    LDI     R3, PmVectorTableBase + PmVectorNotify * PmVectorStride
    LD      R4, PmVectorStride / 4
_hwInstallWord:
    LD32    R1, (R2++)
    ST32    (R3++), R1
    SUB     R4, 1
    BBRA.NZ R4, _hwInstallWord
    EI
    RRET

; ---------------------------------------------------------------------------
; Tasks in core 0 (phase 7, step 2; modules.md 7.6). A task is a mini program
; (a module) with a stack of its own (PM-645). The kernel runs on its own
; stack, and switches to a task (HwToTask) when the task can go on; the task
; switches back (HwToKernel) when it ends, or in an OS call: one that waits,
; and once after every call. A switch keeps what a call keeps, R5-R10 and the
; return address, on the stack it leaves, and the stack pointer in
; kernel.act's kernelSp or taskSp[t].
; ---------------------------------------------------------------------------

; Keeps the context on this stack: R14 first, then R5-R10
.macro KSaveContext
    PUSH32  R14
    PUSH32  R5
    PUSH32  R6
    PUSH32  R7
    PUSH32  R8
    PUSH32  R9
    PUSH32  R10
.endmacro

; The context KSaveContext kept, from this stack, and back into it
.macro KResumeContext
    POP32   R10
    POP32   R9
    POP32   R8
    POP32   R7
    POP32   R6
    POP32   R5
    POP32   R14
    RRET
.endmacro

; asm void HwToTask(u32 t): runs task t until it switches back
_HwToTask:
    KSaveContext
    LOAD32  R2, _kernelSp
    ST32    (R2), R15
    SHIFTL  R1, 2
    LOAD32  R2, _taskSp
    ADD     R2, R1
    LD32    R15, (R2)
    KResumeContext

; asm void HwToKernel(u32 t): task t (the one running) gives way to the
; kernel; it returns when the kernel runs the task again
_HwToKernel:
    KSaveContext
    SHIFTL  R1, 2
    LOAD32  R2, _taskSp
    ADD     R2, R1
    ST32    (R2), R15
    LOAD32  R2, _kernelSp
    LD32    R15, (R2)
    KResumeContext

; Where a new task starts: the kernel builds its stack as KSaveContext would
; have left it, with R5 its entry and R14 this. ModuleMain's result is its
; exit status; taskReturned (kernel.act) ends the task and never returns.
_KTaskStart:
    JMP     R5, R14                     ; ModuleMain
    RCALL   _taskReturned               ; R1: the status
_kTaskGone:
    BRA     _kTaskGone

; asm u32 HwTaskStart(): the address of _KTaskStart, for a new task's stack
_HwTaskStart:
    LEA     R1, _KTaskStart
    RRET

; Vector 1: TRAP 1 from a task, an OS call (PM-646): R1 the call, R2-R4 its
; arguments, R14 the return address. The slot keeps the return address in
; R13 (a TRAP may change R11-R13, as a call may) and jumps to _KOsCall, which
; calls kernel.act's taskCall: the result in R1, the error in R2, R3 and R4
; kept, as the worker stub does.
    .align  TRAP_STRIDE_BYTES
_kOsCallSlot:
    LD      R13, R14
    LOAD_R14_32 _KOsCall
    JMP     R14, R0
    .align  TRAP_STRIDE_BYTES

_KOsCall:
    PUSH32  R13
    PUSH32  R3
    PUSH32  R4
    RCALL   _taskCall
    POP32   R4
    POP32   R3
    POP32   R14
    RRET

; asm void HwInstallOsCall(): puts _kOsCallSlot in vector 1
_HwInstallOsCall:
    DI
    LEA     R2, _kOsCallSlot
    LDI     R3, PmVectorTableBase + PmVectorOsCall * PmVectorStride
    LD      R4, PmVectorStride / 4
_hwInstallOsWord:
    LD32    R1, (R2++)
    ST32    (R3++), R1
    SUB     R4, 1
    BBRA.NZ R4, _hwInstallOsWord
    EI
    RRET

; ---------------------------------------------------------------------------
; The kernel's heap: the runtime's allocator (lib/alloc.asm), kept below a
; limit, KStackBytes under the top of memory, where the kernel's own stack
; is. A task's image and stack come from it, and its modules' allocations (the
; host import, PM-619). The allocator takes the first free chunk that fits,
; or else moves its break up; it is called only when one of those stays below
; the limit, so the break never passes it.
; ---------------------------------------------------------------------------

.define KStackBytes 0x2000

; R1 = bytes wanted. R1 = 1 when the allocator can give them below the limit;
; else 0. Changes R2-R4, R13.
_kRoom:
    PUSH32  R14                         ; LOAD32 changes R14
    LD      R13, R1
    SHIFTR  R13, 12
    SHIFTR  R13, 12
    BRA.NZ  R13, .kRoomNone             ; 16 MiB or more: no
    ADD     R1, 3                       ; The chunk, as _rt_alloc makes it:
    LOAD32  R2, 0xFFFFFFFC              ; the bytes rounded up to a word, and
    AND     R1, R2                      ; its 8-byte header; at least 12
    ADD     R1, 8
    LD      R2, R1
    LD      R3, 12
    SLT     R2, R3
    BRA.Z   R2, .kRoomFree
    LD      R1, 12
.kRoomFree:
    LOAD32  R2, _free_list_head         ; A free chunk that holds it
    LD32    R2, (R2)
.kRoomNext:
    BRA.Z   R2, .kRoomBreak
    LD32    R3, (R2)                    ; Its size
    LOAD32  R4, 0xFFFFFFFC
    AND     R3, R4
    SLT     R3, R1                      ; 1 when too small
    BRA.Z   R3, .kRoomYes
    ADD     R2, 8
    LD32    R2, (R2)                    ; The next free chunk
    BRA     .kRoomNext
.kRoomBreak:
    LOAD32  R2, _heap_ptr               ; Or the break, moved up by it
    LD32    R2, (R2)                    ; (0 before the first allocation)
    BRA.NZ  R2, .kRoomAt
.ifdef __bss_bytes
    LOAD32  R2, __image_end + __bss_bytes
.else
    LOAD32  R2, __image_end
.endif
.kRoomAt:
    ADD     R2, R1                      ; The break after it
    CPUINFO R3, CPUINFO_TCM_BYTES
    LDI     R13, KStackBytes
    SUB     R3, R13                     ; The limit
    SLT     R3, R2                      ; 1 when past it
    BRA.Z   R3, .kRoomYes
.kRoomNone:
    LD      R1, 0
    POP32   R14
    RRET
.kRoomYes:
    LD      R1, 1
    POP32   R14
    RRET

; asm u32 HwAlloc(u32 bytes): zeroed bytes from the heap; 0 when they don't fit
_HwAlloc:
    PUSH32  R14
    PUSH32  R1
    RCALL   _kRoom
    LD      R13, R1
    POP32   R1
    BRA.Z   R13, .hwAllocNone
    RCALL   _rt_alloc_zero
    POP32   R14
    RRET
.hwAllocNone:
    LD      R1, 0
    POP32   R14
    RRET

; asm void HwFree(u32 at): gives back what HwAlloc gave
_HwFree:
    PUSH32  R14
    RCALL   _rt_free
    POP32   R14
    RRET

; The kernel's exports to its modules: the host allocator (PM-619; modules.md
; 7.5), a dispatcher as a library's, R12 the index (PmHostAllocZero,
; PmHostFree, PmHostRealloc). A module's host import holds its address.
_KHost:
    LD      R11, R12
    LD      R13, PmHostExportCount
    SLT     R11, R13                    ; Unsigned: 1 when the index is below the count
    BRA.Z   R11, _kHostBad
    JTBL    R12, 4
    BRA     _kHostAllocZero
    BRA     _kHostFree
    BRA     _kHostRealloc
_kHostBad:
    LD      R1, 0
    LDI     R2, PmErrBadCall
    RRET

_kHostAllocZero:
    BRA     _HwAlloc
_kHostFree:
    BRA     _HwFree

; R1 the payload (0: none), R2 its new size: R1 the new payload, or 0 (the
; old one is kept). Not _rt_realloc, which may move the break past the
; limit: a new payload (HwAlloc), the old one's bytes copied, the old freed.
_kHostRealloc:
    PUSH32  R14
    PUSH32  R5
    PUSH32  R6
    PUSH32  R7
    LD      R5, R1                      ; The old payload
    LD      R6, R2                      ; The new size
    LD      R1, R2
    RCALL   _HwAlloc
    BRA.Z   R1, .kReallocDone
    LD      R7, R1                      ; The new payload
    BRA.Z   R5, .kReallocDone
    LD      R2, R5                      ; The old payload's bytes: its chunk's
    SUB     R2, 8                       ; size, less the header
    LD32    R2, (R2)
    LOAD32  R3, 0xFFFFFFFC
    AND     R2, R3
    SUB     R2, 8
    ADD     R6, 3                       ; At most the new size, in words
    AND     R6, R3
    LD      R3, R6
    SLT     R3, R2                      ; 1 when the new size is smaller
    BRA.Z   R3, .kReallocCopy
    LD      R2, R6
.kReallocCopy:
    LD      R3, R5
    LD      R4, R7
.kReallocWord:
    BRA.Z   R2, .kReallocCopied
    LD32    R13, (R3++)
    ST32    (R4++), R13
    SUB     R2, 4
    BRA     .kReallocWord
.kReallocCopied:
    LD      R1, R5
    RCALL   _rt_free
    LD      R1, R7
.kReallocDone:
    POP32   R7
    POP32   R6
    POP32   R5
    POP32   R14
    RRET

; asm u32 HwHost(): the address of _KHost, for a module's host import
_HwHost:
    LEA     R1, _KHost
    RRET

; ---------------------------------------------------------------------------
; Calls to a loaded driver (phase 8, step 3): HwDrvUse names its dispatcher,
; then each HwDrv<call> puts the call's index in R12 and jumps to it, so
; R1-R4, R14 and the stack reach the driver's function as Action left them,
; and it returns straight to the kernel (modules.md 7.4).

; asm void HwDrvUse(u32 dispatch)
_HwDrvUse:
    LEA     R2, _kDrvNow
    ST32    (R2), R1
    RRET

; asm void HwLibEnd(u32 dispatch): the index PmLibEnd to a library's or a
; driver's dispatcher, which returns straight to the kernel (AT-734)
_HwLibEnd:
    LD      R12, 0                      ; PmLibEnd, 0xFFFFFFFF: LOAD32 would
    SUB     R12, 1                      ; change R14, the return address
    JMP     R1, R0

_HwDrvDescribe:
    LD      R12, 0
    BRA     _kDrvGo
_HwDrvOpen:
    LD      R12, 1
    BRA     _kDrvGo
_HwDrvClose:
    LD      R12, 2
    BRA     _kDrvGo
_HwDrvRead:
    LD      R12, 3
    BRA     _kDrvGo
_HwDrvWrite:
    LD      R12, 4
    BRA     _kDrvGo
_HwDrvPosition:
    LD      R12, 5
    BRA     _kDrvGo
_HwDrvRelocate:
    LD      R12, 6
    BRA     _kDrvGo
_HwDrvReadEntry:
    LD      R12, 7
    BRA     _kDrvGo
_HwDrvDelete:
    LD      R12, 8
    BRA     _kDrvGo
_HwDrvRename:
    LD      R12, 9
    BRA     _kDrvGo
_HwDrvMeta:
    LD      R12, 10
    BRA     _kDrvGo
_HwDrvMetaOf:
    LD      R12, 11
    BRA     _kDrvGo
_HwDrvSetMeta:
    LD      R12, 12
    BRA     _kDrvGo
_HwDrvUnload:
    LD      R12, 14
_kDrvGo:
    LEA     R13, _kDrvNow
    LD32    R13, (R13)
    JMP     R13, R0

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

; ---------------------------------------------------------------------------
; The ThinServer driver's read stream (thinsrv.readTo; kernel.md 6.6): the
; loop that runs a block at a time, here so that a block costs core 0 little
; more than its copy.
;
; asm u32 HwStream(u32 st[], u32 rx[]): keeps ReadsInFlight FILE_READs in
; flight, and sends each answer that is the next block on to st's channel
; as it comes: st's header word, the length word (More but on the last),
; then the block's words straight from the I/O core's channel. Returns
;   0  every block was sent on;
;   1  no answer came in TimeoutTicks of the I/O core's ticks;
;   2  a message that isn't the next block's answer: its first StRead words
;      are in rx, StLeft more are still in the channel (the driver deals
;      with it: a block that came early, an error, console input, ...);
;   3  the next block came early, and is held by the driver.
; The state is st's (the St offsets, words); the driver sets it up.
; ---------------------------------------------------------------------------
.define StSendNext   0      ; The next block to ask for
.define StSendOn     1      ; The next block to send on
.define StBlocks     2      ; Blocks in all
.define StTotal      3      ; Bytes in all
.define StChan       4      ; Where they go
.define StHead       5      ; The header word of each message there
.define StIp         6      ; The server
.define StPort       7
.define StHandle     8      ; ThinServer's handle
.define StBase       9      ; The file's offset of the first block
.define StSeq        10     ; The last sequence number used
.define StStart      11     ; The tick the timeout counts from
.define StSendOff    12     ; Bytes before block StSendNext
.define StLastBytes  13     ; The last block's bytes
.define StLeft       14     ; Out (2): the words of rx's message still in the channel
.define StRead       15     ; Out (2): the words of it in rx
.define StSlotSeq    16     ; 4 words: each slot's read's answer's rx[4] (its sequence
                            ; number << 16, session 1)
.define StSlotGot    20     ; 4 words: its bytes when held, or NotYet (all ones)
.define StBlockBytes 1008   ; The most a FILE_READ gives
.define StTimeout    10     ; Ticks (TimeoutTicks)
.define TsFileReadOp 0x45
.define TsFileReadAnswer 0x46

.macro ST_GET reg, idx
    LDI     R13, (%idx) * 4
    ADD     R13, R5
    LD32    %reg, (R13)
.endmacro

.macro ST_SET idx, reg
    LDI     R13, (%idx) * 4
    ADD     R13, R5
    ST32    (R13), %reg
.endmacro

; Writes reg to channel chan, waiting while it is full. Changes R14.
.macro PUT_WAIT reg, chan, again
%again:
    FIFO.TRYW %reg, %chan
    BBRA.Z  R14, %again
.endmacro

; One word from the I/O core's channel (R7) to the worker's (R8), in R2
.macro COPY_WORD again
    FIFO.R  R2, R7
%again:
    FIFO.TRYW R2, R8
    BBRA.Z  R14, %again
.endmacro

_HwStream:
    PUSH32  R14
    PUSH32  R5
    PUSH32  R6
    PUSH32  R7
    PUSH32  R8
    PUSH32  R9
    PUSH32  R10
    LD      R5, R1                      ; st
    LD      R6, R3                      ; rx
    LD      R7, PmChanCore0Io
    ST_GET  R8, StChan
    ST_GET  R9, StSendOn                ; Kept in registers until the return
    ST_GET  R10, StSendNext

; Asks for blocks until ReadsInFlight are in flight, or every block has been
_sFill:
    ST_GET  R2, StBlocks
    LD      R3, R10
    SLT     R3, R2
    BRA.Z   R3, _sFilled
    LD      R2, R9
    ADD     R2, 4                       ; ReadsInFlight
    LD      R3, R10
    SLT     R3, R2
    BRA.Z   R3, _sFilled
    ST_GET  R2, StSeq                   ; The next sequence number, 1 to 0xFFFF
    ADD     R2, 1
    LDI     R3, 0xFFFF
    SLT     R3, R2
    FBRA.Z  R3, _sSeqOk
    LD      R2, 1
_sSeqOk:
    ST32    (R13), R2                   ; ST_GET left R13 at StSeq
    SHIFTL  R2, 8                       ; Session 1, the sequence number: the
    SHIFTL  R2, 8                       ; request's word, and its answer's rx[4]
    ADD     R2, 1
    LD      R3, R10                     ; Its slot: sendNext & 3
    AND     R3, 3
    SHIFTL  R3, 2
    ADD     R3, R5
    LDI     R13, StSlotSeq * 4
    ADD     R13, R3
    ST32    (R13), R2
    ADD     R13, 8                      ; StSlotGot's
    ADD     R13, 8
    LDIS    R4, 0xFFFF                  ; NotYet
    ST32    (R13), R4
    ST_GET  R3, StSendOff               ; Its bytes: StBlockBytes, less for the last
    ST_GET  R4, StTotal
    SUB     R4, R3
    LDI     R12, StBlockBytes
    LD      R11, R12
    SLT     R11, R4
    FBRA.Z  R11, _sWant
    LD      R4, R12
_sWant:
    LDI     R11, 20 | (PmNetKindDatagram << PmNetKindShift)
    PUT_WAIT R11, R7, _sPut1
    ST_GET  R11, StIp
    PUT_WAIT R11, R7, _sPut2
    ST_GET  R11, StPort
    PUT_WAIT R11, R7, _sPut3
    LDI     R11, 1 | (TsFileReadOp << 8) ; Version 1, FILE_READ
    PUT_WAIT R11, R7, _sPut4
    PUT_WAIT R2, R7, _sPut5
    LD      R11, 8                      ; Payload bytes
    PUT_WAIT R11, R7, _sPut6
    ST_GET  R11, StHandle               ; Handle, length
    SHIFTL  R4, 8
    SHIFTL  R4, 8
    OR      R11, R4
    PUT_WAIT R11, R7, _sPut7
    ST_GET  R11, StBase                 ; Offset
    ADD     R11, R3
    PUT_WAIT R11, R7, _sPut8
    ADD     R3, R12
    ST_SET  StSendOff, R3
    ADD     R10, 1
    BRA     _sFill

_sFilled:
    ST_GET  R2, StBlocks
    LD      R1, R9
    SEQ     R1, R2
    BRA.NZ  R1, _sDone

; Waits for a message: sleeps unless one is coming, or until the timeout
_sWait:
    FIFO.STAT R1, R7
    AND     R1, 1
    BRA.Z   R1, _sMsg                   ; Something to read
    LEA     R12, _kTicks
    LD32    R12, (R12)
    LD      R2, R12
    ST_GET  R3, StStart
    SUB     R2, R3
    LD      R3, StTimeout
    SLT     R2, R3
    BRA.Z   R2, _sTimeout
    LEA     R2, _kNews                  ; A tick or a request: the kernel
    LD32    R2, (R2)                    ; serves it, and calls again
    BRA.NZ  R2, _sNews
    DI
    LEA     R2, _datagramWaiting
    LD32    R3, (R2)
    BRA.NZ  R3, _sPoll                  ; Coming: poll until it is there
    FIFO.STAT R1, R7
    AND     R1, 1
    BRA.Z   R1, _sPoll
    LEA     R2, _kNews                  ; A tick or a request since
    LD32    R2, (R2)
    BRA.NZ  R2, _sPoll
    WAIT
_sPoll:
    EI
    BRA     _sWait

; A message: its head and up to 7 more words into rx
_sMsg:
    LDI     R1, KNotifyTries
_sTake:
    DI                                  ; One fewer coming
    LEA     R2, _datagramWaiting
    LD32    R3, (R2)
    BRA.NZ  R3, _sTaken
    EI                                  ; Its notify comes now, if it is late
    SUB     R1, 1
    BRA.NZ  R1, _sTake
    BRA     _sCounted
_sTaken:
    SUB     R3, 1
    ST32    (R2), R3
_sCounted:
    EI
    FIFO.R  R1, R7
    LD      R2, R6
    ST32    (R2++), R1
    LDI     R3, PmNetBytesMask          ; The words after the head
    LD      R11, R1
    AND     R11, R3
    ADD     R11, 3
    SHIFTR  R11, 2
    ADD     R11, PmNetHeaderWords - 1
    LD      R3, 6                       ; At least 7 (a FILE_READ answer's):
    SLT     R3, R11                     ; the 7 first
    BRA.Z   R3, _sShort
    FIFO.R  R3, R7
    ST32    (R2++), R3
    FIFO.R  R3, R7
    ST32    (R2++), R3
    FIFO.R  R3, R7                      ; rx[3]: the type
    ST32    (R2++), R3
    LD      R12, R3
    FIFO.R  R3, R7                      ; rx[4]: the session, the sequence number
    ST32    (R2++), R3
    LD      R14, R3
    FIFO.R  R3, R7                      ; rx[5]: the status
    ST32    (R2++), R3
    LD      R4, R3
    FIFO.R  R3, R7                      ; rx[6]: the handle, the bytes
    ST32    (R2++), R3
    LD      R13, R3
    FIFO.R  R3, R7                      ; rx[7]: the offset
    ST32    (R2++), R3
    SUB     R11, 7                      ; The words still in the channel
    ; The next block's answer: a datagram, FILE_READ's answer (version 1, no
    ; flags but IS_REPLY), session 1 and the slot's sequence number, status
    ; OK, the block's bytes, and all of them still in the channel
    LD      R2, R1
    SHIFTR  R2, PmNetKindShift
    AND     R2, PmNetKindMask
    LD      R1, PmNetKindDatagram
    SEQ     R2, R1
    BRA.Z   R2, _sOther
    LDI     R2, 0xFFFF
    AND     R12, R2
    LDI     R2, 1 | (TsFileReadAnswer << 8)
    SEQ     R12, R2
    BRA.Z   R12, _sOther
    SHIFTR  R4, 8                       ; Status OK
    SHIFTR  R4, 8
    BRA.NZ  R4, _sOther
    LD      R2, R9                      ; rx[4]: the slot's
    AND     R2, 3
    SHIFTL  R2, 2
    ADD     R2, R5
    LDI     R4, StSlotSeq * 4
    ADD     R4, R2
    LD32    R4, (R4)
    SEQ     R4, R14
    BRA.Z   R4, _sOther
    LD      R3, R13                     ; rx[6]: the bytes
    SHIFTR  R3, 8
    SHIFTR  R3, 8
    LDI     R4, StBlockBytes            ; The block's: StBlockBytes, or StLastBytes
    ST_GET  R2, StBlocks
    SUB     R2, 1
    SEQ     R2, R9
    FBRA.Z  R2, _sWant2
    ST_GET  R4, StLastBytes
_sWant2:
    SEQ     R4, R3
    BRA.Z   R4, _sOther
    ADD     R3, 3                       ; Its words
    SHIFTR  R3, 2
    LD      R4, R3
    SEQ     R4, R11
    BRA.Z   R4, _sOther

    ; Sent on: the header word, the length word (More, unless the last),
    ; then the words, 32 at a time: the first pass enters part way, so it
    ; does the 1 to 31 over a multiple of 32
    ST_GET  R11, StHead
    PUT_WAIT R11, R8, _sOn1
    ADD     R9, 1
    ST_GET  R2, StBlocks
    LD      R4, R9
    SLT     R4, R2
    SHIFTL  R4, 15
    SHIFTL  R4, 15
    SHIFTL  R4, 1
    OR      R4, R3
    PUT_WAIT R4, R8, _sOn2
    LD      R12, R3                     ; Where to enter: 32 - (words % 32)
    LD      R4, 0                       ; copies in (0 for none), 6 bytes each
    SUB     R4, R12
    LDI     R12, 31
    AND     R4, R12
    LD      R12, R4
    SHIFTL  R4, 1
    SHIFTL  R12, 2
    ADD     R4, R12
    LEA     R12, _sCopy
    ADD     R4, R12
    ADD     R3, 15                      ; Passes
    ADD     R3, 15
    ADD     R3, 1
    SHIFTR  R3, 5
    BRA.Z   R3, _sCopied
    JMP     R4, R0
_sCopy:
    COPY_WORD _sE1
    COPY_WORD _sE2
    COPY_WORD _sE3
    COPY_WORD _sE4
    COPY_WORD _sE5
    COPY_WORD _sE6
    COPY_WORD _sE7
    COPY_WORD _sE8
    COPY_WORD _sE9
    COPY_WORD _sE10
    COPY_WORD _sE11
    COPY_WORD _sE12
    COPY_WORD _sE13
    COPY_WORD _sE14
    COPY_WORD _sE15
    COPY_WORD _sE16
    COPY_WORD _sE17
    COPY_WORD _sE18
    COPY_WORD _sE19
    COPY_WORD _sE20
    COPY_WORD _sE21
    COPY_WORD _sE22
    COPY_WORD _sE23
    COPY_WORD _sE24
    COPY_WORD _sE25
    COPY_WORD _sE26
    COPY_WORD _sE27
    COPY_WORD _sE28
    COPY_WORD _sE29
    COPY_WORD _sE30
    COPY_WORD _sE31
    COPY_WORD _sE32
    SUB     R3, 1
    BRA.NZ  R3, _sCopy
_sCopied:
    LEA     R2, _kTicks                 ; Progress: the timeout starts again
    LD32    R2, (R2)
    ST_SET  StStart, R2
    ; The next block held already? (it came early)
    LD      R3, R9
    SLT     R3, R10
    BRA.Z   R3, _sFill
    LD      R3, R9
    AND     R3, 3
    SHIFTL  R3, 2
    ADD     R3, R5
    LDI     R13, StSlotGot * 4
    ADD     R13, R3
    LD32    R3, (R13)
    LDIS    R4, 0xFFFF
    SEQ     R3, R4
    BRA.NZ  R3, _sFill
    LD      R1, 3
    BRA     _sReturn

; Fewer than 7 words after the head: not a FILE_READ answer
_sShort:
    LD      R12, R11
    FBRA.Z  R12, _sShortRead
_sShortWord:
    FIFO.R  R3, R7
    ST32    (R2++), R3
    SUB     R12, 1
    BBRA.NZ R12, _sShortWord
_sShortRead:
    ST_SET  StLeft, R0
    ADD     R11, 1
    ST_SET  StRead, R11
    LD      R1, 2
    BRA     _sReturn
; Not the next block's answer: 8 words of it in rx, R11 more in the channel
_sOther:
    ST_SET  StLeft, R11
    LD      R2, 8
    ST_SET  StRead, R2
    LD      R1, 2
    BRA     _sReturn
_sTimeout:
    LD      R1, 1
    BRA     _sReturn
_sNews:
    LD      R1, 3
    BRA     _sReturn
_sDone:
    LD      R1, 0
_sReturn:
    ST_SET  StSendOn, R9
    ST_SET  StSendNext, R10
    POP32   R10
    POP32   R9
    POP32   R8
    POP32   R7
    POP32   R6
    POP32   R5
    POP32   R14
    RRET

; ---------------------------------------------------------------------------
; Words in bulk, for the driver (kernel.md 6.6, rule 1): a FIFO.R or LD32 and
; a post-increment store or a FIFO.TRYW a word. An open array arrives as its
; address and its length (the length isn't used).
; ---------------------------------------------------------------------------

; asm void HwFifoToMem(u32 from, u32 buf[], u32 words): `words` words from
; channel `from` into memory at buf
_HwFifoToMem:
    FBRA.Z  R4, _hwToMemDone
    LD      R3, R4
    AND     R3, 1
    FBRA.Z  R3, _hwToMemPairs
    FIFO.R  R3, R1
    ST32    (R2++), R3
    SUB     R4, 1
    FBRA.Z  R4, _hwToMemDone
_hwToMemPairs:
    FIFO.R  R3, R1
    ST32    (R2++), R3
    FIFO.R  R3, R1
    ST32    (R2++), R3
    SUB     R4, 2
    BBRA.NZ R4, _hwToMemPairs
_hwToMemDone:
    RRET

; asm void HwMemToFifo(u32 buf[], u32 to, u32 words): `words` words from
; memory at buf to channel `to`, waiting while it is full
_HwMemToFifo:
    LD      R13, R14
    FBRA.Z  R4, _hwFromMemDone
_hwFromMem:
    LD32    R2, (R1++)
_hwFromMemW:
    FIFO.TRYW R2, R3
    BBRA.Z  R14, _hwFromMemW
    SUB     R4, 1
    BBRA.NZ R4, _hwFromMem
_hwFromMemDone:
    JMP     R13, R0

; asm void HwCopyWords(u32 from[], u32 to[]) and HwCopyBytes(u8 from[], u8
; to[]): all of `from`, as words: word-aligned, an even number of words, at
; least two (meanwhile). R1 and R2 are from's address and length, R3 is to's.
_HwCopyBytes:
    SHIFTR  R2, 2
_HwCopyWords:
    SHIFTR  R2, 1
_hwCopyPair:
    LD32    R4, (R1++)
    ST32    (R3++), R4
    LD32    R4, (R1++)
    ST32    (R3++), R4
    SUB     R2, 1
    BBRA.NZ R2, _hwCopyPair
    RRET

; asm void HwDrop(u32 from, u32 words): reads and drops `words` words
_HwDrop:
    FBRA.Z  R2, _hwDropDone
_hwDropWord:
    FIFO.R  R3, R1
    SUB     R2, 1
    BBRA.NZ R2, _hwDropWord
_hwDropDone:
    RRET

; asm u32 HwEmpty(u32 channel): 1 when `channel` has nothing to read.
_HwEmpty:
    FIFO.STAT R1, R1
    AND     R1, 1
    RRET

; asm u32 HwStat(u32 channel): `channel`'s whole FIFO.STAT (bit 0 empty, bit 1
; full, the count in bits 15:8), for the boards' bring-up traces (BoardTrace).
_HwStat:
    FIFO.STAT R1, R1
    RRET

; asm u32 HwDebug(u32 n): bring-up counter n of a ParticleMan board design
; built with its counters (generate_particleman_panog2.dart --debug-counters;
; PM_PANO_TRACE=1): a store of n to 0xFFFFFF20 chooses it, and channel 3's
; FIFO.STAT gives it. Without them it gives 1 (the unused channel's status).
_HwDebug:
    LDIS    R2, 0xFF20                  ; 0xFFFFFF20 (LOAD32 would overwrite R14)
    ST32    (R2), R1
    LD      R3, R3                      ; time for the store to choose it
    LD      R3, R3
    LD      R3, R3
    LD      R3, R3
    LDI     R1, 3
    FIFO.STAT R1, R1
    RRET

; asm u32 HwTryPut(u32 channel, u32 value): one FIFO.TRYW of `value` to
; `channel`: 1 when the word went, 0 when the channel was full (BoardTrace).
_HwTryPut:
    LD      R13, R14                    ; FIFO.TRYW answers in R14
    FIFO.TRYW R2, R1
    LD      R1, R14
    JMP     R13, R0

; asm void HwSleep(): waits for an MBOX trap unless one is pending. With MBOX
; traps masked, WAIT ends at once when one is pending; EI then takes it. The
; caller checks what the handler recorded, with traps masked (HwMask), before
; it sleeps, so none is lost.
_HwSleep:
    WAIT
    EI
    RRET

; asm void HwReset(u32 core): resets the core (kill --force, 601): its bit to
; NI_RESET (624); it starts again from its boot image
_HwReset:
    LD      R2, 1
    SHIFTL  R2, R1
    LDIS    R3, NI_RESET
    ST32    (R3), R2
    RRET

; asm u32 HwComing(): the messages the I/O core has said are coming that
; nobody has started to read (datagramWaiting)
_HwComing:
    LEA     R2, _datagramWaiting
    LD32    R1, (R2)
    RRET

; asm void HwGotMessage(): a message's head has been read: one fewer coming
_HwGotMessage:
    LDI     R3, KNotifyTries
_hwGotTake:
    DI
    LEA     R2, _datagramWaiting
    LD32    R1, (R2)
    BRA.NZ  R1, _hwGotIt
    EI                                  ; Its notify comes now, if it is late
    SUB     R3, 1
    BRA.NZ  R3, _hwGotTake
    RRET
_hwGotIt:
    SUB     R1, 1
    ST32    (R2), R1
    EI
    RRET

; asm u32 HwNews(): 1 when a tick or a worker's notify came since the last
; HwMeanwhile: a wait for ThinServer then calls that before it sleeps
_HwNews:
    LEA     R1, _kNews
    LD32    R1, (R1)
    RRET

; asm void HwAgain(): the next wait calls HwMeanwhile again, with no news
_HwAgain:
    LD      R2, 1
    LEA     R1, _kNews
    ST32    (R1), R2
    RRET

; asm void HwMeanwhile(): from inside a wait for ThinServer: kernel.act's
; meanwhile, on the kernel's own stack. When a task's call waits, that stack
; is as the switch to the task left it (kernelSp), and free below.
_HwMeanwhile:
    PUSH32  R14
    PUSH32  R5
    LEA     R1, _kNews
    ST32    (R1), R0
    LD      R5, R15
    LOAD32  R1, _curTask
    LD32    R1, (R1)
    LDI     R2, 0xFF                    ; NoTask: on the kernel's stack already
    SEQ     R1, R2
    BRA.NZ  R1, _hwMeanwhileHere
    LOAD32  R1, _kernelSp
    LD32    R15, (R1)
_hwMeanwhileHere:
    RCALL   _meanwhile
    LD      R15, R5
    POP32   R5
    POP32   R14
    RRET

; asm void HwForgetComing(): no message is coming after all (nextPending)
_HwForgetComing:
    LEA     R2, _datagramWaiting
    ST32    (R2), R0
    RRET

; asm u32 HwTicks(): the I/O core's ticks so far (PmNotifyKindTick).
_HwSystemCores:                           ; CPUINFO COUNTS, bits 23:16
    CPUINFO R1, CPUINFO_COUNTS
    SHIFTR  R1, 8
    SHIFTR  R1, 8
    LDI     R2, CPUINFO_COUNTS_CORES_MASK
    AND     R1, R2
    RRET

_HwTicks:
    LEA     R1, _kTicks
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
; The ticks counted by _KNotify. It and _datagramWaiting are here, in the
; image, not in the kernel's BSS, so this file reaches them with LEA (the
; image may end past 0x10000, where LDI doesn't reach)
_kTicks:
    .word   0

; The messages the I/O core has said are coming (its notify comes before
; each message's words) whose head nobody has read yet: _KNotify adds one,
; HwGotMessage and HwStream take one off
_datagramWaiting:
    .word   0

; 1 when a tick or a worker's notify came since the kernel last served the
; other programs from inside a wait (_KNotify; HwMeanwhile)
_kNews:
    .word   0

; The dispatcher of the loaded driver HwDrv<call> goes to (HwDrvUse)
_kDrvNow:
    .word   0

.include "firmware/particleman/kernel/debugger_part.inc"
