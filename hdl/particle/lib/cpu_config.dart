// =============================================================================
// File: hdl/particle/lib/cpu_config.dart
// Architecture: Particle 32-bit RISC
// Description: Parameterized core configuration supporting dual UARTs,
//              optional execution units, and memory boundaries.
// =============================================================================

class CpuConfig {
  /// Base address for direct stride exception table (Default: 0x00000100)
  final int trapTableBase;

  /// Stride size in bytes per trap vector slot (Default: 16 bytes, 8 instructions)
  final int trapStrideBytes;

  /// Number of point-to-point streaming FIFO channels (Default: 4)
  final int fifoChannels;

  /// Maximum depth per FIFO channel in 32-bit words (Default: 256)
  final int fifoDepth;

  /// Hardware Core ID for multi-core topologies (Default: 0)
  final int coreId;

  // ---------------- Missing MR4 Hardware Configuration Options ----------------

  /// Enable the DSP multiplier hardware (2 cycles) (if false, traps to soft emulation)
  final bool enableMultiplier;

  /// Enable the 2-word (32-bit) XTRA escape prefix (0xF0). Default: false.
  final bool enableXtra;

  /// Enable full IEEE 754 binary32 FPU32 (fam=000, F0-F15, FPCSR).
  /// Requires [enableXtra]. Default: false.
  final bool enableFpu32;

  /// Enable FMADD.S / FMSUB.S hardware (deferred until Pano G2 measurement;
  /// FPU-4). Requires [enableFpu32]. Default: false.
  final bool enableFpu32Fma;

  /// Enable multi-cycle non-restoring divider hardware (if false, traps to soft emulation)
  final bool enableDivider;

  /// The pointer modes: loads and stores that pre/post increment or
  /// decrement their pointer register. When false they trap as illegal
  /// (vector 15). Default: true.
  final bool enablePointerModes;

  /// Byte and halfword loads and stores (LD8, ST8, LD16, ST16 in every
  /// mode). When false they trap as illegal (vector 15). Default: true.
  final bool enableSubword;

  /// Taking MBOX traps from other cores. When false an incoming MBOX strobe
  /// is ignored (the core can still send one). Default: true.
  final bool enableMboxReceive;

  /// The shadow register bank (S1-S15). When false XCHG, XCHGALL and
  /// XCHGMOST trap as illegal (vector 15) and the register file has no
  /// second bank. Default: true.
  final bool enableShadowBank;

  /// The 2-word PC-relative instructions (item 13): BRA, BRA.Z/NZ/N/P,
  /// RJUMP disp16, BEQ, BNE and LEA. When false they trap as illegal
  /// (vector 15), and code for the core is assembled with pasm's
  /// --no-long-branches. Default: true.
  final bool enableLongBranches;

  /// The immediate BEXTR and SBEXTR (2 words: the field's position, length
  /// and sign in the second, from a source register that isn't changed).
  /// When false they trap as illegal (vector 15). Default: true.
  final bool enableImmBextr;

  /// WAIT (sleep until an MBOX is pending) and HALT (sleep until reset), and
  /// the core's waiting and halted outputs. When false they trap as illegal
  /// (vector 15). Default: true.
  final bool enableWaitHalt;

  /// The instruction after a load (or TAS or MUL) may run in the cycle the
  /// load's data is written, when it doesn't read or write the load's
  /// register: the register file gets a second LUT RAM write port
  /// (two LUT RAM banks), so it needs [enableShadowBank] false. Without it
  /// that cycle is a bubble. Default: false.
  final bool enableLoadOverlap;

  /// Fetch reads two halfwords a cycle (row 26 of road_to_ghz.md): the
  /// memory's port A also gives the next halfword (memPortARDataNext, from
  /// ParticleBlockRamTdp's wideA), so a 2-word instruction (LDI, LDIS, LEA,
  /// the long branches, immediate BEXTR) leaves no bubble behind it. The
  /// core then needs memPortARDataNext, and gives bank 0's address
  /// (memPortABank0Addr, the memory's addrA0). Default: false.
  final bool enableWideFetch;

