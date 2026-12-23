; =============================================================================
; File: firmware/particleman/stubos/stubos.asm
; Project: Particle RISC Architecture, ParticleMan
; Description: StubOS, core 0's boot loader (Documentation/ParticleMan/
;              boot_and_memory.md, 4.2 and 4.3). At reset it prints its
;              banner and counts down about 2 seconds; a key stops the
;              countdown and gives the prompt, otherwise it boots `bootdev`.
;              Commands: help (or ?), set key=value, env [key], list and
;              boot [device].
;
;              Boot devices: `thinsrv`, PARTICLE.OS read from ThinServer
;              through the I/O core (thinsrv_client.inc), and `mem`, the
;              image already in memory at PmBootPoint (psim's --load, or a
;              debugger: PM-627). Booting checks for 'PART' at PmBootPoint
;              and jumps to PmBootPoint + 4.
;
;              Its variables are the OS's environment (PM-628): `key=value`
;              strings at PmStubOsEnvBase, each ending in a NUL, then an empty
;              one. They are this file's initialized data, so they hold their
;              values across a reset in hardware (StubOS stays resident, 600),
;              and an OS reads them where they are.
;
;              It lives in PmStubOsBase..PmBootPoint: code from 0x0200, the
;              stack below 0x1800, the receive buffer at 0x1800, the command
;              line at 0x1D80, and the variables at PmStubOsEnvBase. The
;              console is channel 0; the I/O core is PmChanCore0Io.
;
; Registers: R0 is zero; R15 the stack. Routines take arguments in R1-R6 and
; say what they change; a routine that calls another keeps R14 on the stack.
; =============================================================================

.include "lib/vectors.inc"
.include "lib/particleman/abi/abi.inc"

.define LineBytes   80        ; A command line, its NUL included
.define CountdownMs 2000      ; The autoboot countdown
.define KeyPollCycles 8       ; About the cycles of one turn of the poll loop

; The vectors: reset; the I/O core's notifications (PmVectorNotify) are
; taken and dropped, as StubOS polls its channel; any other trap is
; unexpected (lib/vectors.inc)
    RESET_SLOT _main
    TRAP_SLOT_UNEXPECTED 1
    TRAP_SLOT_BRANCH PmVectorNotify, _Notify
    TRAP_SLOT_UNEXPECTED 3
    TRAP_SLOT_UNEXPECTED 4
    TRAP_SLOT_UNEXPECTED 5
    TRAP_SLOT_UNEXPECTED 6
    TRAP_SLOT_UNEXPECTED 7
    TRAP_SLOT_UNEXPECTED 8
    TRAP_SLOT_UNEXPECTED 9
    TRAP_SLOT_UNEXPECTED 10
    TRAP_SLOT_UNEXPECTED 11
    TRAP_SLOT_UNEXPECTED 12
    TRAP_SLOT_UNEXPECTED 13
    TRAP_SLOT_UNEXPECTED 14
    TRAP_SLOT_UNEXPECTED 15
    UNEXPECTED_TRAP_ROUTINE

_Notify:
    RETI

; ---------------------------------------------------------------------------
; Reset
; ---------------------------------------------------------------------------
_main:
    LDI     R15, _rxBuf                   ; The stack: below the buffers

    ; Print the Banner
    LDI     R2, _sBanner0
    RCALL   _PutStr
    LDI     R2, _sBanner1
    RCALL   _PutStr
    LDI     R2, _sBanner2
    RCALL   _PutStr
    LDI     R2, _sBanner3
    RCALL   _PutStr
    LDI     R2, _sBanner4
    RCALL   _PutStr

    ; Announce the OS
    LDI     R2, _sBanner
    RCALL   _PutStr

    ; The factory MAC address, from the flash (PM-697, PM-698)
    RCALL   _FactoryMac

    ; The countdown: about CountdownMs ms of polling the console
    LDI     R2, _sCountdown
    RCALL   _PutStr
    CPUINFO R6, CPUINFO_CLOCK_KHZ         ; Cycles in a ms
    SHIFTR  R6, 3                         ; Polls in a ms (KeyPollCycles = 8)
    LDI     R5, CountdownMs
