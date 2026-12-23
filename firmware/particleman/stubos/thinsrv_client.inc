; =============================================================================
; File: firmware/particleman/stubos/thinsrv_client.inc
; Project: Particle RISC Architecture, ParticleMan
; Description: StubOS's ThinServer client (boot_and_memory.md, 4.3; the
;              protocol is ThinServer's docs/ARCHITECTURE_AND_PROTOCOL.md):
;              it reads PARTICLE.OS into PmBootPoint through the I/O core.
;
;              1. A Config to the I/O core, from myip, netmask and gateway,
;                 and the wait for the board's address: without myip, the I/O
;                 core gets one by DHCP (PM-734, PM-735).
;              2. SERVER_HELLO: to ip if it is set, otherwise a broadcast,
;                 and then ip is set to the server that answered (PM-629).
;              3. SESSION_OPEN, FILE_OPEN of PARTICLE.OS, then FILE_READs of
;                 ReadBytes each, ReadsInFlight at a time (kernel.md, 6.6),
;                 then FILE_CLOSE and SESSION_CLOSE.
;              A request gets no answer: it is sent again, up to Tries times.
;              `list` shows every ThinServer that answers a broadcast (PM-733).
;
; Messages to and from the I/O core are in the PmNet format (contracts.md,
; The I/O core): a header word, the remote address, the ports, then the
; datagram in words. A ThinServer datagram starts with 3 words: version and
; msg_type in the low half and flags in the high half; session_id and seq;
; payload_len and status. Its payload follows, so a FILE_READ_RESP's data
; starts on a word.
;
; Included by stubos.asm, which provides _PutStr, _EnvGet, _EnvSet and
; _lineBuf.
; =============================================================================

.define TsProtoVer        1
.define TsHello           0x01
.define TsHelloResp       0x02
.define TsSessionOpen     0x10
.define TsSessionOpenResp 0x11
.define TsSessionClose    0x12
.define TsAck             0x15
.define TsError           0x16
.define TsFileOpen        0x40
.define TsFileOpenResp    0x41
.define TsFileClose       0x42
.define TsFileRead        0x45
.define TsFileReadResp    0x46
.define TsOpenRead        1
.define TsIsReply         2       ; In the flags: an answer, not a message of
                                  ; the server's own
.define TsErrNotFound     11

.define TsSession     1       ; StubOS's ThinServer session
.define ReadBytes     1008    ; Bytes a FILE_READ asks for: ThinServer's most
.define ReadsInFlight 4       ; FILE_READs sent before the first answer
.define TimeoutMs     500     ; How long an answer may take
.define Tries         6       ; Sends of a request before giving up
.define AddressPolls  500     ; Waits of AddressPollMs for the board's address:
.define AddressPollMs 20      ; 10 seconds
.define ListMs        1000    ; `list` ends when no server answers for so long
.define NameBytes     48      ; The most of a server's name it shows
.define ShownServers  8       ; The servers it remembers having shown
.define SlotBytes     16      ; A read in flight: busy, offset, bytes, seq
.define RxWords       272     ; The longest message kept: 1,088 bytes
.define OsRoomMargin  0x1000  ; Kept free above PARTICLE.OS for its stack

; ---------------------------------------------------------------------------
; _BootThinsrv: reads PARTICLE.OS from ThinServer into PmBootPoint. R1 = 1
; when it is there, 0 when not (having said why). Changes R1-R13.
; ---------------------------------------------------------------------------
_BootThinsrv:
    PUSH32  R14
    RCALL   _NetStart
    BRA.Z   R1, .tsFail

    ; 2. The server: ip, or a broadcast
    LDI     R13, _found
    ST32    (R13), R0
    LDI     R2, _wIp
    RCALL   _EnvGet
    BRA.Z   R1, .tsHello
    LD      R2, R1
    RCALL   _ParseIp
    BRA.Z   R3, .tsBadIp
    LDI     R13, _srvIp
    ST32    (R13), R1
    LDI     R13, _found
    LDI     R1, 1
    ST32    (R13), R1
.tsHello:
    LDI     R1, TsHello
    LDI     R2, 0                         ; Sessionless
    LDI     R3, 0                         ; No payload
    RCALL   _Transact
    BRA.Z   R1, .tsFail
    LDI     R1, TsHelloResp
    RCALL   _ReplyIs
    BRA.Z   R1, .tsFail
    LDI     R13, _rxBuf + 24              ; proto_ver
    LD16    R1, (R13)
    SUB     R1, TsProtoVer
    BRA.NZ  R1, .tsBadVersion
    ; Found by broadcast: ip is the server that answered
    LDI     R13, _found
    LD32    R1, (R13)
    BRA.NZ  R1, .tsSession
    LDI     R13, _rxBuf + 4               ; The reply's source address
    LD32    R1, (R13)
    LDI     R13, _srvIp
    ST32    (R13), R1
    LDI     R10, _numText                 ; "a.b.c.d" into _numText
    RCALL   _PutIp
    ST8     (R10), R0
    LDI     R2, _wIp
    LDI     R3, 2
    LDI     R5, _numText
    RCALL   _EnvSet
    LDI     R2, _sFound
    RCALL   _PutStr
    LDI     R2, _numText
    RCALL   _PutStr
    LDI     R1, 58                        ; ':'
    FIFO.W  R1, R0
    LDI     R13, _srvPort
    LD32    R1, (R13)
    LDI     R10, 0
    RCALL   _PutDec
    LDI     R1, 10
    FIFO.W  R1, R0

    ; 3. The session, a new sequence space from 1