  /// The core has a memWait input (ParticleMan, PM-709): while it is high
  /// the core holds every register (its pipeline, the register file's
  /// writes, the multiplier's and the divider's state) and holds off what
  /// its outputs do (loads and stores, FIFO pushes and pops, MBOX sends),
  /// so a memory that can't answer yet (a cache missing) makes it wait. The
  /// memory answers the access the core made at the last clock edge where
  /// memWait was low. An MBOX that arrives meanwhile is still remembered.
  /// Default: false (no such input; the core is as it always was).
  final bool enableMemWait;

  /// On-chip tightly-coupled BRAM size in bytes (Default: 64 KB)
  final int tcmSizeBytes;

  /// ParticleGhzCore only (road_to_ghz.md step B): the size of its
  /// instruction memory in bytes, a power of two. It holds addresses 0 to
  /// imemBytes - 1, and the instruction window, where code can be fetched
  /// from, is trapTableBase to imemBytes - 1: a fetch outside it takes
  /// vector 14, and loads and stores inside it reach the instruction memory
  /// (more slowly). The data memory holds the rest, up to tcmSizeBytes.
  /// Default: 4096 (one fakeram45_1024x32).
  final int imemBytes;

  /// ParticleGhzCore only (road_to_ghz.md row 36): the cycles a memory read
  /// takes, 2 or 3. With 2 the read data comes out of the SRAM and is used
  /// in the same cycle (decoded into the fetch queue, aligned and forwarded
  /// to EX); with 3 it is registered first, so the SRAM's clock-to-output
  /// time has a cycle to itself, at a cycle more after a taken transfer and
  /// for a load used at once. Default: 2.
  final int memReadCycles;

  /// ParticleGhzCore only (road_to_ghz.md step C, 582): the branch target
  /// buffer's entries, 0 (none) or a power of two (16). With it fetch
  /// follows predicted-taken branches and jumps without bubbles, and an
  /// 8-entry return stack predicts returns (JMP R14, R0). Default: 0.
  final int btbEntries;

  /// ParticleGhzCore only (road_to_ghz.md step D1, 585): the cycles the SRAM
  /// itself has for a read, 1 or 2. With 2 (reads in three cycles only) each
  /// memory is two banks, even and odd words, and a read's data is used
  /// only in the second cycle after the clock edge that started it (a
  /// multicycle path in constraint.sdc): a bank isn't accessed in the
  /// cycle after an access, so the core waits a cycle when a fetch or a
  /// load or store finds its bank just used. On IHP SG13G2 each memory is
  /// then two RM_IHPSG13_1P_256x64 (a 3.3 ns read, against the 1024x16's
  /// 4.5). Default: 1.
  final int sramCycles;

  /// ParticleGhzCore / ParticleGhzTop only (road_to_ghz.md row 43):
  /// decoupled SRAM clock divider (1 = disabled, or 2, 3, 4). When >= 2,
  /// ParticleSramDivClock drives SRAM macros on sram_clk_q = clk / sramDiv
  /// behind ParticleMulticycleSram and a coherent 16-word flop L0 buffer
  /// on imem. Default: 1.
  final int sramDiv;

  /// ParticleGhzCore only: the deep core's pipeline instead (step D,
  /// 587c-589; Documentation/deep_core.md), the same ports and ISA, the
  /// stages laid out for about 1 ns of logic each at 130 nm. Default: false.
  final bool deepCore;

  /// ParticleGhzCore only: its adders as Kogge-Stone modules of their own
  /// (ks_adder.dart), which synthesis can keep apart and map alone (592c;
  /// the deep core's always are). Mapped with the whole core, ABC lets every
  /// path but the deepest grow toward it to save area. Default: false.
  final bool ksAdders;

  /// Base address for shared MMIO / external memory bus window
  final int mmioBaseAddr;