_countMs:
    LD      R7, R6
_countPoll:
    FIFO.STAT R1, R0
    AND     R1, 1                         ; 1: empty
    FBRA.Z  R1, _countKey
    SUB     R7, 1
    BBRA.NZ R7, _countPoll
    SUB     R5, 1
    BBRA.NZ R5, _countMs
    ; No key: boot bootdev; if that fails, the prompt
    LD      R2, 0                         ; No device named
    RCALL   _Boot
    LD      R5, 0
    JUMP    _promptClear

_countKey:
    FIFO.R  R5, R0                        ; The key: Enter is dropped, any
    LD      R1, R5                        ; other is the first of the line
    LDI     R13, 13
    SEQ     R1, R13
    FBRA.NZ R1, _countEnter
    LD      R1, R5
    LDI     R13, 10
    SEQ     R1, R13
    FBRA.Z  R1, _countDone
_countEnter:
    LD      R5, 0
_countDone:
    LD      R1, 10
    FIFO.W  R1, R0
    BRA     _prompt                       ; With the key in R5

; ---------------------------------------------------------------------------
; The prompt. R5: a key already typed (0: none)
; ---------------------------------------------------------------------------
_promptClear:
    LD      R5, 0                         ; No key typed yet
_prompt:
    LDI     R2, _sPrompt
    RCALL   _PutStr
    RCALL   _ReadLine
    LD      R5, 0
    LDI     R2, _lineBuf
    RCALL   _SkipSpaces
    LD8     R1, (R2)
    BRA.Z   R1, _promptClear                   ; An empty line

    LDI     R3, _wHelp
    RCALL   _MatchWord
    JUMP.NZ R1, _cmdHelp
    LDI     R3, _wQuestion
    RCALL   _MatchWord
    JUMP.NZ R1, _cmdHelp
    LDI     R3, _wSet
    RCALL   _MatchWord
    JUMP.NZ R1, _cmdSet
    LDI     R3, _wEnv
    RCALL   _MatchWord
    JUMP.NZ R1, _cmdEnv
    LDI     R3, _wList
    RCALL   _MatchWord
    JUMP.NZ R1, _cmdList
    LDI     R3, _wBoot
    RCALL   _MatchWord
    JUMP.NZ R1, _cmdBoot
    LDI     R2, _sUnknown
    RCALL   _PutStr
    LDI     R2, _lineBuf
    RCALL   _PutStr
    LDI     R2, _sTryHelp
    RCALL   _PutStr
    JUMP    _promptClear

_cmdHelp:
    LDI     R2, _sHelp
    RCALL   _PutLines
    JUMP    _promptClear

_cmdList:
    LDI     R2, _sList
    RCALL   _PutLines
    RCALL   _ListServers
    JUMP    _promptClear

; boot [device]
_cmdBoot:
    RCALL   _SkipSpaces
    LD8     R1, (R2)
    JUMP.NZ R1, _cmdBootNamed
    LD      R2, 0                         ; None: bootdev
_cmdBootNamed:
    RCALL   _Boot                         ; Returns only if it can't boot
    JUMP    _promptClear

; set key=value: an empty value removes the variable
_cmdSet:
    RCALL   _SkipSpaces
    LD      R3, R2                        ; The key
_setKey:
    LD8     R1, (R2)
    JUMP.Z  R1, _setUsage
    LD      R4, R1
    LDI     R13, 61                ; '='
    SEQ     R4, R13
    FBRA.NZ R4, _setEq
    LD      R4, R1
    LDI     R13, 32
    SEQ     R4, R13
    JUMP.NZ R4, _setUsage                 ; A space in the key
    ADD     R2, 1
    BBRA    _setKey
_setEq:
    LD      R4, R2
    SUB     R4, R3                        ; The key's length
    JUMP.Z  R4, _setUsage
    ADD     R2, 1                         ; The value
    LD      R5, R2
    LD      R2, R3
    LD      R3, R4
    RCALL   _EnvSet
    JUMP.Z  R1, _setNoRoom
    JUMP    _promptClear
_setUsage:
    LDI     R2, _sSetUsage
    RCALL   _PutStr
    JUMP    _promptClear
