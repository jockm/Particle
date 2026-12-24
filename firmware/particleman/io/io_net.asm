; =============================================================================
; File: firmware/particleman/io/io_net.asm
; Project: Particle RISC Architecture, ParticleMan
; Description: The I/O core's network service on Ethernet frames (phase 10,
;              step 2; Documentation/ParticleMan/network.md, 11.1): the
;              datagram service of io_core.asm, with the MAC on channel 0
;              (PmChanIoDevice: the board's MAC, or psim's frame_device) in
;              place of psim's datagram device. It runs ARP (answering, a
;              small cache, asking), IPv4 (no options, no fragments), UDP and
;              ICMP echo:
;              * a UDP datagram for the board (its address; a broadcast only
;                while it has none) goes to core 0 as a PmNet message: the
;                header, then an MBOX on PmVectorNotify with
;                PmNotifyKindDatagram, then the rest as core 0 reads. When
;                core 0's channel has no room for the header (core 0 isn't
;                reading), the datagram is dropped and counted: waiting would
;                stop the I/O core, its pings and ARP with it;
;              * a datagram from core 0 goes out as a frame, to the address's
;                MAC (or the gateway's, off the network); while that MAC is
;                not known, the datagram is dropped and counted, and an ARP
;                request goes out (StubOS and the kernel send again);
;              * an ARP request for the board's address is answered, and
;                every ARP packet's sender is cached (4 entries, the oldest
;                replaced), as is the sender of a datagram from the board's
;                network;
;              * an echo request (ping) to the board's address is answered;
;              * at the start it finds the PHY on the MDIO port (channel 2:
;                a word written is a command, FIFO.STAT the status) by its
;                identifier, has it offer 10 and 100 Mbit/s only (no
;                1000BASE-T: the MAC is MII, PM-695, 616) and negotiate
;                again; a Status then gives the PHY's link (without a PHY,
;                up);
;              * a Config from core 0 sets the addresses and the MAC (0: the
;                built-in one, 02:50:4D:00:00:01), the ticks, and is answered
;                with a Status, as io_core.asm; a board with an address then
;                announces it (a gratuitous ARP) and asks for its gateway's
;                MAC, so the first datagram off the network isn't dropped.
;              * a Config without an address (myip 0) starts DHCP (PM-734):
;                DISCOVER, the first OFFER, REQUEST, ACK, sent again after
;                1, 2, 4, 8 and then every 16 seconds; the address, the mask
;                and the gateway are the server's. It is asked for again
;                from half of its time on, and lost when its time ends or the
;                server refuses it (NAK): then DHCP starts over. Core 0 is
;                told by a Status each time the address changes. A later
;                Config without an address keeps the one it has.
;              Anything else from the MAC is discarded; anything else from
;              core 0 is dropped and counted.
;              The frames are the MAC's (Documentation/ParticleMan/boards.md,
;              3.3): a header word (to the MAC: the length; from it, also
;              the words that follow, in bits 31:16), then the frame's bytes
;              after two bytes of padding, four to a word, network order. So
;              the Ethernet, IP and UDP headers are the first 11 words, the
;              UDP payload starts word 11, and REV32 turns a payload word into
;              the PmNet message's order (little-endian) and back.
;              Built for the lean I/O core (boot_and_memory.md 5.3), as
;              io_core.asm: --no-long-branches, no shadow bank, multiplier,
;              divider, WAIT, stack or DRAM.
; Registers: R8 the MAC's channel, R9 core 0's, R10 the words left of a
; message or frame, R11 the cycles left to the next tick, R12 the cycles
; between ticks (0: none, before the first Config); R1-R7, R13, R14 and R15
; scratch. RCALL keeps the
; return address in R14; a subroutine here uses neither LOAD32, TO_CORE0 nor
; a far JUMP, which would change it. Addresses are kept in network order,
; the first byte in bits 31:24 (as they are in the frames).
; =============================================================================

.define NO_SHADOW_BANK
.include "lib/vectors.inc"
.include "lib/particleman/abi/abi.inc"

    VECTOR_TABLE _main