  // ---------------- Dual UART Peripheral Configuration ----------------

  /// Enable onboard ULX3S fixed 3 Mbps FTDI UART
  final bool enableUlx3sFtdiUart;

  /// FIFO channel mapped to the 3 Mbps FTDI UART (Convention: Channel 0)
  final int ulx3sUartFifoChannel;

  /// The core's clock in Hz: what CPUINFO CLOCK_KHZ reports (in kHz), and
  /// what board designs work their UART baud divisors out from
  final int systemClockHz;

  /// Enable arbitrary-baud auxiliary UART routed to external GPIO / PMOD headers
  final bool enableAuxGpioUart;

  /// FIFO channel mapped to auxiliary GPIO UART (Convention: Channel 1)
  final int auxUartFifoChannel;

  /// Default baud rate for the auxiliary UART (e.g. 115200)
  final int auxUartDefaultBaud;

  /// The number of cores in the system the core is in, counted up to the
  /// highest core number: what CPUINFO COUNTS reports in bits 23:16. 0: not
  /// said (PM-739).
  final int systemCores;

  const CpuConfig({
    this.trapTableBase = 0x00000100,
    this.trapStrideBytes = 16,
    this.fifoChannels = 4,
    this.fifoDepth = 256,
    this.coreId = 0,
    this.enableMultiplier = true,
    this.enableXtra = false,
    this.enableFpu32 = false,
    this.enableFpu32Fma = false,
    this.enableDivider = true,
    this.enablePointerModes = true,
    this.enableSubword = true,
    this.enableMboxReceive = true,
    this.enableShadowBank = true,
    this.enableLongBranches = true,
    this.enableImmBextr = true,
    this.enableWaitHalt = true,
    this.enableLoadOverlap = false,
    this.enableWideFetch = false,
    this.enableMemWait = false,
    this.tcmSizeBytes = 65536,
    this.imemBytes = 4096,
    this.memReadCycles = 2,
    this.btbEntries = 0,
    this.sramCycles = 1,
    this.sramDiv = 1,
    this.deepCore = false,
    this.ksAdders = false,
    this.mmioBaseAddr = 0xF0000000,
    this.enableUlx3sFtdiUart = true,
    this.ulx3sUartFifoChannel = 0,
    this.systemClockHz = 25000000,
    this.systemCores = 0,
    this.enableAuxGpioUart = true,
    this.auxUartFifoChannel = 1,
    this.auxUartDefaultBaud = 115200,
  });

  /// This configuration with its clock [hz] (systemClockHz): what the core
  /// reports in CPUINFO CLOCK_KHZ, so it should be the clock it runs at.
  CpuConfig withClockHz(int hz) => _copy(systemClockHz: hz);

  /// The same with ParticleGhzCore's instruction memory [bytes] long.
  CpuConfig withImemBytes(int bytes) => _copy(imemBytes: bytes);

  /// The same with the local (data) memory [bytes] long.
  CpuConfig withTcmSizeBytes(int bytes) => _copy(tcmSizeBytes: bytes);

  /// The same with ParticleGhzCore's reads taking [cycles] (2 or 3).
  CpuConfig withMemReadCycles(int cycles) => _copy(memReadCycles: cycles);

  /// The same with ParticleGhzCore's branch target buffer [entries] long.
  CpuConfig withBtbEntries(int entries) => _copy(btbEntries: entries);

  /// The same with ParticleGhzCore's SRAM reads given [cycles] (1 or 2).
  CpuConfig withSramCycles(int cycles) => _copy(sramCycles: cycles);

  /// The same with decoupled SRAM clock divider [div] (1, 2, 3, or 4).
  CpuConfig withSramDiv(int div) => _copy(sramDiv: div);

  /// The same with ParticleGhzCore's deep pipeline (or not).
  CpuConfig withDeepCore([bool deep = true]) => _copy(deepCore: deep);

  /// The same with ParticleGhzCore's adders as Kogge-Stone modules (or not).
  CpuConfig withKsAdders([bool ks = true]) => _copy(ksAdders: ks);