_setNoRoom:
    LDI     R2, _sNoRoom
    RCALL   _PutStr
    JUMP    _promptClear

; env [key]
_cmdEnv:
    RCALL   _SkipSpaces
    LD8     R1, (R2)
    JUMP.Z  R1, _envAll
    LD      R3, R2                        ; The key: up to a space or the end
_envKeyLen:
    LD8     R1, (R2)
    FBRA.Z  R1, _envKeyEnd
    LDI     R13, 32
    SEQ     R1, R13
    FBRA.NZ R1, _envKeyEnd
    ADD     R2, 1
    BBRA    _envKeyLen
_envKeyEnd:
    LD      R8, R2                        ; The key's end
    LD      R4, R2
    SUB     R4, R3
    PUSH32  R3
    LD      R2, R3
    LD      R3, R4
    RCALL   _EnvFind
    POP32   R3
    JUMP.Z  R1, _envNotSet
    LD      R2, R1
    RCALL   _PutStr
    LD      R1, 10
    FIFO.W  R1, R0
    JUMP    _promptClear
_envNotSet:
    ST8     (R8), R0                      ; The key alone, then the message
    LD      R2, R3
    RCALL   _PutStr
    LDI     R2, _sNotSet
    RCALL   _PutStr
    JUMP    _promptClear
_envAll:
    LDI     R2, PmStubOsEnvBase
_envEach:
    LD8     R1, (R2)
    JUMP.Z  R1, _promptClear
    RCALL   _PutStr                       ; Leaves R2 past the NUL
    LD      R1, 10
    FIFO.W  R1, R0
    BBRA    _envEach

; ---------------------------------------------------------------------------
; _Boot: boots from the device named at R2 (a word, ended by a space or a
; NUL), or from bootdev when R2 is 0. Returns, having said why, only when it
; can't. Changes R1-R4, R6, R13.
; ---------------------------------------------------------------------------
_Boot:
    PUSH32  R14
    FBRA.NZ R2, .bootNamed
    LDI     R2, _wBootdev
    LD      R3, 7
    RCALL   _EnvFind
    BRA.Z   R1, .bootNoDev
    LD      R2, R1
    ADD     R2, 8                         ; Past "bootdev="
.bootNamed:
    LDI     R3, _wMem
    RCALL   _MatchWord
    BRA.NZ  R1, .bootMem
    LDI     R3, _wThinsrv
    RCALL   _MatchWord
    BRA.NZ  R1, .bootThinsrv
    LD      R3, R2                        ; Unknown: say which
    LDI     R2, _sBadDev
    RCALL   _PutStr
    LD      R2, R3
    RCALL   _PutWord
    LDI     R2, _sTryList
    RCALL   _PutStr
    JUMP    .bootFailed
.bootNoDev:
    LDI     R2, _sNoBootdev
    RCALL   _PutStr
    JUMP    .bootFailed
.bootThinsrv:
    RCALL   _BootThinsrv
    BRA.Z   R1, .bootFailed
    LDI     R2, _sBootThinsrv
    RCALL   _PutStr
    BRA     .bootImage

.bootMem:
    LDI     R2, _sBootMem
    RCALL   _PutStr
    ; Fall into _BootImage

; The image is at PmBootPoint: 'PART', then jump to PmBootPoint + 4
.bootImage:
    LDI     R3, PmBootPoint
    LD32    R1, (R3)
    LOAD32  R4, PmImageMagic
    BNE     R1, R4, .bootNotOs
    ADD     R3, 4
    JMP     R3, R0                        ; Gone: the OS owns core 0 now
.bootNotOs:
    LDI     R2, _sNotOs
    RCALL   _PutStr
.bootFailed:
    POP32   R14
    RRET

; ---------------------------------------------------------------------------
; The console
; ---------------------------------------------------------------------------

; _PutStr: prints the string at R2; leaves R2 past its NUL. Changes R1.
_PutStr:
    LD8     R1, (R2++)
    FBRA.Z  R1, _putStrDone
    FIFO.W  R1, R0
    BBRA    _PutStr
_putStrDone:
    RRET