; The cycles of one idle turn of the poll loop, both channels empty (as
; io_core.asm's: the same loop). 10 is psim's count; the hardware takes 15, a
; cycle or two more for its branches, so its build gives -D IdleCycles=15
; (PM_IO_NET_HW_IDLE in make/particleman.mk; PM-754).
.ifndef IdleCycles
.define IdleCycles 10
.endif
; The ARP cache's entries: the address, the MAC's first 4 bytes, its last 2
.define ArpEntries 4
; The words of a frame's headers: padding, Ethernet, IPv4, UDP (or ARP)
.define HeadWords 11
; The built-in MAC (locally administered): 02:50:4D:00:00:01
.define BuiltInMacA 0x0250
.define BuiltInMacALow 0x4D00
.define BuiltInMacB 0x0001
; A datagram's local port when core 0 gives none
.define DefaultLocalPort 0xC000
; The MDIO port's channel (particleman_mdio.dart; in psim, the frame
; device's mdio_channel)
.define IoMdioChannel 2
; No PHY found
.define NoPhy 0xFF
; The ticks' period when core 0 asks for none: DHCP's seconds are counted on
; ticks, in ms
.define OwnTickMs 100
; DHCP: its states (0: off, the address is core 0's), a REQUEST's sends
; before it starts over, the longest wait between sends, and the lease when
; the server gives no time, in seconds
.define DhcpDiscover 1
.define DhcpRequest 2
.define DhcpBound 3
.define DhcpTries 4
.define DhcpLongestWait 16
.define DhcpDefaultLease 3600
; Its messages: the bytes sent (300, the least BOOTP allows), the words
; before the options, their magic number, and the ports 68 (ours) and 67
.define DhcpBytes 300
.define DhcpFixedWords 60
.define DhcpMagic 0x63825363
.define DhcpPorts 0x00440043

; Writes a word to core 0, waiting while its channel is full: a FIFO.W to a
; full channel is dropped (particle_spec.md, FIFO.W). Changes R14.
.macro TO_CORE0 reg, again
%again:
    FIFO.TRYW %reg, R9
    BBRA.Z  R14, %again
.endmacro

; %reg = %reg >> 16, or << 16 (the shifts take 0 to 15)
.macro SHR16 reg
    SHIFTR  %reg, 8
    SHIFTR  %reg, 8
.endmacro
.macro SHL16 reg
    SHIFTL  %reg, 8
    SHIFTL  %reg, 8
.endmacro

; %reg = the word at %label
.macro GET reg, label
    LDI     R13, %label
    LD32    %reg, (R13)
.endmacro

_main:
    LD      R8, PmChanIoDevice
    LD      R9, PmChanIoCore0
    LD      R11, 0
    LD      R12, 0
    RCALL   _builtInMac

; The PHY: the first address whose identifier (register 2) reads as neither
; 0 nor 0xFFFF; then no 1000BASE-T (register 9 = 0) and a reset with
; autonegotiation on and started again (register 0 = 0x9200)
    LD      R5, 0
_phyScan:
    LD      R4, 2
    RCALL   _mdioRead
    LDI     R2, 0xFFFF
    LD      R3, R1
    SEQ     R3, R2
    JUMP.NZ R3, _phyNext
    JUMP.NZ R1, _phyFound
_phyNext:
    ADD     R5, 1
    LD      R3, R5
    LDI     R2, 32
    SEQ     R3, R2
    JUMP.Z  R3, _phyScan
    LDI     R5, NoPhy
    JUMP    _phySet
_phyFound:
    LD      R4, 9
    LD      R6, 0
    RCALL   _mdioWrite
    LD      R4, 0
    LDI     R6, 0x9200
    RCALL   _mdioWrite
_phySet:
    LDI     R13, _phy
    ST32    (R13), R5

_poll:
    FIFO.STAT R1, R8
    AND     R1, 1                       ; Empty?
    JUMP.Z  R1, _fromDevice
    FIFO.STAT R1, R9
    AND     R1, 1
    JUMP.Z  R1, _fromCore0
    FBRA.Z  R12, _pollIdle              ; No ticks
    SUB     R11, IdleCycles
    FBRA.N  R11, _tickDue
_pollIdle:
    BBRA    _poll
_tickDue:
    ADD     R11, R12                    ; The next one, counted from this one
    GET     R1, _config_words + PmNetConfigTickMsOffset
    FBRA.Z  R1, _tickOwn                ; Core 0 wants none
    LD      R1, PmNotifyKindTick
    RCALL   _notifyKind
_tickOwn:
    GET     R1, _dhcpMs                 ; A second of DHCP's?
    GET     R2, _tickMs
    SUB     R1, R2
    LDI     R13, _dhcpMs
    ST32    (R13), R1
    JUMP.N  R1, _dhcpSecond
_tickStatus:
    GET     R1, _statusDue              ; A Status core 0 hasn't been sent
    JUMP.NZ R1, _statusAgain
    JUMP    _poll

; ======================= From the MAC =======================
_fromDevice:
    FIFO.R  R1, R8                      ; The header
    LD      R10, R1
    SHR16   R10                         ; The words that follow
    LDI     R2, 0xFFFF
    AND     R1, R2
    LDI     R13, _rxLen
    ST32    (R13), R1
    LD      R2, R10
    SLT     R2, HeadWords
    JUMP.NZ R2, _discard                ; Too short for the headers
    SUB     R10, HeadWords
    LDI     R13, _rx
    LD      R3, HeadWords
_rxHead:
    FIFO.R  R1, R8
    ST32    (R13), R1
    ADD     R13, 4
    SUB     R3, 1
    BBRA.NZ R3, _rxHead
    GET     R1, _rx + 12                ; The EtherType, bits 15:0
    LDI     R2, 0xFFFF
    AND     R1, R2
    LD      R3, R1
    LDI     R2, 0x0806
    SEQ     R3, R2
    JUMP.NZ R3, _arpIn
    LDI     R2, 0x0800
    SEQ     R1, R2
    JUMP.NZ R1, _ipIn
; The rest of a frame (R10 words), read and forgotten
_discard:
    FBRA.Z  R10, _discarded
_discardWord:
    FIFO.R  R1, R8
    SUB     R10, 1
    BBRA.NZ R10, _discardWord
_discarded:
    JUMP    _poll

; ---- ARP ----
; w5: 06 04 op; w6: the sender's MAC 0-3; w7: its MAC 4-5, its address 0-1;
; w8: its address 2-3, the target's MAC 0-1; w9: the target's MAC 2-5; w10:
; the target's address
_arpIn:
    GET     R4, _rx + 24                ; R4: the sender's MAC 0-3
    ADD     R13, 4
    LD32    R1, (R13)                   ; w7
    LD      R5, R1
    SHR16   R5                          ; R5: its MAC 4-5
    SHL16   R1
    ADD     R13, 4
    LD32    R2, (R13)                   ; w8
    SHR16   R2
    OR      R1, R2                      ; R1: its address
    LD      R6, R1
    RCALL   _arpStore
    GET     R1, _configured
    JUMP.Z  R1, _discard
    GET     R1, _rx + 20                ; The operation: a request?
    LDI     R2, 0xFFFF
    AND     R1, R2
    SUB     R1, 1
    JUMP.NZ R1, _discard
    GET     R1, _rx + 40                ; For the board's address?
    GET     R2, _myIp
    SEQ     R1, R2
    JUMP.Z  R1, _discard
    ; The answer, 42 bytes: to the sender, from the board
    LDI     R1, 42
    FIFO.W  R1, R8
    LD      R1, R4                      ; w0: 0 0, its MAC 0-1
    SHR16   R1
    FIFO.W  R1, R8
    LD      R1, R4                      ; w1: its MAC 2-5
    SHL16   R1
    OR      R1, R5
    FIFO.W  R1, R8
    LD      R3, R1                      ; (w9 again)
    GET     R1, _macA                   ; w2: the board's MAC 0-3
    FIFO.W  R1, R8
    GET     R2, _macB                   ; w3: its MAC 4-5, ARP
    LD      R1, R2
    SHL16   R1
    LDI     R7, 0x0806
    OR      R1, R7
    FIFO.W  R1, R8
    LOAD32  R1, 0x00010800              ; w4: Ethernet, IPv4
    FIFO.W  R1, R8
    LOAD32  R1, 0x06040002              ; w5: an answer
    FIFO.W  R1, R8
    GET     R1, _macA                   ; w6: the board's MAC 0-3
    FIFO.W  R1, R8
    GET     R7, _myIp                   ; w7: its MAC 4-5, its address 0-1
    LD      R1, R2
    SHL16   R1
    LD      R13, R7
    SHR16   R13
    OR      R1, R13
    FIFO.W  R1, R8
    LD      R1, R7                      ; w8: its address 2-3, the asker's MAC 0-1
    SHL16   R1
    LD      R13, R4
    SHR16   R13
    OR      R1, R13
    FIFO.W  R1, R8
    FIFO.W  R3, R8                      ; w9: the asker's MAC 2-5
    FIFO.W  R6, R8                      ; w10: the asker's address
    JUMP    _discard

; ---- IPv4 ----
; w4: 45 tos length; w5: id, flags; w6: ttl protocol checksum; w7: from; w8:
; to; then (UDP) w9: the ports; w10: the length, the checksum; or (ICMP) w9:
; type code checksum; w10: id sequence
_ipIn:
    GET     R1, _configured
    JUMP.Z  R1, _discard
    GET     R1, _rx + 16
    SHR16   R1
    SHIFTR  R1, 8
    LDI     R2, 0x45                    ; IPv4, a 20-byte header (no options)
    SEQ     R1, R2
    JUMP.Z  R1, _discard
    ; DHCP's answer, to whatever address: UDP to port 68 while it runs
    GET     R1, _dhcpState
    JUMP.Z  R1, _ipNotDhcp
    GET     R1, _rx + 24
    SHR16   R1
    LDI     R2, 0xFF
    AND     R1, R2
    LDI     R2, 17
    SEQ     R1, R2
    FBRA.Z  R1, _ipNotDhcp
    GET     R1, _rx + 36
    LDI     R2, 0xFFFF
    AND     R1, R2
    LDI     R2, DhcpPorts >> 16
    SEQ     R1, R2
    JUMP.NZ R1, _dhcpIn
_ipNotDhcp:
    GET     R3, _rx + 32                ; To: the board, or a broadcast
    GET     R4, _myIp
    LD      R6, R3
    SEQ     R6, R4                      ; R6: to the board itself
    JUMP.NZ R6, _ipForUs
    LD      R1, R3
    NOT     R1
    JUMP.Z  R1, _ipForUs                ; 255.255.255.255
    GET     R2, _mask
    NOT     R2
    OR      R2, R4
    SEQ     R2, R3                      ; The network's broadcast
    JUMP.Z  R2, _discard
_ipForUs:
    GET     R1, _rx + 24                ; The protocol
    SHR16   R1
    LDI     R2, 0xFF
    AND     R1, R2
    LD      R2, R1
    LDI     R5, 17
    SEQ     R2, R5
    JUMP.NZ R2, _udpIn
    SUB     R1, 1
    JUMP.NZ R1, _discard
    JUMP.Z  R6, _discard                ; ICMP: only to the board itself
    GET     R1, _rx + 36
    SHR16   R1
    SHIFTR  R1, 8
    SUB     R1, 8                       ; An echo request
    JUMP.NZ R1, _discard
    JUMP    _echoReply

; A datagram: to core 0
; Only to the board itself: a broadcast datagram is taken only while the
; board has no address (nothing in ParticleMan listens to broadcasts yet; a
; LAN carries many, which core 0 would have to read)
_udpIn:
    JUMP.NZ R6, _udpForUs
    GET     R1, _myIp
    JUMP.NZ R1, _discard
_udpForUs:
    GET     R1, _rx + 40                ; The UDP length
    SHR16   R1
    LD      R2, R1
    SLT     R2, 8
    JUMP.NZ R2, _discard
    SUB     R1, 8
    LD      R6, R1                      ; R6: the payload's bytes
    ADD     R1, 3
    SHIFTR  R1, 2
    LD      R2, R10
    SLT     R2, R1
    JUMP.NZ R2, _discard                ; More than the frame has
    ; The sender, cached when on the board's network
    GET     R2, _rx + 28
    GET     R3, _myIp
    XOR     R3, R2
    GET     R4, _mask
    AND     R3, R4
    JUMP.NZ R3, _udpNotify
    LD      R1, R2
    GET     R4, _rx + 8                 ; Its MAC 0-3 (w2)
    ADD     R13, 4
    LD32    R5, (R13)
    SHR16   R5                          ; Its MAC 4-5 (w3)
    RCALL   _arpStore
; The header first, if core 0's channel has room for it: when it hasn't,
; core 0 isn't reading, and the datagram is dropped and counted (waiting
; would stop the I/O core, its pings and ARP too, until core 0 reads). Once
; the header is in, core 0 is told, and the rest waits for room as it reads.
_udpNotify:
    LD      R1, R6                      ; The PmNet header
    LOAD32  R2, (PmNetKindDatagram << PmNetKindShift) | (PmChanCore0Io << PmNetDestChannelShift)
    OR      R1, R2
    FIFO.TRYW R1, R9
    JUMP.Z  R14, _udpNoRoom
    RCALL   _notify
    GET     R1, _rx + 28                ; The remote address, little-endian
    REV32   R1
    TO_CORE0 R1, _udp2
    GET     R1, _rx + 36                ; The ports: remote, then local
    LD      R2, R1
    SHR16   R1
    SHL16   R2
    OR      R1, R2
    TO_CORE0 R1, _udp3
    LD      R3, R6                      ; The payload's words
    ADD     R3, 3
    SHIFTR  R3, 2
    SUB     R10, R3
    FBRA.Z  R3, _udpDone
_udpWord:
    FIFO.R  R1, R8
    REV32   R1
    TO_CORE0 R1, _udp4
    SUB     R3, 1
    BBRA.NZ R3, _udpWord
_udpDone:
    JUMP    _discard
_udpNoRoom:
    RCALL   _countDropped
    JUMP    _discard

; A ping: the same frame back, the addresses swapped (so the IP header's
; checksum holds), the type 0 and the ICMP checksum mended (RFC 1624: + 0x0800)
_echoReply:
    GET     R7, _rxLen
    FIFO.W  R7, R8
    LD      R6, R7                      ; The words after the headers
    ADD     R6, 5
    SHIFTR  R6, 2
    SUB     R6, HeadWords
    GET     R4, _rx + 8                 ; w2: its MAC 0-3
    ADD     R13, 4
    LD32    R5, (R13)                   ; w3: its MAC 4-5, the type
    LD      R1, R4                      ; w0: 0 0, its MAC 0-1
    SHR16   R1
    FIFO.W  R1, R8
    LD      R1, R4                      ; w1: its MAC 2-5
    SHL16   R1
    LD      R2, R5
    SHR16   R2
    OR      R1, R2
    FIFO.W  R1, R8
    GET     R1, _macA                   ; w2: the board's MAC 0-3
    FIFO.W  R1, R8
    GET     R1, _macB                   ; w3: its MAC 4-5, IPv4
    SHL16   R1
    LDI     R2, 0x0800
    OR      R1, R2
    FIFO.W  R1, R8
    GET     R1, _rx + 16                ; w4 to w6 as they came
    FIFO.W  R1, R8
    ADD     R13, 4
    LD32    R1, (R13)
    FIFO.W  R1, R8
    ADD     R13, 4
    LD32    R1, (R13)
    FIFO.W  R1, R8
    ADD     R13, 8                      ; w7: the board (it was to)
    LD32    R1, (R13)
    FIFO.W  R1, R8
    SUB     R13, 4                      ; w8: the asker
    LD32    R1, (R13)
    FIFO.W  R1, R8
    GET     R1, _rx + 36                ; w9: type 0, the code, the checksum
    LDI     R2, 0xFFFF
    LD      R3, R1
    AND     R3, R2
    LDI     R4, 0x0800
    ADD     R3, R4
    LD      R4, R3
    SHR16   R4                          ; The carry, back in
    AND     R3, R2
    ADD     R3, R4
    SHR16   R1
    LDI     R2, 0xFF
    AND     R1, R2
    SHL16   R1
    OR      R1, R3
    FIFO.W  R1, R8
    GET     R1, _rx + 40                ; w10: id, sequence
    FIFO.W  R1, R8
    SUB     R10, R6                     ; The rest, as it came
    FBRA.Z  R6, _echoDone
_echoWord:
    FIFO.R  R1, R8
    FIFO.W  R1, R8
    SUB     R6, 1
    BBRA.NZ R6, _echoWord
_echoDone:
    JUMP    _discard

; ======================= From core 0 =======================
; R1 = a header just read; R10 = the words after it (address, ports, payload)
.macro WORDS_AFTER
    LDI     R2, PmNetBytesMask
    LD      R10, R1
    AND     R10, R2
    ADD     R10, 3
    SHIFTR  R10, 2
    ADD     R10, PmNetHeaderWords - 1
.endmacro

_fromCore0:
    FIFO.R  R1, R9
    LD      R7, R1
    WORDS_AFTER
    SHIFTR  R1, PmNetKindShift
    AND     R1, PmNetKindMask
    LD      R2, PmNetKindDatagram
    SEQ     R2, R1
    JUMP.NZ R2, _datagramOut
    LD      R2, PmNetKindConfig
    SEQ     R2, R1
    JUMP.NZ R2, _config
_dropFromCore0:
    FIFO.R  R1, R9
    SUB     R10, 1
    BBRA.NZ R10, _dropFromCore0
    RCALL   _countDropped
    JUMP    _poll

; A datagram out: to the address's MAC, the gateway's off the network, or
; every MAC for a broadcast
_datagramOut:
    GET     R1, _configured
    JUMP.Z  R1, _dropFromCore0
    LDI     R2, PmNetBytesMask
    AND     R7, R2
    LDI     R13, _txBytes
    ST32    (R13), R7
    FIFO.R  R1, R9                      ; The remote address
    REV32   R1
    LDI     R13, _txTo
    ST32    (R13), R1
    FIFO.R  R1, R9                      ; The ports
    LDI     R13, _txPorts
    ST32    (R13), R1
    SUB     R10, 2                      ; R10: the payload's words
    GET     R1, _txTo
    LD      R2, R1
    NOT     R2
    JUMP.Z  R2, _txBroadcast            ; 255.255.255.255
    GET     R3, _myIp
    GET     R2, _mask
    LD      R4, R2
    NOT     R4
    OR      R4, R3
    SEQ     R4, R1
    JUMP.NZ R4, _txBroadcast            ; The network's broadcast
    LD      R4, R1                      ; Off the network: the gateway
    XOR     R4, R3
    AND     R4, R2
    JUMP.Z  R4, _txHop
    GET     R1, _gateway
_txHop:
    LDI     R13, _txHopTo
    ST32    (R13), R1
    RCALL   _arpLookup
    JUMP.NZ R2, _txSend
    GET     R1, _txHopTo                ; Not known: ask, and drop this one
    RCALL   _arpRequest
    JUMP    _dropFromCore0
_txBroadcast:
    LD      R4, 0
    NOT     R4
    LDI     R5, 0xFFFF
_txSend:
    RCALL   _txHead
    FBRA.Z  R10, _txDone                ; The payload, in network order
_txWord:
    FIFO.R  R1, R9
    REV32   R1
    FIFO.W  R1, R8
    SUB     R10, 1
    BBRA.NZ R10, _txWord
_txDone:
    JUMP    _poll

; A Config: the address and ports words are skipped; the payload's first
; PmNetConfigBytes go into _config_words, any more are skipped, and a field
; it doesn't reach is 0. Then the board's addresses in network order, the
; ticks, a Status, and the gratuitous ARP.
_config:
    FIFO.R  R1, R9                      ; The address: not used
    FIFO.R  R1, R9                      ; The ports: not used
    SUB     R10, 2
    LDI     R13, _config_words
    LD      R6, PmNetConfigBytes / 4
_configClear:
    ST32    (R13), R0
    ADD     R13, 4
    SUB     R6, 1
    BBRA.NZ R6, _configClear
    LDI     R13, _config_words
    LD      R6, PmNetConfigBytes / 4
_configWord:
    FBRA.Z  R10, _configured_words
    FIFO.R  R1, R9
    SUB     R10, 1
    BBRA.Z  R6, _configWord             ; Past the layout: skipped
    ST32    (R13), R1
    ADD     R13, 4
    SUB     R6, 1
    BBRA    _configWord
_configured_words:
    ; The MAC first, and whether it is another than before (R7: 0 if not)
    GET     R6, _macA
    GET     R7, _macB
    GET     R1, _config_words + PmNetConfigMacLowOffset
    GET     R2, _config_words + PmNetConfigMacHighOffset
    LD      R3, R1
    OR      R3, R2
    JUMP.Z  R3, _configMacBuiltIn
    REV32   R1                          ; Bytes 0-3, the first in 31:24
    LDI     R13, _macA
    ST32    (R13), R1
    REV32   R2                          ; Bytes 4-5, in 15:0
    SHR16   R2
    LDI     R13, _macB
    ST32    (R13), R2
    JUMP    _configMacSet
_configMacBuiltIn:
    RCALL   _builtInMac
_configMacSet:
    GET     R1, _macA
    XOR     R6, R1
    GET     R1, _macB
    XOR     R7, R1
    OR      R7, R6
    GET     R1, _config_words + PmNetConfigMyIpOffset
    JUMP.Z  R1, _configDhcp
    REV32   R1
    LDI     R13, _myIp
    ST32    (R13), R1
    GET     R1, _config_words + PmNetConfigNetmaskOffset
    REV32   R1
    LDI     R13, _mask
    ST32    (R13), R1
    GET     R1, _config_words + PmNetConfigGatewayOffset
    REV32   R1
    LDI     R13, _gateway
    ST32    (R13), R1
    LDI     R13, _dhcpState             ; No DHCP
    ST32    (R13), R0
    JUMP    _ticks
; No address: DHCP, unless it already has one for this MAC. The first send is
; at the next tick.
_configDhcp:
    JUMP.NZ R7, _configDhcpStart
    GET     R1, _dhcpState
    SUB     R1, DhcpBound
    JUMP.Z  R1, _ticks
_configDhcpStart:
    RCALL   _dhcpOver
    LDI     R13, _dhcpMs
    ST32    (R13), R0

; The cycles between ticks: TickMs times the clock in kHz (the cycles in a
; ms), by adding, as the I/O core has no multiplier. The first tick comes a
; whole period after the Config. When core 0 wants no ticks, OwnTickMs.
_ticks:
    GET     R6, _config_words + PmNetConfigTickMsOffset
    FBRA.NZ R6, _ticksGiven
    LDI     R6, OwnTickMs
_ticksGiven:
    LDI     R13, _tickMs
    ST32    (R13), R6
    CPUINFO R2, CPUINFO_CLOCK_KHZ
    LD      R12, 0
_ticksAdd:
    ADD     R12, R2
    SUB     R6, 1
    BBRA.NZ R6, _ticksAdd
    LD      R11, R12

; A Status to core 0 (after the Config is marked as given): link up, the
; address in use, and the datagrams dropped since the last Status
_status:
    LDI     R13, _configured
    LD      R1, 1
    ST32    (R13), R1
    RCALL   _notify                     ; First, as for a datagram
    LDI     R1, PmNetStatusBytes | (PmNetKindStatus << PmNetKindShift)
    TO_CORE0 R1, _st1
_statusRest:
    LDI     R13, _statusDue
    ST32    (R13), R0
    LD      R1, 0                       ; No remote address
    TO_CORE0 R1, _st2
    TO_CORE0 R1, _st3                   ; No ports
    ; The link: the PHY's status (register 1) bit 2, read twice (it holds a
    ; drop until read); up without a PHY
    LD      R1, 1
    GET     R5, _phy
    LDI     R2, NoPhy
    SEQ     R2, R5
    JUMP.NZ R2, _stLink
    LD      R4, 1
    RCALL   _mdioRead
    LD      R4, 1
    RCALL   _mdioRead
    SHIFTR  R1, 2
    AND     R1, 1