  /// The same with a memWait input (or not): see [enableMemWait].
  CpuConfig withMemWait([bool wait = true]) => _copy(enableMemWait: wait);

  CpuConfig _copy(
          {int? systemClockHz,
          int? imemBytes,
          int? tcmSizeBytes,
          int? memReadCycles,
          int? btbEntries,
          int? sramCycles,
          int? sramDiv,
          bool? deepCore,
          bool? ksAdders,
          bool? enableMemWait}) =>
      CpuConfig(
        trapTableBase: trapTableBase,
        trapStrideBytes: trapStrideBytes,
        fifoChannels: fifoChannels,
        fifoDepth: fifoDepth,
        coreId: coreId,
        enableMultiplier: enableMultiplier,
        enableXtra: enableXtra,
        enableFpu32: enableFpu32,
        enableFpu32Fma: enableFpu32Fma,
        enableDivider: enableDivider,
        enablePointerModes: enablePointerModes,
        enableSubword: enableSubword,
        enableMboxReceive: enableMboxReceive,
        enableShadowBank: enableShadowBank,
        enableLongBranches: enableLongBranches,
        enableImmBextr: enableImmBextr,
        enableWaitHalt: enableWaitHalt,
        enableLoadOverlap: enableLoadOverlap,
        enableWideFetch: enableWideFetch,
        enableMemWait: enableMemWait ?? this.enableMemWait,
        tcmSizeBytes: tcmSizeBytes ?? this.tcmSizeBytes,
        imemBytes: imemBytes ?? this.imemBytes,
        memReadCycles: memReadCycles ?? this.memReadCycles,
        btbEntries: btbEntries ?? this.btbEntries,
        sramCycles: sramCycles ?? this.sramCycles,
        sramDiv: sramDiv ?? this.sramDiv,
        deepCore: deepCore ?? this.deepCore,
        ksAdders: ksAdders ?? this.ksAdders,
        mmioBaseAddr: mmioBaseAddr,
        enableUlx3sFtdiUart: enableUlx3sFtdiUart,
        ulx3sUartFifoChannel: ulx3sUartFifoChannel,
        systemClockHz: systemClockHz ?? this.systemClockHz,
        systemCores: systemCores,
        enableAuxGpioUart: enableAuxGpioUart,
        auxUartFifoChannel: auxUartFifoChannel,
        auxUartDefaultBaud: auxUartDefaultBaud,
      );

  /// CPUINFO COUNTS: the FIFO channels in bits 7:0, log2 of the FIFO depth
  /// in 15:8 (0 without FIFOs), the system's cores in 23:16 (0: not said).
  int get cpuinfoCounts {
    final depthLog2 = fifoDepth <= 1 ? 0 : (fifoDepth - 1).bitLength;
    return (fifoChannels & 0xFF) | (depthLog2 << 8) | ((systemCores & 0xFF) << 16);
  }

  /// CPUINFO CAPS0: one bit per option (CPUINFO_HAS_* in lib/common.inc).
  int get cpuinfoCaps0 =>
      (enableMultiplier ? 0x0001 : 0) |
      (enableDivider ? 0x0002 : 0) |
      (enablePointerModes ? 0x0004 : 0) |
      (enableSubword ? 0x0008 : 0) |
      (enableShadowBank ? 0x0010 : 0) |
      (enableLongBranches ? 0x0020 : 0) |
      (enableImmBextr ? 0x0040 : 0) |
      (enableWaitHalt ? 0x0080 : 0) |
      (enableMboxReceive ? 0x0100 : 0) |
      (enableLoadOverlap ? 0x0200 : 0) |
      (enableWideFetch ? 0x0400 : 0) |
      ((enableXtra || enableFpu32) ? 0x0800 : 0) |
      (enableFpu32 ? 0x1000 : 0) |
      ((enableFpu32 && enableFpu32Fma) ? 0x2000 : 0);
}