; _PutLines: prints the strings at R2 up to an empty one. Changes R1, R2.
_PutLines:
    LD8     R1, (R2++)
    FBRA.Z  R1, _putLinesDone
    FIFO.W  R1, R0
    BBRA    _PutLines
_putLinesDone:
    LD8     R1, (R2)                      ; Another string, or the empty one
    BBRA.NZ R1, _PutLines
    RRET

; _PutWord: prints the word at R2, up to a space or a NUL. Changes R1, R2,
; R4.
_PutWord:
    LD8     R1, (R2)
    FBRA.Z  R1, _putWordDone
    LD      R4, R1
    LDI     R13, 32
    SEQ     R4, R13
    FBRA.NZ R4, _putWordDone
    FIFO.W  R1, R0
    ADD     R2, 1
    BBRA    _PutWord
_putWordDone:
    RRET

; _ReadLine: reads a line into _lineBuf, echoing it, until Enter (CR or LF).
; Backspace and DEL rub out; other control keys are dropped, and so is a key
; past the line's room. R5: a key already typed, 0 for none. Changes R1-R5.
_ReadLine:
    LDI     R3, _lineBuf
    LD      R4, 0                         ; Characters in the line
_rlNext:
    LD      R1, R5
    LD      R5, 0
    FBRA.NZ R1, _rlHave
    FIFO.R  R1, R0
_rlHave:
    LD      R2, R1
    LDI     R13, 13
    SEQ     R2, R13
    BRA.NZ  R2, _rlEnd
    LD      R2, R1
    LDI     R13, 10
    SEQ     R2, R13
    BRA.NZ  R2, _rlEnd
    LD      R2, R1
    LDI     R13, 8
    SEQ     R2, R13
    BRA.NZ  R2, _rlRubOut
    LD      R2, R1
    LDI     R13, 127
    SEQ     R2, R13
    BRA.NZ  R2, _rlRubOut
    LD      R2, R1
    LDI     R13, 32
    SLT     R2, R13
    BRA.NZ  R2, _rlNext                   ; Another control key
    LD      R2, R4
    LDI     R13, LineBytes - 1
    SLT     R2, R13
    BRA.Z   R2, _rlNext                   ; No room
    ST8     (R3++), R1
    ADD     R4, 1
    FIFO.W  R1, R0
    BBRA    _rlNext
_rlRubOut:
    BRA.Z   R4, _rlNext
    SUB     R3, 1
    SUB     R4, 1
    LD      R1, 8
    FIFO.W  R1, R0
    LDI     R1, 32
    FIFO.W  R1, R0
    LD      R1, 8
    FIFO.W  R1, R0
    BBRA    _rlNext
_rlEnd:
    ST8     (R3), R0
    LD      R1, 10
    FIFO.W  R1, R0
    RRET

; ---------------------------------------------------------------------------
; Words and strings
; ---------------------------------------------------------------------------

; _SkipSpaces: moves R2 past spaces. Changes R1.
_SkipSpaces:
    LD8     R1, (R2)
    LDI     R13, 32
    SEQ     R1, R13
    FBRA.Z  R1, _skipDone
    ADD     R2, 1
    BBRA    _SkipSpaces
_skipDone:
    RRET

; _MatchWord: R1 = 1 when the text at R2 is the word at R3 (a NUL-ended
; string), followed by a space or a NUL; then R2 is moved past it. Otherwise
; R1 = 0 and R2 is unchanged. Changes R1, R3, R4, R6.
_MatchWord:
    LD      R6, R2
_mwNext:
    LD8     R4, (R3++)
    FBRA.Z  R4, _mwEndOfWord
    LD8     R1, (R6++)
    SEQ     R1, R4
    BBRA.NZ R1, _mwNext
    RRET                                  ; R1 = 0: different
_mwEndOfWord:
    LD8     R1, (R6)
    FBRA.Z  R1, _mwYes
    LDI     R13, 32
    SEQ     R1, R13
    FBRA.Z  R1, _mwNo
_mwYes:
    LD      R2, R6
    LD      R1, 1
    RRET
_mwNo:
    LD      R1, 0
    RRET

; _StrLen: R1 = the length of the string at R6. Changes R6, R13.
_StrLen:
    LD      R1, 0