_stLink:
    TO_CORE0 R1, _st4
    GET     R1, _myIp
    REV32   R1
    TO_CORE0 R1, _st5                   ; The address in use
    GET     R1, _dropped
    TO_CORE0 R1, _st6
    LDI     R13, _dropped
    ST32    (R13), R0
    ; The gratuitous ARP: the board's address, asked for by the board; and
    ; the gateway's MAC asked for now, before the first datagram for it
    GET     R1, _myIp
    JUMP.Z  R1, _poll
    RCALL   _arpRequest
    GET     R1, _gateway
    JUMP.Z  R1, _poll
    RCALL   _arpRequest
    JUMP    _poll

; ======================= DHCP (PM-734) =======================
; A Status core 0 didn't ask for: the address has changed. As a datagram, its
; header goes only if core 0's channel has room; otherwise at the next tick.
_statusAgain:
    LDI     R1, PmNetStatusBytes | (PmNetKindStatus << PmNetKindShift)
    FIFO.TRYW R1, R9
    JUMP.Z  R14, _poll
    RCALL   _notify
    JUMP    _statusRest

; A second has passed (_dhcpMs is below 0)
_dhcpSecond:
    LDI     R2, 1000
    ADD     R1, R2
    ST32    (R13), R1
    GET     R5, _dhcpState
    JUMP.Z  R5, _tickStatus
    LD      R1, R5
    SUB     R1, DhcpBound
    FBRA.NZ R1, _dhcpCount
    GET     R1, _dhcpLeft               ; The address's time
    SUB     R1, 1
    ST32    (R13), R1
    FBRA.NZ R1, _dhcpCount
    RCALL   _dhcpOver                   ; It has ended
    JUMP    _tickStatus