.tsSession:
    LDI     R13, _seq
    LDI     R1, 1
    ST32    (R13), R1
    LDI     R13, _txPay                   ; flags 0, width 0; height 0,
    ST32    (R13++), R0                   ; title_len 6; "StubOS"
    LDI     R1, 6
    SHIFTL  R1, 8
    SHIFTL  R1, 8
    ST32    (R13++), R1
    LDI     R2, _sTitle
    LD32    R1, (R2++)
    ST32    (R13++), R1
    LD32    R1, (R2)
    ST32    (R13), R1
    LDI     R1, TsSessionOpen
    LDI     R2, TsSession
    LDI     R3, 14
    RCALL   _Transact
    BRA.Z   R1, .tsFail
    LDI     R1, TsSessionOpenResp
    RCALL   _ReplyIs
    BRA.Z   R1, .tsFail

    ; FILE_OPEN PARTICLE.OS, for reading
    LDI     R13, _txPay
    LDI     R1, 11                        ; open_flags; path_len
    SHIFTL  R1, 8
    SHIFTL  R1, 8
    OR      R1, TsOpenRead
    ST32    (R13++), R1
    LDI     R2, _sOsName
    LDI     R3, 3
.tsName:
    LD32    R1, (R2++)
    ST32    (R13++), R1
    SUB     R3, 1
    BBRA.NZ R3, .tsName
    LDI     R1, TsFileOpen
    LDI     R2, TsSession
    LDI     R3, 16
    RCALL   _Transact
    BRA.Z   R1, .tsClose
    LDI     R1, TsFileOpenResp
    RCALL   _ReplyIs
    BRA.Z   R1, .tsClose
    LDI     R13, _rxBuf + 24
    LD16    R1, (R13)                     ; handle
    LDI     R12, _fHandle
    ST32    (R12), R1
    ADD     R13, 4
    LD32    R1, (R13)                     ; size
    LDI     R12, _fSize
    ST32    (R12), R1
    BRA.Z   R1, .tsEmpty
    ; Room for it, below the top of memory and its stack?
    CPUINFO R2, CPUINFO_TCM_BYTES
    LDI     R13, PmBootPoint + OsRoomMargin
    SUB     R2, R13
    SLE     R1, R2
    BRA.Z   R1, .tsTooBig

    RCALL   _ReadFile
    PUSH32  R1                            ; 1: read whole (_Transact changes R11)

    ; FILE_CLOSE, then SESSION_CLOSE: their answers don't matter
    LDI     R13, _txPay
    LDI     R12, _fHandle
    LD32    R1, (R12)
    ST32    (R13), R1
    LDI     R1, TsFileClose
    LDI     R2, TsSession
    LDI     R3, 2
    RCALL   _Transact
    LDI     R1, TsSessionClose
    LDI     R2, TsSession
    LDI     R3, 0
    RCALL   _Transact
    POP32   R1
    POP32   R14
    RRET

.tsEmpty:
    LDI     R2, _sEmpty
    RCALL   _PutStr
    BRA     .tsClose
.tsTooBig:
    LDI     R2, _sTooBig
    RCALL   _PutStr
.tsClose:
    LDI     R1, TsSessionClose
    LDI     R2, TsSession
    LDI     R3, 0
    RCALL   _Transact
    BRA     .tsFail
.tsBadIp:
    LDI     R2, _sBadIp
    RCALL   _PutStr
    BRA     .tsFail
.tsBadVersion:
    LDI     R2, _sBadVersion
    RCALL   _PutStr
.tsFail:
    LDI     R1, 0
    POP32   R14
    RRET

; ---------------------------------------------------------------------------
; _NetStart: the server's port into _srvPort, a broadcast into _srvIp, and
; the board on the network with an address (_ConfigIo). R1 = 1, or 0 (having
; said why). Changes R1-R13.
; ---------------------------------------------------------------------------
_NetStart:
    PUSH32  R14
    LDI     R2, _wPort
    RCALL   _EnvGet
    BRA.Z   R1, .nsBadPort
    LD      R2, R1
    RCALL   _ParseDec
    BRA.Z   R3, .nsBadPort
    LD8     R4, (R2)
    BRA.NZ  R4, .nsBadPort                ; Not all digits
    LDI     R13, _srvPort
    ST32    (R13), R1
    LDI     R1, 0
    NOT     R1                            ; 255.255.255.255
    LDI     R13, _srvIp
    ST32    (R13), R1
    RCALL   _ConfigIo
    POP32   R14
    RRET
