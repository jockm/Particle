; =============================================================================
; File: firmware/particleman/stubos/factory_mac.inc
; Project: Particle RISC Architecture, ParticleMan
; Description: StubOS's factory MAC address (PM-697, PM-698). At reset, when
;              `mac` isn't set, StubOS looks for the board's factory data
;              block in the SPI flash, through core 0's SPI flash port
;              (PmChanCore0Flash), and if the factory MAC address is there,
;              sets `mac` to it (as 00:1c:02:70:43:66) and says so. `set
;              mac=...` overrides it. StubOS's Config and the kernel's give
;              the I/O core `mac` (not set: its built-in address).
;
;              Where the block may be is the board's: PmFlashFactoryA and
;              PmFlashFactoryB, given by the build (pasm -D, from PM_BOARD in
;              make/particleman.mk, as the board file has them); 0 or not
;              given: not tried. A block is 8-byte records, big-endian: a
;              16-bit type, a 16-bit register, a 32-bit value, up to type
;              0xFFFF. It is good only if its first record is the board ID
;              (type 0x1000, register 0). The MAC address: type 0x1000,
;              register 0x10 its first two bytes, 0x11 its last four
;              (Documentation/ParticleMan/boards.md, 3.4).
;
;              Without the port (psim without an spi_flash, a build without
;              it), channel 3 reads as unused (1): its bit 30 is clear, and
;              nothing is written to it.
; =============================================================================

.ifndef PmFlashFactoryA
.define PmFlashFactoryA 0
.endif
.ifndef PmFlashFactoryB
.define PmFlashFactoryB 0
.endif
.define FactoryType       0x1000
.define FactoryEnd        0xFFFF
.define FactoryRegMacHigh 0x10
.define FactoryRegMacLow  0x11
.define FactoryRecords    64      ; Read at most, in a block

; _FactoryMac: sets `mac` to the factory MAC address, if `mac` isn't set and
; the flash has one. Changes R1-R13.
_FactoryMac:
    PUSH32  R14
    LDI     R2, _wMac
    RCALL   _EnvGet
    BRA.NZ  R1, .fmDone                   ; Set: it wins
    LDI     R13, PmChanCore0Flash
    FIFO.STAT R1, R13
    SHIFTR  R1, 15
    SHIFTR  R1, 15
    AND     R1, 1                         ; Bit 30: the port is there
    BRA.Z   R1, .fmDone
    LOAD32  R8, PmFlashFactoryA            ; (Changes R14: kept on the stack)
    RCALL   .fmBlock
    BRA.NZ  R1, .fmFound
    LOAD32  R8, PmFlashFactoryB
    RCALL   .fmBlock
    BRA.Z   R1, .fmDone

    ; R5: its first two bytes (15:0), R6 its last four; R8 the block
.fmFound:
    LDI     R10, _macText
    LDI     R4, 58                        ; ':' after each byte but the last
    LD      R1, R5
    SHIFTR  R1, 8
    RCALL   .fmByte
    LD      R1, R5
    RCALL   .fmByte
    LD      R1, R6
    SHIFTR  R1, 12
    SHIFTR  R1, 12
    RCALL   .fmByte
    LD      R1, R6
    SHIFTR  R1, 8
    SHIFTR  R1, 8
    RCALL   .fmByte
    LD      R1, R6
    SHIFTR  R1, 8
    RCALL   .fmByte
    LD      R4, 0
    LD      R1, R6
    RCALL   .fmByte
    ; The block's address, for the message: 6 digits
    LDI     R10, _macAt
    LD      R1, R8
    SHIFTR  R1, 8
    SHIFTR  R1, 8
    RCALL   .fmByte
    LD      R1, R8
    SHIFTR  R1, 8
    RCALL   .fmByte
    LD      R1, R8
    RCALL   .fmByte
    LDI     R2, _wMac
    LD      R3, 3
    LDI     R5, _macText
    RCALL   _EnvSet
    BRA.Z   R1, .fmNoRoom
    LDI     R2, _sMacIs
    RCALL   _PutStr
    LDI     R2, _macText
    RCALL   _PutStr
    LDI     R2, _sMacFactory
    RCALL   _PutStr
    LDI     R2, _macAt
    RCALL   _PutStr
    LDI     R2, _sMacEnd
    RCALL   _PutStr