_dhcpCount:
    GET     R1, _dhcpWait               ; Time to send?
    SUB     R1, 1
    ST32    (R13), R1
    JUMP.NZ R1, _tickStatus
    LD      R1, R5
    SUB     R1, DhcpBound
    FBRA.NZ R1, _dhcpWaitMore
    GET     R1, _dhcpLeft               ; Bound: again after half of what is
    SHIFTR  R1, 1                       ; left
    JUMP.NZ R1, _dhcpWaitSet
    LD      R1, 1
    FBRA    _dhcpWaitSet
_dhcpWaitMore:
    SUB     R5, DhcpRequest             ; A REQUEST no one answers: over again
    FBRA.NZ R5, _dhcpWaitDouble
    GET     R1, _dhcpTriesLeft
    SUB     R1, 1
    ST32    (R13), R1
    FBRA.NZ R1, _dhcpWaitDouble
    LD      R1, DhcpDiscover
    LDI     R13, _dhcpState
    ST32    (R13), R1
_dhcpWaitDouble:
    GET     R1, _dhcpInterval           ; This wait, and twice it next time
    LD      R2, R1
    SHIFTL  R2, 1
    LDI     R3, DhcpLongestWait + 1
    LD      R4, R2
    SLT     R4, R3
    FBRA.Z  R4, _dhcpWaitSet
    ST32    (R13), R2