.nsBadPort:
    LDI     R2, _sBadPort
    RCALL   _PutStr
    LDI     R1, 0
    POP32   R14
    RRET

; ---------------------------------------------------------------------------
; _ListServers: shows the address and the name of every ThinServer that
; answers a broadcast SERVER_HELLO (PM-733), once: one that is on the network
; twice (by cable and Wi-Fi) gets the broadcast twice. Changes R1-R13.
; ---------------------------------------------------------------------------
_ListServers:
    PUSH32  R14
    RCALL   _NetStart
    BRA.Z   R1, .lsDone
    LDI     R1, TsHello
    LDI     R2, 0
    LDI     R3, 0
    LDI     R4, 0
    RCALL   _Send
    LDI     R11, 0                        ; Servers shown
.lsNext:
    LDI     R1, ListMs
    RCALL   _Recv
    BRA.Z   R1, .lsEnd
    LDI     R13, _rxBuf + 13              ; msg_type
    LD8     R1, (R13)
    SUB     R1, TsHelloResp
    BBRA.NZ R1, .lsNext
    LDI     R13, _rxBuf + 4               ; Shown already?
    LD32    R1, (R13)
    LDI     R2, _shown
    LD      R3, R11
.lsSeen:
    FBRA.Z  R3, .lsNew
    LD32    R4, (R2)
    XOR     R4, R1
    BRA.Z   R4, .lsNext
    ADD     R2, 4
    SUB     R3, 1
    BBRA    .lsSeen
.lsNew:
    LDI     R4, ShownServers
    LD      R3, R11
    SLT     R3, R4
    FBRA.Z  R3, .lsShow
    ST32    (R2), R1
    ADD     R11, 1
.lsShow:
    LDI     R2, _sIndent
    RCALL   _PutStr
    LDI     R13, _rxBuf + 4
    LD32    R1, (R13)
    LDI     R10, 0
    RCALL   _PutIp
    LDI     R2, _sIndent
    RCALL   _PutStr
    LDI     R2, _rxBuf + 30               ; name_len, the name
    LD16    R3, (R2)
    ADD     R2, 2
    LDI     R4, NameBytes
    LD      R1, R3
    SLT     R1, R4
    FBRA.NZ R1, .lsName
    LD      R3, R4
.lsName:
    FBRA.Z  R3, .lsNamed
    LD8     R1, (R2++)
    FIFO.W  R1, R0
    SUB     R3, 1
    BBRA    .lsName
.lsNamed:
    LDI     R1, 10
    FIFO.W  R1, R0
    BRA     .lsNext
.lsEnd:
    BRA.NZ  R11, .lsDone
    LDI     R2, _sNoServers
    RCALL   _PutStr
.lsDone:
    POP32   R14
    RRET

; ---------------------------------------------------------------------------
; _ReadFile: reads _fSize bytes of the open file _fHandle into PmBootPoint,
; ReadsInFlight FILE_READs at a time; answers may come in any order and are
; matched by sequence number: anything else that comes (an answer sent twice,
; a late one) is dropped. A read with no answer is asked for again as a new
; request: a server may answer a repeated one with less than its first answer. R1 = 1 when all came, 0 when not (having said why).
; Changes R1-R13.
; ---------------------------------------------------------------------------
_ReadFile:
    PUSH32  R14
    LDI     R13, _nextOff
    ST32    (R13), R0
    LDI     R13, _done
    ST32    (R13), R0
    LDI     R13, _tries
    ST32    (R13), R0
    LDI     R8, _slots                    ; All slots free
    LDI     R9, ReadsInFlight
.rfClear:
    ST32    (R8), R0
    ADD     R8, 8
    ADD     R8, 8
    SUB     R9, 1
    BBRA.NZ R9, .rfClear

.rfLoop:
    ; Send a FILE_READ from each free slot, while there is more to ask for
    LDI     R8, _slots
    LDI     R9, ReadsInFlight
.rfFill:
    LD32    R1, (R8)
    BRA.NZ  R1, .rfNextSlot
    LDI     R13, _nextOff
    LD32    R2, (R13)
    LDI     R13, _fSize
    LD32    R3, (R13)
    SUB     R3, R2                        ; Bytes not yet asked for
    BRA.Z   R3, .rfFilled
    LDI     R4, ReadBytes
    LD      R1, R3
    SLE     R1, R4
    BRA.NZ  R1, .rfLen                    ; The last read: what is left
    LD      R3, R4