_slNext:
    LD8     R13, (R6++)
    FBRA.Z  R13, _slDone
    ADD     R1, 1
    BBRA    _slNext
_slDone:
    RRET

; ---------------------------------------------------------------------------
; The variables
; ---------------------------------------------------------------------------

; _EnvFind: R1 = the variable whose key is the R3 bytes at R2 (the address of
; its "key=value"), or 0. Changes R1, R4, R6, R7.
_EnvFind:
    LDI     R1, PmStubOsEnvBase
_efEntry:
    LD8     R4, (R1)
    BRA.Z   R4, _efNone
    LD      R6, 0                         ; Bytes of the key compared
_efByte:
    LD      R7, R6
    SEQ     R7, R3
    FBRA.NZ R7, _efKeyEnd
    LD      R7, R1
    ADD     R7, R6
    LD8     R4, (R7)
    LD      R7, R2
    ADD     R7, R6
    LD8     R7, (R7)
    SEQ     R4, R7
    FBRA.Z  R4, _efSkip
    ADD     R6, 1
    BBRA    _efByte
_efKeyEnd:
    LD      R7, R1
    ADD     R7, R6
    LD8     R4, (R7)
    LDI     R13, 61                ; '=' right after the key
    SEQ     R4, R13
    FBRA.Z  R4, _efSkip
    RRET
_efSkip:
    LD8     R4, (R1++)                    ; To the next entry
    BBRA.NZ R4, _efSkip
    BBRA    _efEntry
_efNone:
    LD      R1, 0
    RRET

; _EnvEnd: R1 = the address of the closing NUL. Changes R13.
_EnvEnd:
    LDI     R1, PmStubOsEnvBase
_eeEntry:
    LD8     R13, (R1)
    FBRA.Z  R13, _eeDone
_eeSkip:
    LD8     R13, (R1++)
    BBRA.NZ R13, _eeSkip
    BBRA    _eeEntry
_eeDone:
    RRET

; _EnvRemove: removes the variable whose key is the R3 bytes at R2, if it is
; set, moving the ones after it down. Changes R1, R4, R6-R9, R13.
_EnvRemove:
    PUSH32  R14
    RCALL   _EnvFind
    FBRA.Z  R1, .erDone
    LD      R8, R1                        ; Where the entry is
    LD      R9, R1
.erSkip:
    LD8     R4, (R9++)                    ; R9: past its NUL
    BBRA.NZ R4, .erSkip
    RCALL   _EnvEnd                       ; R1: the closing NUL
.erMove:
    LD8     R4, (R9++)
    ST8     (R8++), R4
    LD      R6, R9
    SUB     R6, 1
    SLE     R6, R1
    BBRA.NZ R6, .erMove                   ; Up to the closing NUL, included
.erDone:
    POP32   R14
    RRET

; _EnvSet: sets the variable whose key is the R3 bytes at R2 to the string
; at R5, or removes it when that is empty. R1 = 1, or 0 when there is no room
; (it is then not set). Changes R1-R9, R13.
_EnvSet:
    PUSH32  R14
    PUSH32  R2
    PUSH32  R3
    PUSH32  R5
    RCALL   _EnvRemove
    POP32   R5
    POP32   R3
    POP32   R2
    LD8     R1, (R5)
    BRA.Z   R1, .esDone                   ; No value: removed
    ; Room for key=value and its NUL, and the closing NUL?
    LD      R6, R5
    RCALL   _StrLen                       ; R1 = the value's length
    LD      R7, R1
    ADD     R7, R3
    ADD     R7, 2                         ; '=' and the NUL
    RCALL   _EnvEnd                       ; R1 = the closing NUL
    LD      R8, R1
    ADD     R1, R7                        ; Where the closing NUL goes
    LDI     R9, PmStubOsEnvBase + PmStubOsEnvBytes - 1
    SLE     R1, R9
    BRA.Z   R1, .esNoRoom
.esKey:
    LD8     R1, (R2++)
    ST8     (R8++), R1
    SUB     R3, 1
    BBRA.NZ R3, .esKey
    LDI     R1, 61                        ; '='
    ST8     (R8++), R1
.esValue:
    LD8     R1, (R5++)
    ST8     (R8++), R1
    BBRA.NZ R1, .esValue
    ST8     (R8), R0