.fmDone:
    POP32   R14
    RRET
.fmNoRoom:
    LDI     R2, _sNoRoom
    RCALL   _PutStr
    POP32   R14
    RRET

; R1's bits 7:0 as two hex digits at (R10++), then R4 (':', or 0: a NUL,
; which R10 stays on). Changes R1-R3, R13.
.fmByte:
    LDI     R13, 15
    LD      R2, R1
    SHIFTR  R2, 4
    AND     R2, R13
    LDI     R3, _hexDigits
    ADD     R3, R2
    LD8     R2, (R3)
    ST8     (R10++), R2
    AND     R1, R13
    LDI     R3, _hexDigits
    ADD     R3, R1
    LD8     R2, (R3)
    ST8     (R10++), R2
    ST8     (R10), R4
    FBRA.Z  R4, .fbyDone
    ADD     R10, 1
.fbyDone:
    RRET

; The block at R8 (0: none): R1 = 1 when it is good and holds the MAC
; address, with R5 its first two bytes and R6 its last four; otherwise 0.
; Changes R1-R7, R9, R12, R13.
.fmBlock:
    PUSH32  R14
    BRA.Z   R8, .fbNo
    LD      R1, R8
    RCALL   _FlashHalf
    LDI     R13, FactoryType
    SEQ     R1, R13
    BRA.Z   R1, .fbNo
    LD      R1, R8
    ADD     R1, 2
    RCALL   _FlashHalf
    BRA.NZ  R1, .fbNo                     ; Register 0: the board ID
    LD      R9, R8                        ; The record
    LDI     R7, FactoryRecords
    LD      R4, 0                         ; Found: 1 the first two, 2 the last four
.fbRecord:
    LD      R1, R9
    RCALL   _FlashHalf                    ; Its type
    LD      R2, R1
    LDI     R13, FactoryEnd
    SEQ     R2, R13
    BRA.NZ  R2, .fbEnd
    LDI     R13, FactoryType
    SEQ     R1, R13
    BRA.Z   R1, .fbNext
    LD      R1, R9
    ADD     R1, 2
    RCALL   _FlashHalf                    ; Its register
    LD      R3, R1
    LD      R1, R9
    ADD     R1, 4
    RCALL   _FlashHalf                    ; Its value's bits 31:16
    LD      R2, R1
    LD      R1, R9
    ADD     R1, 6
    RCALL   _FlashHalf                    ; and 15:0
    LD      R13, R3
    LDI     R12, FactoryRegMacHigh
    SEQ     R13, R12
    BRA.Z   R13, .fbLow
    LD      R5, R1
    LDI     R13, 1
    OR      R4, R13
    BRA     .fbNext
.fbLow:
    LDI     R12, FactoryRegMacLow
    SEQ     R3, R12
    BRA.Z   R3, .fbNext
    SHIFTL  R2, 8
    SHIFTL  R2, 8
    OR      R2, R1
    LD      R6, R2
    LDI     R13, 2
    OR      R4, R13
.fbNext:
    ADD     R9, 8
    SUB     R7, 1
    BRA.NZ  R7, .fbRecord
.fbEnd:
    LDI     R13, 3
    SEQ     R4, R13
    BRA.Z   R4, .fbNo
    LD      R1, R5
    OR      R1, R6
    BRA.Z   R1, .fbNo                     ; All zeros: not an address
    LD      R1, 1
    POP32   R14
    RRET
.fbNo:
    LD      R1, 0
    POP32   R14
    RRET

; _FlashHalf: R1 = the two bytes at flash address R1, big-endian. Changes
; R13.
_FlashHalf:
    LDI     R13, PmChanCore0Flash
    FIFO.W  R1, R13
.fhWait:
    FIFO.STAT R1, R13
    BBRA.N  R1, .fhWait                   ; Bit 31: busy
    LDI     R13, 0xFFFF
    AND     R1, R13
    RRET

_wMac:        .asciz "mac"
_sMacIs:      .asciz "mac="
_sMacFactory: .asciz ", the factory address (flash 0x"
_sMacEnd:     .asciz ")\n"
_hexDigits:   .asciz "0123456789abcdef"
_macText:     .asciz "00:00:00:00:00:00"
_macAt:       .asciz "000000"