_dhcpWaitSet:
    LDI     R13, _dhcpWait
    ST32    (R13), R1

; Sends a DISCOVER, or a REQUEST: for the address offered, or, when bound,
; for more time (from the address, so it goes in ciaddr; to every server)
_dhcpSend:
    LDI     R1, DhcpBytes
    LDI     R13, _txBytes
    ST32    (R13), R1
    LD      R4, 0
    NOT     R4
    LDI     R13, _txTo
    ST32    (R13), R4
    LOAD32  R1, DhcpPorts
    LDI     R13, _txPorts
    ST32    (R13), R1
    LDI     R5, 0xFFFF
    RCALL   _txHead
    LOAD32  R1, 0x01010600              ; A request, Ethernet, 6-byte MACs
    FIFO.W  R1, R8
    GET     R1, _dhcpXid
    FIFO.W  R1, R8
    FIFO.W  R0, R8                      ; secs, flags
    GET     R1, _myIp                   ; ciaddr: 0 until it is bound
    FIFO.W  R1, R8
    FIFO.W  R0, R8                      ; yiaddr, siaddr, giaddr
    FIFO.W  R0, R8
    FIFO.W  R0, R8
    GET     R1, _macA                   ; chaddr
    FIFO.W  R1, R8
    GET     R1, _macB
    SHL16   R1
    FIFO.W  R1, R8
    LDI     R3, DhcpFixedWords - 10     ; The rest of it, sname and file: 0
_dhcpZeros:
    FIFO.W  R0, R8
    SUB     R3, 1
    BBRA.NZ R3, _dhcpZeros
    LOAD32  R1, DhcpMagic
    FIFO.W  R1, R8
    GET     R5, _dhcpState              ; 53: the kind, 1 DISCOVER, 3 REQUEST
    LOAD32  R1, 0x35010137
    LD      R2, R5
    SUB     R2, DhcpDiscover
    FBRA.Z  R2, _dhcpKind
    LOAD32  R1, 0x35010337
_dhcpKind:
    FIFO.W  R1, R8
    LDI     R13, _dhcpOptions
    LD      R3, 4
