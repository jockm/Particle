; ==============================================================================
; Particle Common Architectural Include File
; ==============================================================================
.ifndef _PARTICLE_COMMON_INC_
.define _PARTICLE_COMMON_INC_ 1

.define TRAP_TABLE_BASE     0x00000100
.define TRAP_STRIDE_BYTES   16

.define TRAP_RESET          0
.define TRAP_MBOX           1
.define TRAP_ALIGN          14
.define TRAP_ILLEGAL        15

; CPUINFO Rd, item: what the core is (Documentation/particle_spec.md, 4.10).
; Items 8-15 give 0.
.define CPUINFO_ID          0   ; "PART" (0x54524150: 'P' is the low byte)
.define CPUINFO_VERSION     1   ; ISA major in 31:16, implementation minor in 15:0
.define CPUINFO_CORE_ID     2   ; the core's number (Parcore: 0-3, conductor 7)
.define CPUINFO_TCM_BYTES   3   ; the core's local memory, in bytes
.define CPUINFO_CLOCK_KHZ   4   ; its clock in kHz: also the cycles in 1 ms
.define CPUINFO_COUNTS      5   ; FIFO channels in 7:0, log2 FIFO depth in 15:8,
                                ; the system's cores in 23:16 (0: not said)
.define CPUINFO_CAPS0       6   ; one bit per option (CPUINFO_HAS_*)
.define CPUINFO_CAPS1       7   ; reserved for more options: 0 today
; CAPS0's bits: 1 when the core has the option
.define CPUINFO_HAS_MUL         0x0001  ; MULL, MULH, SMULH, MULHSU
.define CPUINFO_HAS_DIV         0x0002  ; DIV, MOD, SDIV, SMOD
.define CPUINFO_HAS_PTR_MODES   0x0004  ; the loads' and stores' pointer modes
.define CPUINFO_HAS_SUBWORD     0x0008  ; LD8, ST8, LD16, ST16
.define CPUINFO_HAS_SHADOW      0x0010  ; the shadow registers (XCHG ...)
.define CPUINFO_HAS_LONG_BRANCH 0x0020  ; the 2-word branches and LEA
.define CPUINFO_HAS_IMM_BEXTR   0x0040  ; BEXTR/SBEXTR Rd, Rs, pos, len
.define CPUINFO_HAS_WAIT_HALT   0x0080  ; WAIT, HALT
.define CPUINFO_HAS_MBOX_TRAP   0x0100  ; takes MBOX traps
.define CPUINFO_HAS_LOAD_OVERLAP 0x0200 ; a load's next instruction can overlap
.define CPUINFO_HAS_WIDE_FETCH  0x0400  ; 2-word instructions leave no bubble
.define CPUINFO_HAS_XTRA        0x0800  ; 0xF0 XTRA 32-bit escape prefix
.define CPUINFO_HAS_FPU32       0x1000  ; full IEEE 754 FPU32 + F0-F15
.define CPUINFO_HAS_FPU32_FMA   0x2000  ; FMADD.S, FMSUB.S
.define CPUINFO_HAS_FPU32_FTZ   0x4000  ; reserved (0 for full IEEE 754)
.define CPUINFO_HAS_FPU64       0x8000  ; reserved for fam=001 FPU64
.define CPUINFO_HAS_VEC         0x10000 ; reserved for fam=010 Vector/SIMD
.define CPUINFO_HAS_MAT         0x20000 ; reserved for fam=011 Matrix
.define CPUINFO_HAS_INT64       0x40000 ; reserved for 64-bit integer ops
; The other items' values and fields
.define CPUINFO_ID_PART         0x54524150  ; CPUINFO_ID on every Particle core
.define CPUINFO_VERSION_MAJOR_SHIFT 16      ; VERSION: ISA major in 31:16
.define CPUINFO_VERSION_MINOR_MASK  0xFFFF  ; VERSION: implementation minor
.define CPUINFO_COUNTS_FIFOS_MASK   0x00FF  ; COUNTS: FIFO channels in 7:0
.define CPUINFO_COUNTS_DEPTH_SHIFT  8       ; COUNTS: log2 FIFO depth in 15:8
.define CPUINFO_COUNTS_DEPTH_MASK   0x00FF  ; (after the shift)
.define CPUINFO_COUNTS_CORES_SHIFT  16      ; COUNTS: the system's cores, up to the
.define CPUINFO_COUNTS_CORES_MASK   0x00FF  ; highest number, in 23:16 (after the shift)