.rfLen:
    LD      R12, R8
    LDI     R1, 1
    ST32    (R12++), R1                   ; busy
    ST32    (R12++), R2                   ; offset
    ST32    (R12++), R3                   ; bytes
    LDI     R13, _seq
    LD32    R1, (R13)
    ST32    (R12), R1                     ; seq
    ADD     R1, 1
    ST32    (R13), R1
    ADD     R2, R3
    LDI     R13, _nextOff
    ST32    (R13), R2
    RCALL   _SendRead
.rfNextSlot:
    ADD     R8, 8
    ADD     R8, 8
    SUB     R9, 1
    BRA.NZ  R9, .rfFill
.rfFilled:

    ; All there?
    LDI     R13, _done
    LD32    R1, (R13)
    LDI     R13, _fSize
    LD32    R2, (R13)
    SUB     R1, R2
    BRA.Z   R1, .rfWhole

    LDI     R1, TimeoutMs
    RCALL   _Recv
    BRA.NZ  R1, .rfAnswer
    ; No answer: the reads in flight again, each with a new sequence number
    LDI     R13, _tries
    LD32    R1, (R13)
    ADD     R1, 1
    ST32    (R13), R1
    LDI     R2, Tries
    SLT     R1, R2
    BRA.Z   R1, .rfNoAnswer
    LDI     R8, _slots
    LDI     R9, ReadsInFlight
.rfResend:
    LD32    R1, (R8)
    FBRA.Z  R1, .rfResendNext
    LDI     R13, _seq
    LD32    R1, (R13)
    LD      R12, R8
    ADD     R12, 12
    ST32    (R12), R1                     ; seq
    ADD     R1, 1
    ST32    (R13), R1
    RCALL   _SendRead
.rfResendNext:
    ADD     R8, 8
    ADD     R8, 8
    SUB     R9, 1
    BRA.NZ  R9, .rfResend
    BRA     .rfLoop

.rfAnswer:
    ; The slot of the read it answers (none: dropped)
    LDI     R13, _rxBuf + 16
    LD32    R5, (R13)                     ; session | seq << 16
    SHIFTR  R5, 8
    SHIFTR  R5, 8
    LDI     R8, _slots
    LDI     R9, ReadsInFlight
.rfFind:
    LD      R12, R8
    LD32    R1, (R12)
    FBRA.Z  R1, .rfFindNext
    ADD     R12, 12
    LD32    R1, (R12)
    SEQ     R1, R5
    BRA.NZ  R1, .rfMatch
.rfFindNext:
    ADD     R8, 8
    ADD     R8, 8
    SUB     R9, 1
    BRA.NZ  R9, .rfFind
    BRA     .rfLoop