_dhcpOption:
    LD32    R1, (R13)
    FIFO.W  R1, R8
    ADD     R13, 4
    SUB     R3, 1
    BBRA.NZ R3, _dhcpOption
    LD      R3, 9                       ; Zeros after the end
    SUB     R5, DhcpRequest
    JUMP.NZ R5, _dhcpEnd
    LDI     R1, 0x3204                  ; 50: the address asked for
    FIFO.W  R1, R8
    GET     R1, _dhcpOffered
    FIFO.W  R1, R8
    LDI     R1, 0x3604                  ; 54: the server that offered it
    FIFO.W  R1, R8
    GET     R1, _dhcpServer
    FIFO.W  R1, R8
    LD      R3, 5
_dhcpEnd:
    LDI     R1, 0xFF00                  ; 255: the end
    SHL16   R1
    FIFO.W  R1, R8
_dhcpPad:
    FIFO.W  R0, R8
    SUB     R3, 1
    BBRA.NZ R3, _dhcpPad
    JUMP    _poll

; A datagram to port 68: the payload's words start here (R10 left)
_dhcpIn:
    GET     R6, _rx + 40                ; The UDP length
    SHR16   R6
    LD      R1, R6
    LDI     R2, 8 + DhcpFixedWords * 4 + 1
    SLT     R1, R2
    JUMP.NZ R1, _discard                ; No options: BOOTP
    SUB     R6, 8
    LD      R1, R6
    ADD     R1, 3
    SHIFTR  R1, 2
    LD      R2, R10
    SLT     R2, R1
    JUMP.NZ R2, _discard                ; More than the frame has
    LDI     R3, DhcpFixedWords
    SUB     R10, R3
    LDI     R2, DhcpFixedWords * 4
    SUB     R6, R2                      ; R6: the options' bytes
    LDI     R13, _dhcpRx                ; Keeps the first 9 words, and the
    LD      R2, 9                       ; last (the magic) in R7
_dhcpFixed:
    FIFO.R  R7, R8
    FBRA.Z  R2, _dhcpFixedNext
    ST32    (R13), R7
    ADD     R13, 4
    SUB     R2, 1
_dhcpFixedNext:
    SUB     R3, 1
    BBRA.NZ R3, _dhcpFixed
    ; An answer to the board's own message?
    LOAD32  R1, DhcpMagic
    XOR     R7, R1
    GET     R1, _dhcpRx                 ; op: 2, a reply
    SHR16   R1
    SHIFTR  R1, 8
    LD      R2, 2
    XOR     R1, R2
    OR      R7, R1
    GET     R1, _dhcpRx + 4
    GET     R2, _dhcpXid
    XOR     R1, R2
    OR      R7, R1
    GET     R1, _dhcpRx + 28
    GET     R2, _macA
    XOR     R1, R2
    OR      R7, R1
    GET     R1, _dhcpRx + 32
    SHR16   R1
    GET     R2, _macB
    XOR     R1, R2
    OR      R7, R1
    JUMP.NZ R7, _discard
    ; Its options: R4, R5 the word being read and its bytes left
    LDI     R13, _optKind
    LD      R3, 5
_optClear:
    ST32    (R13), R0
    ADD     R13, 4
    SUB     R3, 1
    BBRA.NZ R3, _optClear
    LD      R5, 0
_opt:
    RCALL   _optByte
    JUMP.Z  R1, _opt                    ; Padding
    LD      R2, R1
    LDI     R3, 0xFF
    SEQ     R2, R3
    JUMP.NZ R2, _optsDone
    LD      R7, R1                      ; R7: its code
    RCALL   _optByte
    LD      R3, R1                      ; R3: its bytes
    LD      R2, 0                       ; R2: its first 4
    LD      R15, 4
_optValue:
    FBRA.Z  R3, _optKeep
    RCALL   _optByte
    SUB     R3, 1
    BBRA.Z  R15, _optValue
    SHIFTL  R2, 8
    OR      R2, R1
    SUB     R15, 1
    BBRA    _optValue
.macro OPTION code, label
    LD      R1, R7
    LDI     R13, %code
    SEQ     R1, R13
    LDI     R13, %label
    JUMP.NZ R1, _optStore
.endmacro
_optKeep:
    OPTION  53, _optKind
    OPTION  1, _optMask
    OPTION  3, _optRouter
    OPTION  51, _optLease
    OPTION  54, _optServer
    JUMP    _opt
_optStore:
    ST32    (R13), R2
    JUMP    _opt
_optsDone:
    FBRA.Z  R10, _dhcpAnswer            ; The rest of the frame
    FIFO.R  R1, R8
    SUB     R10, 1
    BBRA    _optsDone
_dhcpAnswer:
    GET     R7, _dhcpState
    GET     R6, _optKind
    GET     R5, _optServer
    GET     R4, _dhcpRx + 16            ; yiaddr
    LD      R1, R6
    SUB     R1, 5
    JUMP.Z  R1, _dhcpAck
    LD      R1, R6
    SUB     R1, 6
    JUMP.Z  R1, _dhcpNak
    SUB     R6, 2                       ; An OFFER: the first is taken
    JUMP.NZ R6, _poll
    SUB     R7, DhcpDiscover
    JUMP.NZ R7, _poll
    JUMP.Z  R4, _poll
    LDI     R13, _dhcpOffered
    ST32    (R13), R4
    LDI     R13, _dhcpServer
    ST32    (R13), R5
    LD      R1, DhcpRequest
    LDI     R13, _dhcpState
    ST32    (R13), R1
    LD      R1, DhcpTries
    LDI     R13, _dhcpTriesLeft
    ST32    (R13), R1
    LD      R1, 2
    LDI     R13, _dhcpWait
    ST32    (R13), R1
    LDI     R13, _dhcpInterval
    ST32    (R13), R1
    JUMP    _dhcpSend

; Refused, by the server the address is from: over again
_dhcpNak:
    SUB     R7, DhcpDiscover
    JUMP.Z  R7, _poll
    GET     R1, _dhcpServer
    SEQ     R1, R5
    JUMP.Z  R1, _poll
    RCALL   _dhcpOver
    JUMP    _tickStatus

; The address is the board's, for _optLease seconds
_dhcpAck:
    SUB     R7, DhcpDiscover
    JUMP.Z  R7, _poll
    JUMP.Z  R4, _poll
    LDI     R13, _dhcpServer
    ST32    (R13), R5
    GET     R1, _optLease
    FBRA.NZ R1, _dhcpLeaseSet
    LDI     R1, DhcpDefaultLease
_dhcpLeaseSet:
    LDI     R13, _dhcpLeft
    ST32    (R13), R1
    SHIFTR  R1, 1                       ; Asked for again from half of it on
    FBRA.NZ R1, _dhcpHalf
    LD      R1, 1