; The network interface's registers, at 0xFFFF_FF00 and up. Load an address
; with LDIS, which sign-extends these 16 bits: LDIS R5, NI_MBOX_VALUE
;   NI_FLUSH        store a channel number: send a FLUSH on that channel
;   NI_MBOX_VALUE   load: the value of the last MBOX trap taken
;   NI_MBOX_SOURCE  load: the core that sent it
;   NI_CONFIG       store: send a CONFIG packet (Documentation/mbox_design.md)
;   NI_RESET        store, core 0 only: bit n resets core n, which starts again
;                   from its boot image (ParticleMan, PM-624)
.define NI_FLUSH            0xFF00
.define NI_MBOX_VALUE       0xFF04
.define NI_MBOX_SOURCE      0xFF08
.define NI_CONFIG           0xFF0C
.define NI_RESET            0xFF10

.macro LOAD16 reg, value
    LDI     %reg, %value
.endmacro

.macro LOAD16S reg, value
    LDIS    %reg, %value
.endmacro

.macro LOAD24 reg, value
    LDI     R14, ((%value) >> 8) & 0xFFFF
    PUSH8   R14, (%value) & 0xFF
    LD      %reg, R14
.endmacro

.macro LOAD_R14_32 value
    LDI     R14, ((%value) >> 16) & 0xFFFF
    PUSH8   R14, ((%value) >> 8) & 0xFF
    PUSH8   R14, (%value) & 0xFF
.endmacro

.macro LOAD32 reg, value
    LDI     R14, ((%value) >> 16) & 0xFFFF
    PUSH8   R14, ((%value) >> 8) & 0xFF
    PUSH8   R14, (%value) & 0xFF
    LD      %reg, R14
.endmacro

.macro LOAD_R14_16 value
    LDI     R14, %value
.endmacro

; --- Zero Page (0x0000..0x00FF) Single-Instruction Pointer Macros ---
; Loads an 8-bit Zero Page address into R14 (or reg) in 1 instruction (2 bytes).
; Note: When reg is R14, prefer `LD R14, zp_addr` directly.
.macro LDZP reg, zp_addr
    LD      R14, (%zp_addr) & 0xFF
    LD      %reg, R14
.endmacro

.macro LDZP32 reg, zp_addr
    LD      R14, (%zp_addr) & 0xFF
    LD32    %reg, (R14)
.endmacro

.macro STZP32 zp_addr, reg
    LD      R14, (%zp_addr) & 0xFF
    ST32    (R14), %reg
.endmacro

.macro START_PROGRAM
    LOAD32  R15, 0x00010000
    LDI     R14, _main
    JMP     R14, R0
.endmacro

.macro LJMP target
    LDI     R14, %target
    JMP     R14, R0
.endmacro

.macro RLCALL target
    LDI     R14, %target
    JMP     R14, R14
.endmacro

.macro RCALL target
.ifdef __NO_LONG_BRANCHES
    LDI     R14, %target
    JMP     R14, R14
.else
    RJUMP   %target, R14
.endif
.endmacro

.macro RRET
    JMP     R14, R0
.endmacro

.macro PUSH32 reg
    LD32    (--R15), %reg
.endmacro

.macro POP32 reg
    LD32    %reg, (R15++)
.endmacro

.macro FAST_ENTER_TRAP
    XCHGMOST
.endmacro

.macro FAST_EXIT_TRAP
    XCHGMOST
    JMP     R14, R0
.endmacro

; ------------------------------------------------------------------------------
; Extended Native ISA Opcodes (NEG, REV32, SEQ, SNE, SLE, SSLE)
; ------------------------------------------------------------------------------
; Note: NEG is now a native 1-cycle instruction (0x48).
; Legacy macro wrapper removed to ensure native instruction execution.

.endif