.esDone:
    LD      R1, 1
    POP32   R14
    RRET
.esNoRoom:
    LD      R1, 0
    POP32   R14
    RRET

; _EnvGet: R1 = the value of the variable named by the string at R2, or 0
; when it isn't set. Changes R1-R7, R13.
_EnvGet:
    PUSH32  R14
    LD      R6, R2
    RCALL   _StrLen
    LD      R3, R1
    RCALL   _EnvFind
    FBRA.Z  R1, .egDone
    ADD     R1, R3
    ADD     R1, 1                         ; Past "key="
.egDone:
    POP32   R14
    RRET

.include "firmware/particleman/stubos/thinsrv_client.inc"
.include "firmware/particleman/stubos/factory_mac.inc"

; ---------------------------------------------------------------------------
; Text
; ---------------------------------------------------------------------------
_sBanner0:     .asciz "\n\n"
_sBanner1:     .asciz "   ______       __   ____  ____\n"
_sBanner2:     .asciz "  / __/ /___ __/ /  / __ \\/ __/\n"
_sBanner3:     .asciz " _\\ \\/ __/ // / _ \\/ /_/ /\\ \\  \n"
_sBanner4:     .asciz "/___/\\__/\\_,_/_.__/\\____/___/  \n"
                               
_sBanner:     .asciz "\nStubOS for ParticleMan v0.1\n"

_sCountdown:  .asciz "Press Enter for the prompt, or bootdev boots in 2 s\n"
_sPrompt:     .asciz "stubos> "
_sUnknown:    .asciz "unknown command: "
_sTryHelp:    .asciz " (try help)\n"
; Lines for _PutLines: strings, then an empty one
_sHelp:       .asciz "help, ?          this help\n"
              .asciz "set key=value    set a variable (an empty value removes it)\n"
              .asciz "env [key]        show a variable, or all of them\n"
              .asciz "list             the boot devices\n"
              .asciz "boot [device]    boot from the device, or from bootdev\n"
              .byte  0
_sList:       .asciz "thinsrv  ThinServer at ip (found by a broadcast if not set) and port\n"
              .asciz "mem      PARTICLE.OS already in memory at 0x2000\n"
              .byte  0
_sSetUsage:   .asciz "usage: set key=value\n"
_sNoRoom:     .asciz "set: no room for more variables\n"
_sNotSet:     .asciz ": not set\n"
_sBadDev:     .asciz "boot: no device "
_sTryList:    .asciz " (try list)\n"
_sNoBootdev:  .asciz "boot: bootdev is not set, so name a device\n"
_sBootThinsrv: .asciz "Booting PARTICLE.OS from thinsrv\n"
_sBootMem:    .asciz "Booting PARTICLE.OS from mem\n"
_sNotOs:      .asciz "boot: no PARTICLE.OS at 0x2000 (it doesn't start with PART)\n"
_wHelp:       .asciz "help"
_wQuestion:   .asciz "?"
_wSet:        .asciz "set"
_wEnv:        .asciz "env"
_wList:       .asciz "list"
_wBoot:       .asciz "boot"
_wBootdev:    .asciz "bootdev"
_wMem:        .asciz "mem"
_wThinsrv:    .asciz "thinsrv"

; The receive buffer (RxWords words); the stack is below it
.org 0x1800
_rxBuf:
    .byte   0
; The servers `list` has shown
.org PmStubOsEnvBase - 128 - ShownServers * 4
_shown:
    .byte   0
; The command line, just below the variables
.org PmStubOsEnvBase - 128
_lineBuf:
    .byte   0

; ---------------------------------------------------------------------------
; The variables, with their starting values (boot_and_memory.md, 4.2)
; ---------------------------------------------------------------------------
.org PmStubOsEnvBase
_env:
.ifdef StubOsBootdevMem
    .asciz  "bootdev=mem"                 ; Built so (pasm -D), for the autoboot test
.else
    .asciz  "bootdev=thinsrv"
.endif
    .asciz  "port=9000"
    .byte   0
.org PmBootPoint - 1
    .byte   0                             ; The image fills StubOS's 8 KiB