_dhcpHalf:
    LDI     R13, _dhcpWait
    ST32    (R13), R1
    LD      R1, DhcpBound
    LDI     R13, _dhcpState
    ST32    (R13), R1
    GET     R1, _optMask
    FBRA.NZ R1, _dhcpMaskSet
    LDI     R1, 0xFF                    ; None given: 255.255.255.0
    NOT     R1
_dhcpMaskSet:
    LDI     R13, _mask
    ST32    (R13), R1
    GET     R1, _optRouter
    LDI     R13, _gateway
    ST32    (R13), R1
    GET     R1, _myIp
    ST32    (R13), R4
    SEQ     R1, R4
    JUMP.NZ R1, _poll                   ; The same address: core 0 has it
    LD      R1, 1                       ; Another: a Status, and the ARPs
    LDI     R13, _statusDue
    ST32    (R13), R1
    JUMP    _tickStatus

; ======================= Subroutines =======================
; DHCP starts over, with no address and a new number for its messages: a
; DISCOVER at the next second. Core 0 is told if there was an address.
; Changes R1, R2, R13.
_dhcpOver:
    GET     R1, _myIp
    ST32    (R13), R0
    FBRA.Z  R1, _doNone
    LD      R1, 1
    LDI     R13, _statusDue
    ST32    (R13), R1
_doNone:
    LDI     R13, _mask
    ST32    (R13), R0
    LDI     R13, _gateway
    ST32    (R13), R0
    GET     R1, _dhcpXid
    LDI     R2, 0xFFFF
    AND     R1, R2
    ADD     R1, 1
    AND     R1, R2
    GET     R2, _macB
    SHL16   R2
    OR      R1, R2
    LDI     R13, _dhcpXid
    ST32    (R13), R1
    LD      R1, 1
    LDI     R13, _dhcpWait
    ST32    (R13), R1
    LDI     R13, _dhcpInterval
    ST32    (R13), R1
    LD      R1, DhcpDiscover
    LDI     R13, _dhcpState
    ST32    (R13), R1
    RRET

; R1 = the next byte of the options, or 255 after the last (R4 the word
; being read, R5 its bytes left, R6 all the bytes left). Changes nothing else.
_optByte:
    FBRA.NZ R6, _obMore
    LDI     R1, 0xFF
    RRET
_obMore:
    FBRA.NZ R5, _obTake
    FIFO.R  R4, R8
    SUB     R10, 1
    LD      R5, 4
_obTake:
    LD      R1, R4
    SHR16   R1
    SHIFTR  R1, 8
    SHIFTL  R4, 8
    SUB     R5, 1
    SUB     R6, 1
    RRET

; The headers of a datagram of _txBytes bytes to _txTo (its MAC in R4, R5:
; bytes 0-3, 4-5), with the ports _txPorts. The payload follows. Changes
; R1-R7, R13.
_txHead:
    GET     R6, _txBytes
    LDI     R1, 42                      ; The frame's length
    ADD     R1, R6
    FIFO.W  R1, R8
    LD      R1, R4                      ; w0: 0 0, its MAC 0-1
    SHR16   R1
    FIFO.W  R1, R8
    LD      R1, R4                      ; w1: its MAC 2-5
    SHL16   R1
    OR      R1, R5
    FIFO.W  R1, R8
    GET     R1, _macA                   ; w2, w3: the board's MAC, IPv4
    FIFO.W  R1, R8
    GET     R1, _macB
    SHL16   R1
    LDI     R2, 0x0800
    OR      R1, R2
    FIFO.W  R1, R8
    LDI     R2, 28                      ; The IP length: headers and payload
    ADD     R2, R6
    ; The header's checksum: 0x4500 + the length + 0x4000 (don't fragment)
    ; + 0x4011 (TTL 64, UDP) + the addresses' halves, folded and inverted
    LDI     R3, 0xC511
    ADD     R3, R2
    GET     R4, _myIp
    LD      R1, R4
    SHR16   R1
    ADD     R3, R1
    LDI     R5, 0xFFFF
    LD      R1, R4
    AND     R1, R5
    ADD     R3, R1
    GET     R7, _txTo
    LD      R1, R7
    SHR16   R1
    ADD     R3, R1
    LD      R1, R7
    AND     R1, R5
    ADD     R3, R1
    LD      R1, R3
    SHR16   R1
    AND     R3, R5
    ADD     R3, R1
    LD      R1, R3
    SHR16   R1
    AND     R3, R5
    ADD     R3, R1
    NOT     R3
    AND     R3, R5
    LDI     R1, 0x4500                  ; w4: 45 00, the length
    SHL16   R1
    OR      R1, R2
    FIFO.W  R1, R8
    LDI     R1, 0x4000                  ; w5: id 0, don't fragment
    FIFO.W  R1, R8
    LDI     R1, 0x4011                  ; w6: TTL 64, UDP, the checksum
    SHL16   R1
    OR      R1, R3
    FIFO.W  R1, R8
    FIFO.W  R4, R8                      ; w7: from the board
    FIFO.W  R7, R8                      ; w8: to
    GET     R1, _txPorts                ; w9: the local port, the remote
    LD      R2, R1
    SHR16   R2
    FBRA.NZ R2, _txPortsSet
    LDI     R2, DefaultLocalPort
    SHL16   R2
    OR      R1, R2
_txPortsSet:
    FIFO.W  R1, R8
    LD      R1, R6                      ; w10: the UDP length, no checksum
    ADD     R1, 8
    SHL16   R1
    FIFO.W  R1, R8
    RRET

; Core 0: a message is coming on its channel (_notify), or the kind in R1
; (_notifyKind). MBOX names core 0 and the vector itself. Changes R1, R2.
_notify:
    LD      R1, PmNotifyKindDatagram
_notifyKind:
    LDI     R2, PmVectorNotify << 8     ; Core 0 in bits 7:0
    MBOX    R1, R2
    RRET

; An MDIO read (_mdioRead) of register R4 of PHY R5, or a write (_mdioWrite)
; of R6 to it: R1 = the data read (bits 15:0). Waits while the port is busy.
; Changes R1, R2, R3.
_mdioRead:
    LD      R1, 2
    FBRA    _mdioGo
_mdioWrite:
    LD      R1, 1
_mdioGo:
    SHIFTL  R1, 5                       ; The operation, the PHY, the
    OR      R1, R5                      ; register, in bits 31:20
    SHIFTL  R1, 5
    OR      R1, R4
    SHIFTL  R1, 10
    SHIFTL  R1, 10
    LDI     R2, 0xFFFF
    LD      R3, R6
    AND     R3, R2
    OR      R1, R3                      ; The data (a read ignores it)
    LD      R2, IoMdioChannel
    FIFO.W  R1, R2
    LD      R0, R0                      ; (the port takes it, then is busy)
    LD      R0, R0