.rfMatch:
    LDI     R1, TsFileReadResp
    RCALL   _ReplyIs
    BRA.Z   R1, .rfFail                   ; An error: already said
    LDI     R13, _rxBuf + 24
    LD32    R4, (R13)                     ; handle | bytes << 16
    SHIFTR  R4, 8
    SHIFTR  R4, 8
    LD      R12, R8
    ADD     R12, 4
    LD32    R5, (R12++)                   ; offset
    LD32    R1, (R12)                     ; bytes
    BNE     R1, R4, .rfShort
    ; Copy the data, a word at a time (the last word's padding too)
    LDI     R6, _rxBuf + 32
    LDI     R7, PmBootPoint
    ADD     R7, R5
    LD      R2, R4
    ADD     R2, 3
    SHIFTR  R2, 2
.rfCopy:
    LD32    R1, (R6++)
    ST32    (R7++), R1
    SUB     R2, 1
    BBRA.NZ R2, .rfCopy
    ST32    (R8), R0                      ; The slot is free
    LDI     R13, _done
    LD32    R1, (R13)
    ADD     R1, R4
    ST32    (R13), R1
    LDI     R13, _tries
    ST32    (R13), R0
    BRA     .rfLoop

.rfWhole:
    LDI     R1, 1
    POP32   R14
    RRET
.rfShort:
    LDI     R2, _sShort
    RCALL   _PutStr
    BRA     .rfFail
.rfNoAnswer:
    LDI     R2, _sNoAnswer
    RCALL   _PutStr
.rfFail:
    LDI     R1, 0
    POP32   R14
    RRET

; _SendRead: sends the FILE_READ of the slot at R8. Changes R1-R7, R13.
_SendRead:
    PUSH32  R14
    LDI     R13, _txPay
    LDI     R12, _fHandle
    LD32    R1, (R12)
    LD      R12, R8
    ADD     R12, 4
    LD32    R5, (R12++)                   ; offset
    LD32    R2, (R12++)                   ; handle | bytes << 16
    SHIFTL  R2, 8
    SHIFTL  R2, 8
    OR      R1, R2
    ST32    (R13++), R1
    ST32    (R13), R5
    LD32    R3, (R12)                     ; Its seq
    LDI     R1, TsFileRead
    LDI     R2, TsSession
    LDI     R4, 8
    RCALL   _Send
    POP32   R14
    RRET

; ---------------------------------------------------------------------------
; Requests and answers
; ---------------------------------------------------------------------------

; _Transact: sends a request (R1 msg_type, R2 session_id, R3 payload bytes,
; the payload at _txPay) with the next seq (or 0 for a sessionless one, which
; no session uses: a second server's late answer isn't the session's), and
; waits for the answer with that seq, sending it again after each TimeoutMs,
; up to Tries times. R1 = 1 when the answer is in _rxBuf, 0 when none came
; (having said so). Changes R1-R13.
_Transact:
    PUSH32  R14
    LD      R4, R3
    LDI     R3, 0
    FBRA.Z  R2, .trSeq                    ; Sessionless: seq 0
    LDI     R13, _seq
    LD32    R3, (R13)
    ADD     R3, 1
    ST32    (R13), R3
    SUB     R3, 1
.trSeq:
    LDI     R13, _req                     ; Kept for sending again
    ST32    (R13++), R1
    ST32    (R13++), R2
    ST32    (R13++), R3
    ST32    (R13), R4
    LDI     R11, Tries
.trSend:
    LDI     R13, _req
    LD32    R1, (R13++)
    LD32    R2, (R13++)
    LD32    R3, (R13++)
    LD32    R4, (R13)
    RCALL   _Send
.trWait:
    LDI     R1, TimeoutMs
    RCALL   _Recv
    FBRA.Z  R1, .trAgain
    ; The answer to this request? (seq in the high half of word 4)
    LDI     R13, _rxBuf + 16
    LD32    R1, (R13)
    SHIFTR  R1, 8
    SHIFTR  R1, 8
    LDI     R13, _req + 8
    LD32    R2, (R13)
    BNE     R1, R2, .trWait               ; Another's: wait on
    LDI     R1, 1
    POP32   R14
    RRET
.trAgain:
    SUB     R11, 1
    BRA.NZ  R11, .trSend
    LDI     R2, _sNoAnswer
    RCALL   _PutStr
    LDI     R1, 0
    POP32   R14
    RRET

; _ReplyIs: R1 = 1 when the answer in _rxBuf is msg_type R1 with status 0;
; otherwise it says what came instead and R1 = 0. Changes R1-R4, R10, R13.
_ReplyIs:
    PUSH32  R14
    LDI     R13, _rxBuf + 12
    LD32    R2, (R13)
    SHIFTR  R2, 8
    LDI     R4, 0xFF
    AND     R2, R4                        ; msg_type
    LDI     R13, _rxBuf + 20
    LD32    R3, (R13)
    SHIFTR  R3, 8                        ; status
    SHIFTR  R3, 8
    BNE     R2, R1, .riWrong
    BRA.NZ  R3, .riWrong
    LDI     R1, 1
    POP32   R14
    RRET
.riWrong:
    LD      R4, R3
    LDI     R13, TsErrNotFound
    SEQ     R4, R13
    FBRA.Z  R4, .riOther
    LDI     R2, _sNotFound
    RCALL   _PutStr
    BRA     .riFail
.riOther:
    LDI     R2, _sTsError
    RCALL   _PutStr
    LD      R1, R3
    LDI     R10, 0
    RCALL   _PutDec
    LDI     R1, 10
    FIFO.W  R1, R0
.riFail:
    LDI     R1, 0
    POP32   R14
    RRET

; _Send: sends a ThinServer datagram to the server through the I/O core:
; R1 msg_type, R2 session_id, R3 seq, R4 payload bytes (the payload at
; _txPay). Changes R1-R7, R13.
_Send:
    LDI     R13, PmChanCore0Io
    LD      R5, R4
    ADD     R5, 12                        ; The datagram's bytes
    LDI     R6, PmNetKindDatagram << PmNetKindShift
    OR      R6, R5
    FIFO.W  R6, R13                       ; The PmNet header
    LDI     R6, _srvIp
    LD32    R6, (R6)
    FIFO.W  R6, R13                       ; The server
    LDI     R6, _srvPort
    LD32    R6, (R6)
    FIFO.W  R6, R13                       ; Its port (the local one: any)
    SHIFTL  R1, 8
    OR      R1, TsProtoVer                ; version, msg_type; flags 0
    FIFO.W  R1, R13
    SHIFTL  R3, 8
    SHIFTL  R3, 8
    OR      R2, R3                        ; session_id, seq
    FIFO.W  R2, R13
    FIFO.W  R4, R13                       ; payload_len; status 0
    ADD     R4, 3
    SHIFTR  R4, 2                         ; The payload's words
    FBRA.Z  R4, .sendDone
    LDI     R6, _txPay
.sendWord:
    LD32    R1, (R6++)
    FIFO.W  R1, R13
    SUB     R4, 1
    BBRA.NZ R4, .sendWord
.sendDone:
    RRET

; _Recv: waits up to R1 ms for a datagram from the I/O core, and keeps it in
; _rxBuf (its PmNet header, address, ports, then the datagram; the part past
; RxWords words is dropped). Only an answer (IS_REPLY) from the server at
; _srvIp, or from any while that is a broadcast, counts: a message ThinServer
; sends by itself can have a request's seq (PM-718). A Status leaves the
; board's address in _myAddr. R1 = 1 when an answer came, 0 when not. Changes
; R1-R7, R13.
_Recv:
    LD      R5, R1                        ; ms left
    CPUINFO R6, CPUINFO_CLOCK_KHZ
    SHIFTR  R6, 3                         ; Polls in a ms
    LDI     R13, PmChanCore0Io
.rcMs:
    LD      R7, R6
.rcPoll:
    FIFO.STAT R1, R13
    AND     R1, 1                         ; 1: empty
    FBRA.Z  R1, .rcMessage
    SUB     R7, 1
    BBRA.NZ R7, .rcPoll
    SUB     R5, 1
    BBRA.NZ R5, .rcMs
    LDI     R1, 0
    RRET
.rcMessage:
    LDI     R4, _rxBuf
    FIFO.R  R1, R13                       ; The header
    ST32    (R4++), R1
    LD      R2, R1
    LDI     R3, PmNetBytesMask
    AND     R2, R3
    ADD     R2, 3
    SHIFTR  R2, 2
    ADD     R2, PmNetHeaderWords - 1      ; Words after the header
    LDI     R3, RxWords - 1           ; Room after it
.rcWord:
    FIFO.R  R7, R13
    FBRA.Z  R3, .rcDropWord
    ST32    (R4++), R7
    SUB     R3, 1
.rcDropWord:
    SUB     R2, 1
    BBRA.NZ R2, .rcWord
    SHIFTR  R1, PmNetKindShift
    AND     R1, PmNetKindMask
    SUB     R1, PmNetKindDatagram
    FBRA.Z  R1, .rcDatagram
    LDI     R4, _rxBuf + 12 + PmNetStatusMyIpOffset
    LD32    R1, (R4)                      ; A Status
    LDI     R4, _myAddr
    ST32    (R4), R1
    BRA     .rcMs                         ; Wait on
.rcDatagram:
    LDI     R4, _rxBuf + 14               ; Its flags
    LD16    R1, (R4)
    AND     R1, TsIsReply
    BRA.Z   R1, .rcMs                     ; Not an answer: wait on
    LDI     R4, _srvIp
    LD32    R1, (R4)
    LD      R2, R1
    NOT     R2
    FBRA.Z  R2, .rcTake                   ; A broadcast: from any
    LDI     R4, _rxBuf + 4
    LD32    R2, (R4)
    BNE     R1, R2, .rcMs                 ; Another server's
.rcTake:
    LDI     R1, 1
    RRET

; _ConfigIo: sends the I/O core a Config from myip, netmask, gateway and mac
; (0 when not set: for mac, the I/O core's built-in address), and no ticks;
; then waits for the board's address, which without myip the I/O core gets by
; DHCP. R1 = 1, or 0 when one of them isn't an address, or none came in 10
; seconds (having said so). Changes R1-R13.
_ConfigIo:
    PUSH32  R14
    LDI     R8, _txPay
    LDI     R9, _wMyip
    RCALL   .ciAddress
    BRA.Z   R1, .ciBad
    LDI     R9, _wNetmask
    RCALL   .ciAddress
    BRA.Z   R1, .ciBad
    LDI     R9, _wGateway
    RCALL   .ciAddress
    BRA.Z   R1, .ciBad
    LDI     R9, _wMac
    RCALL   .ciMac
    BRA.Z   R1, .ciBad
    ST32    (R8++), R0                    ; TickMs: no ticks (it polls)
    LDI     R13, _myAddr
    ST32    (R13), R0
    LDI     R13, PmChanCore0Io
    LDI     R1, PmNetConfigBytes | (PmNetKindConfig << PmNetKindShift)
    FIFO.W  R1, R13
    FIFO.W  R0, R13
    FIFO.W  R0, R13
    LDI     R6, _txPay
    LDI     R4, PmNetConfigBytes / 4
.ciWord:
    LD32    R1, (R6++)
    FIFO.W  R1, R13
    SUB     R4, 1
    BBRA.NZ R4, .ciWord
    LDI     R11, AddressPolls
.ciWait:
    LDI     R1, AddressPollMs
    RCALL   _Recv
    LDI     R13, _myAddr
    LD32    R1, (R13)
    BRA.NZ  R1, .ciHave
    SUB     R11, 1
    BBRA.NZ R11, .ciWait
    LDI     R2, _sNoAddress
    RCALL   _PutStr
    LDI     R1, 0
    POP32   R14
    RRET
.ciHave:
    LDI     R13, _txPay                   ; myip, or DHCP's: say which it is
    LD32    R2, (R13)
    FBRA.NZ R2, .ciDone
    PUSH32  R1
    LDI     R2, _sAddress
    RCALL   _PutStr
    POP32   R1
    LDI     R10, 0
    RCALL   _PutIp
    LDI     R1, 10
    FIFO.W  R1, R0
.ciDone:
    LDI     R1, 1
    POP32   R14
    RRET
.ciBad:
    LDI     R2, _sBadAddress
    RCALL   _PutStr
    LD      R2, R9
    RCALL   _PutStr
    LDI     R1, 10
    FIFO.W  R1, R0
    LDI     R1, 0
    POP32   R14
    RRET

; The variable named at R9, as an address, into (R8++); 0 when not set.
; R1 = 0 when it isn't an address.
.ciAddress:
    PUSH32  R14
    LD      R2, R9
    RCALL   _EnvGet
    LDI     R3, 1
    FBRA.Z  R1, .caStore                  ; Not set: 0
    LD      R2, R1
    RCALL   _ParseIp
.caStore:
    ST32    (R8++), R1
    LD      R1, R3
    POP32   R14
    RRET

; The MAC address in the variable named at R9 (xx:xx:xx:xx:xx:xx, in hex),
; its bytes in order into (R8++), then two zeros: MacLow and MacHigh
; (PmNetConfig); 8 zeros when not set. R1 = 0 when it isn't one. Changes
; R1-R7, R13.
.ciMac:
    PUSH32  R14
    LD      R2, R9
    RCALL   _EnvGet
    FBRA.NZ R1, .cmSet
    ST32    (R8++), R0
    ST32    (R8++), R0
    LD      R1, 1
    POP32   R14
    RRET
.cmSet:
    LD      R2, R1
    LD      R5, 6                         ; Bytes to go
.cmByte:
    RCALL   .cmDigit
    BRA.Z   R3, .cmBad
    LD      R6, R1
    SHIFTL  R6, 4
    RCALL   .cmDigit
    BRA.Z   R3, .cmBad
    OR      R6, R1
    ST8     (R8++), R6
    LD8     R4, (R2++)                    ; ':' between, a NUL after the last
    SUB     R5, 1
    FBRA.Z  R5, .cmLast
    LDI     R13, 58
    SEQ     R4, R13
    BRA.Z   R4, .cmBad
    BRA     .cmByte
.cmLast:
    BRA.NZ  R4, .cmBad
    ST8     (R8++), R0
    ST8     (R8++), R0
    LD      R1, 1
    POP32   R14
    RRET
.cmBad:
    LD      R1, 0
    POP32   R14
    RRET

; The hex digit at (R2++) in R1; R3 = 1, or 0 when it isn't one. Changes
; R1, R3, R4, R13.
.cmDigit:
    LD8     R1, (R2++)
    LD      R3, 1
    LDI     R13, 48                       ; '0'..'9'
    SUB     R1, R13
    LD      R4, R1
    SLT     R4, 10
    BRA.NZ  R4, .cdDone
    LDI     R13, 49                       ; 'a'..'f' ('a' - '0' = 49)
    SUB     R1, R13
    LD      R4, R1
    SLT     R4, 6
    FBRA.Z  R4, .cdUpper
    ADD     R1, 10
    RRET
.cdUpper:
    ADD     R1, 15                        ; 'A'..'F' ('a' - 'A' = 32)
    ADD     R1, 15
    ADD     R1, 2
    LD      R4, R1
    SLT     R4, 6
    FBRA.Z  R4, .cdBad
    ADD     R1, 10
    RRET
.cdBad:
    LD      R3, 0
.cdDone:
    RRET

; ---------------------------------------------------------------------------
; Numbers and addresses
; ---------------------------------------------------------------------------

; _ParseDec: R1 = the decimal number at R2; R2 is moved past its digits, and
; R3 is how many there were. Changes R1-R4, R13.
_ParseDec:
    LDI     R1, 0
    LDI     R3, 0
.pdNext:
    LD8     R4, (R2)
    LDI     R13, 48                       ; '0'
    SUB     R4, R13
    LD      R13, R4
    SLT     R13, 10                       ; Unsigned: below '0' wraps high
    FBRA.Z  R13, .pdDone
    LD      R13, R1                       ; R1 = R1 * 10 + digit
    SHIFTL  R1, 3
    SHIFTL  R13, 1
    ADD     R1, R13
    ADD     R1, R4
    ADD     R2, 1
    ADD     R3, 1
    BBRA    .pdNext
.pdDone:
    RRET

; _ParseIp: R1 = the dotted IPv4 address at R2 (its first number in the low
; byte), up to a NUL; R3 = 1, or 0 when it isn't one. Changes R1-R7, R13.
_ParseIp:
    PUSH32  R14
    LDI     R5, 0                         ; The address
    LDI     R6, 0                         ; Its byte's shift
.piByte:
    RCALL   _ParseDec
    BRA.Z   R3, .piBad
    LDI     R13, 256
    LD      R7, R1
    SLT     R7, R13
    BRA.Z   R7, .piBad
    SHIFTL  R1, R6
    OR      R5, R1
    ADD     R6, 8
    LD8     R4, (R2)
    LD      R13, R6
    LDI     R7, 32
    SUB     R13, R7
    FBRA.Z  R13, .piLast
    LDI     R7, 46                        ; '.'
    SUB     R4, R7
    FBRA.NZ R4, .piBad
    ADD     R2, 1
    BBRA    .piByte
.piLast:
    FBRA.NZ R4, .piBad                    ; Something after the 4th
    LD      R1, R5
    LDI     R3, 1
    POP32   R14
    RRET
.piBad:
    LDI     R1, 0
    LDI     R3, 0
    POP32   R14
    RRET

; _PutDec: writes R1 (below 100,000) in decimal: to (R10++) when R10 isn't
; 0, otherwise to the console. Changes R1-R4, R10, R12, R13.
_PutDec:
    LDI     R2, _powers
    LDI     R4, 0                         ; A digit written yet
.dcPower:
    LD32    R3, (R2++)
    LDI     R13, 0                        ; This digit
.dcCount:
    LD      R12, R1
    SLT     R12, R3
    FBRA.NZ R12, .dcDigit
    SUB     R1, R3
    ADD     R13, 1
    BBRA    .dcCount
.dcDigit:
    OR      R4, R13
    LD      R12, R3
    SUB     R12, 1                        ; The units: always written
    FBRA.Z  R12, .dcWrite
    BBRA.Z  R4, .dcPower                  ; A leading zero
.dcWrite:
    LDI     R12, 48
    ADD     R13, R12
    FBRA.Z  R10, .dcConsole
    ST8     (R10++), R13
    BRA     .dcNext
.dcConsole:
    FIFO.W  R13, R0
.dcNext:
    LDI     R4, 1
    LD      R12, R3
    SUB     R12, 1
    BRA.NZ  R12, .dcPower
    RRET

; _PutIp: writes the IPv4 address R1 as a.b.c.d, as _PutDec does. Changes
; R1-R4, R8-R10, R12, R13.
_PutIp:
    PUSH32  R14
    LD      R8, R1
    LDI     R9, 4
.ipByte:
    LD      R1, R8
    LDI     R2, 0xFF
    AND     R1, R2
    RCALL   _PutDec
    SHIFTR  R8, 8
    SUB     R9, 1
    FBRA.Z  R9, .ipDone
    LDI     R1, 46                        ; '.'
    FBRA.Z  R10, .ipConsole
    ST8     (R10++), R1
    BBRA    .ipByte
.ipConsole:
    FIFO.W  R1, R0
    BBRA    .ipByte
.ipDone:
    POP32   R14
    RRET

; ---------------------------------------------------------------------------
; Text and state
; ---------------------------------------------------------------------------
_sFound:      .asciz "found thinsrv at "
_sIndent:     .asciz "  "
_sNoServers:  .asciz "  no thinsrv answered\n"
_sAddress:    .asciz "the board's address (DHCP): "
_sNoAddress:  .asciz "no address: no DHCP server answered (set myip, or boot to try again)\n"
_sBadPort:    .asciz "boot: port is not a number\n"
_sBadIp:      .asciz "boot: ip is not an address\n"
_sBadAddress: .asciz "boot: not an address: "
_sBadVersion: .asciz "boot: thinsrv speaks another protocol version\n"
_sNoAnswer:   .asciz "boot: no answer from thinsrv\n"
_sNotFound:   .asciz "boot: thinsrv has no PARTICLE.OS\n"
_sTsError:    .asciz "boot: thinsrv error "
_sEmpty:      .asciz "boot: PARTICLE.OS is empty\n"
_sTooBig:     .asciz "boot: PARTICLE.OS is too big for memory\n"
_sShort:      .asciz "boot: thinsrv sent less than it was asked for\n"
_wPort:       .asciz "port"
_wIp:         .asciz "ip"
_wMyip:       .asciz "myip"
_wNetmask:    .asciz "netmask"
_wGateway:    .asciz "gateway"

    .align  4
_sTitle:      .asciz "StubOS"         ; Padded to 8 bytes
              .byte  0
_sOsName:     .asciz "PARTICLE.OS"    ; 12 bytes
_powers:      .word  10000, 1000, 100, 10, 1
_myAddr:      .word  0
_srvIp:       .word  0
_srvPort:     .word  0
_found:       .word  0
_seq:         .word  0
_fHandle:     .word  0
_fSize:       .word  0
_nextOff:     .word  0
_done:        .word  0
_tries:       .word  0
_req:         .word  0, 0, 0, 0
_txPay:       .word  0, 0, 0, 0, 0, 0, 0, 0
_slots:       .word  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
_numText:     .word  0, 0, 0, 0
