// =============================================================================
// File: hdl/particleman/lib/particleman_config.dart
// Architecture: ParticleMan on Particle cores
// Description: The structure of a ParticleMan system: its cores, their
//              memories, the clock and the console.
// =============================================================================
//
// The old proposal's section 9.2 (Documentation/Proposals/Completed/
// ParticleMan.md), with phase 10's first step (PM-690): core 0 (the
// kernel) and the workers, from core 2 up, on block RAM. With [ioCore] (step
// 2), the I/O core, core 1: the Ethernet MAC on its channel 0, core 0 on its
// channel 1 (and core 0's channel 1 on it), the MDIO port on its channel 2.
// DDR2 and caches come with step 3.
//
// The cores and channels are psim's ParticleMan cluster
// (apps/particleman/kernel/kernel.json): core 0's channel 0 is the console,
// its channel 2 the workers' (PmChanCore0Workers), a worker's channel 1 core
// 0's (PmChanWorkerOs), and its channels 2 and 3 the ends spawn gives it
// (PM-682).

import 'package:particle_rohd/cpu_config.dart';

class ParticleManConfig {
  /// The workers, cores 2 to 1 + [workers]
  final int workers;

  /// Core 0's memory, and each worker's, in bytes (powers of two)
  final int core0Bytes;
  final int workerBytes;

  /// The clock the cores run at: what CPUINFO CLOCK_KHZ reports
  final int clockHz;

  /// The console UART's baud rate (core 0's channel 0)
  final int consoleBaud;

  const ParticleManConfig({
    this.workers = 3,
    this.core0Bytes = 256 * 1024,
    this.workerBytes = 64 * 1024,
    this.clockHz = 25000000,
    this.consoleBaud = 1000000,
    this.ioCore = false,
  });

  /// Whether the system has the I/O core and the Ethernet MAC (step 2)
  final bool ioCore;

  /// The I/O core and its memory (boot_and_memory.md 5.3)
  static const ioCoreId = 1;
  static const ioBytes = 8 * 1024;

  /// The Pano G2's first build (PM-690, step 1): core 0 and three workers on
  /// block RAM, as psim's kernel test (kernel.json), its memories cut to
  /// what the XC6SLX100's block RAM holds. The kernel test passes in psim
  /// with these sizes too.
  static const panoG2Step1 = ParticleManConfig();

  /// The first worker's core
  static const firstWorker = 2;

  /// The workers' cores
  List<int> get workerCores => [for (var i = 0; i < workers; i++) firstWorker + i];

  /// The cores on the ring, in its order
  List<int> get ringOrder => [0, if (ioCore) ioCoreId, ...workerCores];

  /// Checks what the hardware can be built from (section 9.2's list)
  void validate() {
    if (workers < 1) throw ArgumentError('ParticleMan needs at least one worker');
    if (firstWorker + workers > 0xFE) throw ArgumentError('too many workers: $workers');
    for (final (name, bytes) in [('core0Bytes', core0Bytes), ('workerBytes', workerBytes)]) {
      if (bytes < 16 * 1024 || bytes & (bytes - 1) != 0) {
        throw ArgumentError('$name must be a power of two of 16 KiB or more: $bytes');
      }
    }
    final actual = clockHz / consoleBaudDivisor;
    if ((actual - consoleBaud).abs() > consoleBaud * 0.02) {
      throw ArgumentError("the console's $consoleBaud baud is more than 2% off at $clockHz Hz");
    }
  }

  /// The console UART's divisor: clock cycles a bit
  int get consoleBaudDivisor => (clockHz / consoleBaud).round();

  /// A core's configuration: the whole ISA (the kernel and programs are
  /// Action), wide fetch, no UARTs of its own (core 0's console is
  /// ParticleManConsole), the clock
  /// The I/O core is the leanest (boot_and_memory.md 5.3): no multiplier,
  /// divider, shadow bank, MBOX receive, WAIT, long branches or BEXTR with
  /// numbers. (Its fetch stays wide: its memory is wired as the others'.)
  CpuConfig cpu(int core) => ioCore && core == ioCoreId
      ? CpuConfig(
          coreId: core,
          tcmSizeBytes: ioBytes,
          enableUlx3sFtdiUart: false,
          enableAuxGpioUart: false,
          enableMultiplier: false,
          enableDivider: false,
          enableShadowBank: false,
          enableMboxReceive: false,
          enableWaitHalt: false,
          enableLongBranches: false,
          enableImmBextr: false,
          enableWideFetch: true,
          systemClockHz: clockHz,
        )
      : CpuConfig(
        coreId: core,
        tcmSizeBytes: core == 0 ? core0Bytes : workerBytes,
        enableUlx3sFtdiUart: false,
        enableAuxGpioUart: false,
        enableWideFetch: true,
        systemClockHz: clockHz,
      );
}