_mdioWait:
    FIFO.STAT R1, R2
    LD      R3, R1
    SHIFTR  R3, 15                      ; Bit 31: busy
    SHIFTR  R3, 15
    SHIFTR  R3, 1
    BBRA.NZ R3, _mdioWait
    LDI     R3, 0xFFFF
    AND     R1, R3
    RRET

; Changes R1, R13
_countDropped:
    GET     R1, _dropped
    ADD     R1, 1
    ST32    (R13), R1
    RRET

; The built-in MAC into _macA, _macB. Changes R1, R2, R13.
_builtInMac:
    LDI     R1, BuiltInMacA
    SHL16   R1
    LDI     R2, BuiltInMacALow
    OR      R1, R2
    LDI     R13, _macA
    ST32    (R13), R1
    LDI     R1, BuiltInMacB
    LDI     R13, _macB
    ST32    (R13), R1
    RRET

; Caches R1 (an address; 0 is not cached) at the MAC R4 (bytes 0-3), R5
; (bytes 4-5): its entry if it has one, otherwise the oldest. Changes R2, R3,
; R7, R13.
_arpStore:
    FBRA.NZ R1, _asStart
    RRET
_asStart:
    LDI     R13, _arp
    LD      R3, ArpEntries
_asFind:
    LD32    R2, (R13)
    SEQ     R2, R1
    FBRA.Z  R2, _asNext
    FBRA    _asHere                     ; Its entry
_asNext:
    ADD     R13, 12
    SUB     R3, 1
    BBRA.NZ R3, _asFind
    LDI     R2, _arpNext                ; Not there: the oldest entry
    LD32    R3, (R2)
    LD      R13, R3                     ; Its offset: 12 times its number
    SHIFTL  R13, 3
    LD      R7, R3
    SHIFTL  R7, 2
    ADD     R13, R7
    LDI     R7, _arp
    ADD     R13, R7
    ADD     R3, 1
    AND     R3, ArpEntries - 1
    ST32    (R2), R3
_asHere:
    ST32    (R13), R1
    ADD     R13, 4
    ST32    (R13), R4
    ADD     R13, 4
    ST32    (R13), R5
    RRET

; The MAC of R1 (an address): R2 = 1 and R4, R5 (bytes 0-3, 4-5) when cached,
; R2 = 0 when not. Changes R3, R13.
_arpLookup:
    LDI     R13, _arp
    LD      R3, ArpEntries
_alFind:
    LD32    R2, (R13)
    SEQ     R2, R1
    FBRA.NZ R2, _alHit
    ADD     R13, 12
    SUB     R3, 1
    BBRA.NZ R3, _alFind
    LD      R2, 0
    RRET
_alHit:
    ADD     R13, 4
    LD32    R4, (R13)
    ADD     R13, 4
    LD32    R5, (R13)
    RRET

; An ARP request for R1 (an address), from the board, to every MAC. Changes
; R2, R3, R13.
_arpRequest:
    LDI     R2, 42
    FIFO.W  R2, R8
    LDI     R2, 0xFFFF                  ; w0: 0 0 ff ff
    FIFO.W  R2, R8
    LD      R2, 0                       ; w1: ff ff ff ff
    NOT     R2
    FIFO.W  R2, R8
    GET     R2, _macA                   ; w2: the board's MAC 0-3
    FIFO.W  R2, R8
    GET     R3, _macB                   ; w3: its MAC 4-5, ARP
    LD      R2, R3
    SHL16   R2
    LDI     R13, 0x0806
    OR      R2, R13
    FIFO.W  R2, R8
    LDI     R2, 0x0001                  ; w4: Ethernet, IPv4
    SHL16   R2
    LDI     R13, 0x0800
    OR      R2, R13
    FIFO.W  R2, R8
    LDI     R2, 0x0604                  ; w5: a request
    SHL16   R2
    OR      R2, 1
    FIFO.W  R2, R8
    GET     R2, _macA                   ; w6: the board's MAC 0-3
    FIFO.W  R2, R8
    SHL16   R3                          ; w7: its MAC 4-5, its address 0-1
    GET     R2, _myIp
    SHR16   R2
    OR      R3, R2
    FIFO.W  R3, R8
    GET     R2, _myIp                   ; w8: its address 2-3, 0 0
    SHL16   R2
    FIFO.W  R2, R8
    FIFO.W  R0, R8                      ; w9: 0
    FIFO.W  R1, R8                      ; w10: the address asked for
    RRET

    .align  4
; The board's addresses, as the last Config gave them (the PmNetConfig layout)
_config_words:
    .word   0, 0, 0, 0, 0, 0
; The same in network order (the first byte in 31:24), and the MAC
_myIp:
    .word   0
_mask:
    .word   0
_gateway:
    .word   0
_macA:
    .word   0                           ; Bytes 0-3
_macB:
    .word   0                           ; Bytes 4-5, in 15:0
; Datagrams dropped since the last Status
_dropped:
    .word   0
; 1 once core 0 has sent a Config
_configured:
    .word   0
; The ms between ticks, and what is left of DHCP's second
_tickMs:
    .word   0
_dhcpMs:
    .word   0
; 1: core 0 is to be sent a Status
_statusDue:
    .word   0
; DHCP: its state; the number in its messages (the MAC's bytes 4-5, then a
; count); the seconds to the next send, and the wait after that; the sends
; left; the address offered and the server; the seconds left of the address
_dhcpState:
    .word   0
_dhcpXid:
    .word   0
_dhcpWait:
    .word   0
_dhcpInterval:
    .word   0
_dhcpTriesLeft:
    .word   0
_dhcpOffered:
    .word   0
_dhcpServer:
    .word   0
_dhcpLeft:
    .word   0
; An answer's first 9 words (op, xid, secs, ciaddr, yiaddr, siaddr, giaddr,
; the MAC), and its options
_dhcpRx:
    .word   0, 0, 0, 0, 0, 0, 0, 0, 0
_optKind:
    .word   0
_optMask:
    .word   0
_optRouter:
    .word   0
_optLease:
    .word   0
_optServer:
    .word   0
; The options after the kind, from the length of 55 on: it wants the mask
; and the router; 12, the name a router may show: "particleman"
_dhcpOptions:
    .word   0x0201030C, 0x0B706172, 0x7469636C, 0x656D616E
; The PHY's MDIO address (NoPhy: none)
_phy:
    .word   0
; The ARP cache: ArpEntries of an address, the MAC's bytes 0-3, 4-5; and the
; entry to replace next
_arp:
    .word   0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
_arpNext:
    .word   0
; A frame from the MAC: its length, and its first HeadWords words
_rxLen:
    .word   0
_rx:
    .word   0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
; A datagram from core 0: its bytes, its address, its ports, the next hop
_txBytes:
    .word   0
_txTo:
    .word   0
_txPorts:
    .word   0
_txHopTo:
    .word   0
