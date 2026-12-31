// =============================================================================
// File: hdl/particle/bin/bench_cores.dart
// Description: The core-level benchmarks (road_to_ghz.md, "The benchmark
//              set"; make bench-ghz): each program in apps/bench run on
//              today's core (ParticleCpuCore) and on the GHz core
//              (ParticleGhzCore, every option; and reading in three cycles,
//              row 36), checked against psim, with cycles per instruction,
//              the time at each core's Nangate45 clock, and where the GHz
//              core's bubbles go.
// =============================================================================
//
// dart run bin/bench_cores.dart [--bench <dir>] [--work <dir>] [--only <name>]
//     [--today-mhz <n>] [--ghz-mhz <n>] [--max-cycles <n>]
//
// A program is an .asm file (assembled with pasm) or an .act file (built
// with pbuild); it ends with HALT, leaving its results in registers. psim
// gives the instructions run (to the HALT) and the registers to match.
//
// Both cores run in one Verilator model (built once, kept in --work; ROHD's
// simulator is too slow for programs this long). The programs are loaded
// with $readmemh, so a new program doesn't rebuild the model.
//
// The clocks default to each core's Nangate45 result with every option
// (road_to_ghz.md): today's core 436 MHz, the GHz core 946 MHz. The GHz
// core's variants, reading in three cycles (CpuConfig.memReadCycles 3,
// row 36) and with branch prediction (CpuConfig.btbEntries 16, 582), both,
// and both with the SRAM given two cycles in two banks (CpuConfig.sramCycles
// 2, 585), are
// reported in cycles against the GHz core's: more cycles is the clock gain
// a variant needs to break even, fewer is its gain at the same clock. The GHz cores' cycles without an instruction leaving
// EX are put down to:
//   taken      a control transfer (the redirect's bubbles)
//   late       an instruction waiting in ID for a late result (a load's, a
//              FIFO's, a multiply's, a divide's)
//   regbranch  a register-relative branch waiting for its offset
//   fetch      the fetch queue empty, not just after a redirect
//   waits      MEM1 holding (a divide, a FIFO, TAS)
//   other      the rest (XCHG waiting for the pipeline, MBOX)
//
// Needs build/tools/pasm and psim (`make tools`), pbuild for the .act
// programs, and Verilator (`verilator` on the PATH, or $VERILATOR).

import 'dart:io';
import 'dart:math' as math;

import 'package:particle_rohd/block_ram_tdp.dart';
import 'package:particle_rohd/cpu_config.dart';
import 'package:particle_rohd/cpu_core.dart';
import 'package:particle_rohd/fifo_subsystem.dart';
import 'package:particle_rohd/ghz/multicycle_sram.dart';
import 'package:particle_rohd/ghz/particle_ghz_core.dart';
import 'package:particle_rohd/ghz/sram_1p.dart';
import 'package:particle_rohd/ghz/sram_2p.dart';
import 'package:rohd/rohd.dart';

const _toolDir = '../../build/tools';
const _libDir = '../../lib';
const _kinds = ['taken', 'late', 'regbranch', 'fetch', 'waits', 'other'];
const _base = 0x100;

const _todayConfig = CpuConfig(enableWideFetch: true);
const _ghzConfig = CpuConfig(
  enableMultiplier: true,
  enableDivider: true,
  enableShadowBank: true,
  enableMboxReceive: true,
  enablePointerModes: true,
  enableSubword: true,
  enableLongBranches: true,
  enableImmBextr: true,
  enableWaitHalt: true,
  imemBytes: 0x8000,
);

/// The GHz cores in the model: instance name, report tag, configuration
final _ghzCores = [
  ('ghz', 'GHZ', _ghzConfig, 'GHz core'),
  ('ghz3', 'GHZ3', _ghzConfig.withMemReadCycles(3), '3-cycle reads (row 36)'),
  ('ghzbtb', 'GHZB', _ghzConfig.withBtbEntries(16), 'branch prediction (BTB-16, 582)'),
  ('ghz3b', 'GHZ3B', _ghzConfig.withMemReadCycles(3).withBtbEntries(16),
      '3-cycle reads and BTB-16'),
  ('ghzs2b', 'GHZS2B',
      _ghzConfig.withMemReadCycles(3).withBtbEntries(16).withSramCycles(2),
      '3-cycle reads, BTB-16 and two-cycle SRAM banks (585)'),
  ('deep', 'DEEP', _ghzConfig.withMemReadCycles(3).withSramCycles(2).withDeepCore(),
      'the deep core, as built so far (step D)'),
  ('deepb', 'DEEPB',
      _ghzConfig.withMemReadCycles(3).withSramCycles(2).withDeepCore().withBtbEntries(16),
      'the deep core with BTB-16 (596a)'),
  ('deepd4', 'DEEPD4',
      _ghzConfig.withMemReadCycles(3).withSramDiv(4).withDeepCore().withBtbEntries(16),
      'the deep core with BTB-16 and sramDiv=4 (76c7c83)'),
];

Never _usage(String m) {
  stderr.writeln('bench_cores: $m');
  stderr.writeln('usage: dart run bin/bench_cores.dart [--bench <dir>] '
      '[--work <dir>] [--only <name>] [--today-mhz <n>] [--ghz-mhz <n>] '
      '[--max-cycles <n>]');
  exit(2);
}

/// Both cores, each with its memory and FIFOs, sharing the clock and reset.
class _BenchTop extends Module {
  _BenchTop(Logic clk, Logic reset, String work) : super(name: 'BenchTop', definitionName: 'BenchTop') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    final todayHalted = addOutput('todayHalted');
    final zero32 = Const(0, width: 32);

    // Today's core, as CoreHarness builds it
    final memARData = Logic(name: 'memARData', width: 16);
    final memARDataNext = Logic(name: 'memARDataNext', width: 16);
    final memBRData = Logic(name: 'memBRData', width: 32);
    final tPop = Logic(name: 'tFifoPopData', width: 32);
    final tStatus = Logic(name: 'tFifoStatus', width: 32);
    final today = ParticleCpuCore(
      clk: clk,
      reset: reset,
      memPortARData: memARData,
      memPortARDataNext: memARDataNext,
      memPortBRData: memBRData,
      mboxStrobeIn: Const(0),
      mboxVectorIn: Const(0, width: 4),
      mboxDataIn: zero32,
      mboxSourceIn: Const(0, width: 8),
      fifoPopData: tPop,
      fifoStatus: tStatus,
      config: _todayConfig,
      name: 'today',
    );
    final ram = ParticleBlockRamTdp(
      clk: clk,
      addrA: today.memPortAAddr.slice(15, 1),
      addrA0: today.memPortABank0Addr.slice(15, 2),
      addrB: today.memPortBAddr.slice(15, 2),
      wDataB: today.memPortBWData,
      bEnB: today.memPortBBEn,
      wEnB: today.memPortBWEn,
      rEnB: today.memPortBREn,
      initFileBank0: '$work/today_bank0.hex',
      initFileBank1: '$work/today_bank1.hex',
      wideA: true,
      name: 'todayRam',
    );
    memARData <= ram.rDataA;
    memARDataNext <= ram.rDataANext;
    memBRData <= ram.rDataB;
    final tFifos = ParticleFifoSubsystem(
      clk: clk,
      reset: reset,
      chanSelect: today.fifoChanSelect,
      pushData: today.fifoPushData,
      pushEn: today.fifoPushEn,
      popEn: today.fifoPopEn,
    );
    tPop <= tFifos.popData;
    tStatus <= tFifos.statusWord;
    todayHalted <= today.halted;

    // The GHz cores, as GhzCoreHarness builds them (no I/O register)
    for (final (name, _, config, _) in _ghzCores) {
      addOutput('${name}Halted') <=
          _ghzSystem(clk, reset, work, config, name, zero32);
    }
  }

  /// One GHz core with its memories and FIFOs; its halted signal.
  Logic _ghzSystem(Logic clk, Logic reset, String work, CpuConfig config,
      String name, Logic zero32) {
    final imemRData = Logic(name: '${name}ImemRData', width: 32);
    final dmemRData = Logic(name: '${name}DmemRData', width: 32);
    final sdiv = config.sramDiv >= 2;
    final imemStall = sdiv ? Logic(name: '${name}ImemStall') : null;
    final dmemStall = sdiv ? Logic(name: '${name}DmemStall') : null;
    final gPop = Logic(name: '${name}FifoPopData', width: 32);
    final gStatus = Logic(name: '${name}FifoStatus', width: 32);
    final ghz = ParticleGhzCore(
      clk: clk,
      reset: reset,
      imemRData: imemRData,
      dmemRData: dmemRData,
      imemStall: imemStall,
      dmemStall: dmemStall,
      ioRData: zero32,
      mboxStrobeIn: Const(0),
      mboxVectorIn: Const(0, width: 4),
      mboxDataIn: zero32,
      mboxSourceIn: Const(0, width: 8),
      fifoPopData: gPop,
      fifoStatus: gStatus,
      config: config,
      name: name,
    );
    if (sdiv) {
      final divClk = ParticleSramDivClock(
        clk: clk,
        reset: reset,
        div: config.sramDiv,
        name: '${name}SramDiv',
      );
      final imemMacroRd = Logic(name: '${name}ImemMacroRd', width: 32);
      final dmemMacroRd = Logic(name: '${name}DmemMacroRd', width: 32);
      final imemMc = ParticleMulticycleSram(
        clk: clk,
        reset: reset,
        sramCapture: divClk.sramCapture,
        ce: ghz.imemCe,
        we: ghz.imemWe,
        addr: ghz.imemAddr,
        wData: ghz.imemWData,
        wMask: ghz.imemWMask,
        macroRData: imemMacroRd,
        addrBits: ghz.imemAddrBits,
        div: config.sramDiv,
        enableL0: true,
        l0Words: 16,
        name: '${name}ImemMc',
      );
      final dmemMc = ParticleMulticycleSram(
        clk: clk,
        reset: reset,
        sramCapture: divClk.sramCapture,
        ce: ghz.dmemCe,
        we: ghz.dmemWe,
        addr: ghz.dmemAddr,
        wData: ghz.dmemWData,
        wMask: ghz.dmemWMask,
        macroRData: dmemMacroRd,
        addrBits: ghz.dmemAddrBits,
        div: config.sramDiv,
        enableL0: false,
        name: '${name}DmemMc',
      );
      final imem = ParticleSram1p(
        clk: divClk.sramClk,
        ce: imemMc.sramCe,
        we: imemMc.sramWe,
        addr: imemMc.sramAddr,
        wData: imemMc.sramWData,
        wMask: imemMc.sramWMask,
        depthWords: config.imemBytes ~/ 4,
        banked: false,
        initFile: '$work/ghz_imem.hex',
        name: '${name}Imem',
      );
      final dmem = ParticleSram1p(
        clk: divClk.sramClk,
        ce: dmemMc.sramCe,
        we: dmemMc.sramWe,
        addr: dmemMc.sramAddr,
        wData: dmemMc.sramWData,
        wMask: dmemMc.sramWMask,
        depthWords: config.tcmSizeBytes ~/ 4,
        banked: false,
        initFile: '$work/ghz_dmem.hex',
        name: '${name}Dmem',
      );
      imemMacroRd <= imem.rdOut;
      dmemMacroRd <= dmem.rdOut;
      imemRData <= imemMc.rData;
      dmemRData <= dmemMc.rData;
      imemStall! <= imemMc.stall;
      dmemStall! <= dmemMc.stall;
    } else {
      final imem = ParticleSram1p(
        clk: clk,
        ce: ghz.imemCe,
        we: ghz.imemWe,
        addr: ghz.imemAddr,
        wData: ghz.imemWData,
        wMask: ghz.imemWMask,
        depthWords: config.imemBytes ~/ 4,
        banked: config.sramCycles == 2,
        initFile: '$work/ghz_imem.hex',
        name: '${name}Imem',
      );
      final dmem = ParticleSram1p(
        clk: clk,
        ce: ghz.dmemCe,
        we: ghz.dmemWe,
        addr: ghz.dmemAddr,
        wData: ghz.dmemWData,
        wMask: ghz.dmemWMask,
        depthWords: config.tcmSizeBytes ~/ 4,
        banked: config.sramCycles == 2,
        initFile: '$work/ghz_dmem.hex',
        name: '${name}Dmem',
      );
      imemRData <= imem.rdOut;
      dmemRData <= dmem.rdOut;
    }
    final gFifos = ParticleFifoSubsystem(
      clk: clk,
      reset: reset,
      chanSelect: ghz.fifoChanSelect,
      pushData: ghz.fifoPushData,
      pushEn: ghz.fifoPushEn,
      popEn: ghz.fifoPopEn,
    );
    gPop <= gFifos.popData;
    gStatus <= gFifos.statusWord;
    return ghz.halted;
  }
}

// Today's core: its cycles to the HALT, from the end of its reset (the
// register file clears its LUT RAM first)
const _todayBlock = '''
// ---- Bench counters (bin/bench_cores.dart) ----
int unsigned bench_cyc;
always_ff @(posedge clk) begin
  if (reset) bench_cyc <= 0;
  else if (!clearing && !halted) bench_cyc <= bench_cyc + 1;
end
''';

// The GHz core: its cycles to the HALT, the instructions leaving EX, and the
// other cycles by kind (_kinds). bench_id is why ID sent EX nothing for this
// cycle (7: it did), decided the cycle before.
// [takenCycles]: how long after a redirect an empty queue is the redirect's
// (one more reading in three cycles)
String _ghzBlock(int takenCycles) => _ghzBlockFor(takenCycles,
    inst: 'q0', usesA: 'qUsesA0', srcA: 'qSrcA0', usesB: 'qUsesB0',
    regBrA: 'qRegBrA0', regBrB: 'qRegBrB0');

// The deep core: ID is D2, its instruction in registers
String _deepBlock(int takenCycles) => _ghzBlockFor(takenCycles,
    inst: 'd2Inst', usesA: 'd2UsesA', srcA: 'd2SrcA', usesB: 'd2UsesB',
    regBrA: 'd2RegBrA', regBrB: 'd2RegBrB');

String _ghzBlockFor(int takenCycles,
        {required String inst,
        required String usesA,
        required String srcA,
        required String usesB,
        required String regBrA,
        required String regBrB}) =>
    '''
// ---- Bench counters (bin/bench_cores.dart) ----
int unsigned bench_cyc;
int unsigned bench_ret;
int unsigned bench_k [0:5];
logic [2:0] bench_id;
logic [7:0] bench_since;
wire [3:0] bench_b = $inst[3:0];
wire [7:0] bench_sinceN = redirectValid ? 8'd0 : (bench_since == 8'hFF ? bench_since : bench_since + 8'd1);
wire bench_late = ($usesA && $srcA != 4'd0 && lateMask[$srcA]) ||
                  ($usesB && bench_b != 4'd0 && lateMask[bench_b]);
wire bench_rb = ($regBrA && $srcA != 4'd0 && exWriteMask[$srcA]) ||
                ($regBrB && bench_b != 4'd0 && exWriteMask[bench_b]);
wire [2:0] bench_next =
    idAdvance ? 3'd7 :
    redirectValid ? 3'd0 :
    !iReady ? (bench_sinceN <= 8'd$takenCycles ? 3'd0 : 3'd3) :
    iStall ? (bench_late ? 3'd1 : bench_rb ? 3'd2 : 3'd5) :
    mboxWant ? 3'd5 :
    hold ? 3'd4 : 3'd5;
wire [2:0] bench_now = hold ? 3'd4 : (exValid && !exLive) ? 3'd0 :
    (bench_id == 3'd7 ? 3'd5 : bench_id);
always_ff @(posedge clk) begin
  if (reset) begin
    bench_cyc <= 0; bench_ret <= 0; bench_id <= 3'd5; bench_since <= 8'd100;
    for (int i = 0; i < 6; i++) bench_k[i] <= 0;
  end else if (!halted) begin
    bench_cyc <= bench_cyc + 1;
    if (exFire) bench_ret <= bench_ret + 1;
    else bench_k[bench_now] <= bench_k[bench_now] + 1;
    bench_id <= bench_next;
    bench_since <= bench_sinceN;
  end
end
''';

String _simMain(String rf) => '''
#include "VBenchTop.h"
#include "VBenchTop___024root.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    VBenchTop* top = new VBenchTop;
    VBenchTop___024root* r = top->rootp;
    const char* mc = std::getenv("MAX_CYCLES");
    const long maxCycles = mc ? std::atol(mc) : 2000000;
    top->clk = 0;
    top->reset = 1;
    top->eval();
    // Until both have been halted for 8 cycles: the instructions before a
    // HALT finish writing their registers after it
    int haltedFor = 0;
    for (long cyc = 0; cyc < maxCycles && haltedFor < 8; cyc++) {
        if (cyc == 3) top->reset = 0;
        top->clk = 1; top->eval();
        top->clk = 0; top->eval();
        haltedFor = cyc > 3 && top->todayHalted && ${[for (final (name, _, _, _) in _ghzCores) 'top->${name}Halted'].join(' && ')}
            ? haltedFor + 1 : 0;
    }
    std::printf("TODAY %d %u\\n", int(top->todayHalted), r->BenchTop__DOT__today__DOT__bench_cyc);
${[for (final (name, tag, _, _) in _ghzCores) _ghzReport(name, tag)].join()}    // Today's register file: register i is in bank1 or bank0 as bank[i] says; R14 apart
    const uint32_t bank = r->${rf}__DOT__bank;
    for (int i = 1; i < 16; i++) {
        const uint32_t v = i == 14 ? r->${rf}__DOT__r14
            : ((bank >> i) & 1) ? r->${rf}__DOT__bank1_mem[i] : r->${rf}__DOT__bank0_mem[i];
        std::printf("TR %d %08x\\n", i, v);
    }
    delete top;
    return 0;
}
''';

/// sim_main.cpp's report of GHz core [name]: halted, cycles, instructions,
/// the bubbles by kind, and the registers ([tag]R lines).
String _ghzReport(String name, String tag) {
  final p = 'r->BenchTop__DOT__${name}__DOT__';
  return '''
    std::printf("$tag %d %u %u", int(top->${name}Halted), ${p}bench_cyc, ${p}bench_ret);
    for (int i = 0; i < 6; i++) std::printf(" %u", ${p}bench_k[i]);
    std::printf("\\n");
    {
        const uint32_t g[16] = {0, ${[for (var i = 1; i < 16; i++) '${p}r$i'].join(', ')}};
        for (int i = 1; i < 16; i++) std::printf("${tag}R %d %08x\\n", i, g[i]);
    }
''';
}

/// psim's run to the HALT: the instructions and the registers.
(int, List<int>) _psim(String bin, int maxCycles) {
  final r = Process.runSync('bash', [
    '-c',
    'printf "c\\nr\\nq\\n" | "\$1" "\$2" -d --max-cycles "\$3"',
    'psim-run',
    '$_toolDir/psim',
    bin,
    '$maxCycles',
  ]);
  final out = '${r.stdout}';
  final halt = RegExp(r'HALT at PC: 0x[0-9A-Fa-f]+ \(Cycles=(\d+)\)').firstMatch(out);
  if (halt == null) throw StateError('$bin did not reach a HALT in psim:\n$out');
  final regs = List<int>.filled(16, 0);
  for (final m in RegExp(r'\bR(\d\d): 0x([0-9A-Fa-f]{8})').allMatches(out)) {
    regs[int.parse(m.group(1)!)] = int.parse(m.group(2)!, radix: 16);
  }
  return (int.parse(halt.group(1)!), regs);
}

/// The Verilator model, rebuilt only when the design or the driver changes.
Future<File> _buildModel(Directory work) async {
  final top = _BenchTop(Logic(name: 'clk'), Logic(name: 'reset'), work.absolute.path);
  await top.build();
  var sv = top.dumpSystemVerilog().replaceAll(
      RegExp(r'^.*Generation time:.*\n', multiLine: true), '');
  final todayEnd = RegExp(r'^endmodule : ParticleCpuCore$', multiLine: true);
  if (todayEnd.allMatches(sv).length != 1) {
    throw StateError('expected one ParticleCpuCore in the model');
  }
  sv = sv.replaceFirstMapped(todayEnd, (m) => '$_todayBlock${m.group(0)}');
  // Each GHz core's definition (one per configuration): reading in three
  // cycles (it has IF3) a redirect's empty queue lasts a cycle longer
  final ghzModule = RegExp(
      r'^module Particle(?:Ghz|Deep)Core(_\d+)? \(.*?^endmodule : Particle(?:Ghz|Deep)Core(_\d+)?$',
      multiLine: true,
      dotAll: true);
  final ghzCount = ghzModule.allMatches(sv).length;
  if (ghzCount != _ghzCores.length) {
    throw StateError('expected ${_ghzCores.length} ParticleGhzCore/ParticleDeepCore definitions, '
        'found $ghzCount');
  }
  sv = sv.replaceAllMapped(ghzModule, (m) {
    final text = m.group(0)!;
    final end = text.lastIndexOf('endmodule');
    // (the deep core: F1 to D2 after a redirect, seven cycles)
    final block = text.contains('d2Inst')
        ? _deepBlock(7)
        : _ghzBlock(text.contains('f3Valid') ? 4 : 3);
    return '${text.substring(0, end)}$block${text.substring(end)}';
  });
  if (!sv.contains('.clearing(clearing)')) throw StateError('no clearing signal in today\'s core');
  // Today's register file instance, for sim_main.cpp
  final rf = RegExp(r'^\s*RegisterFile\w*\s+(\w+)\s*\(', multiLine: true).firstMatch(sv);
  if (rf == null) throw StateError('no register file in today\'s core');
  final main = _simMain('BenchTop__DOT__today__DOT__${rf.group(1)}');

  final svFile = File('${work.path}/bench.sv');
  final mainFile = File('${work.path}/sim_main.cpp');
  final exe = File('${work.path}/obj_dir/VBenchTop');
  if (exe.existsSync() &&
      svFile.existsSync() && svFile.readAsStringSync() == sv &&
      mainFile.existsSync() && mainFile.readAsStringSync() == main) {
    return exe;
  }
  stdout.writeln('==> Building the benchmark model with Verilator (in ${work.path})...');
  svFile.writeAsStringSync(sv);
  mainFile.writeAsStringSync(main);
  final objDir = Directory('${work.path}/obj_dir');
  if (objDir.existsSync()) objDir.deleteSync(recursive: true);
  final verilator = Platform.environment['VERILATOR'] ?? 'verilator';
  final res = Process.runSync(
      verilator,
      ['--cc', '--exe', '--build', '-O3', '--public-flat-rw', '-Wno-fatal',
       '--top-module', 'BenchTop', 'bench.sv', 'sim_main.cpp', '-o', 'VBenchTop'],
      workingDirectory: work.path);
  if (res.exitCode != 0) {
    stderr.writeln('Verilator build failed:\n${res.stdout}${res.stderr}');
    exit(1);
  }
  return exe;
}

Future<void> main(List<String> args) async {
  final opts = <String, String>{
    'bench': '../../apps/bench',
    'work': '/tmp/particle_bench',
    'today-mhz': '436',
    'ghz-mhz': '946',
    'max-cycles': '2000000',
  };
  for (var i = 0; i < args.length; i++) {
    final o = args[i];
    if (!o.startsWith('--') || !{...opts.keys, 'only'}.contains(o.substring(2))) {
      _usage('unknown option: $o');
    }
    if (i + 1 >= args.length) _usage('$o needs a value');
    opts[o.substring(2)] = args[++i];
  }
  final todayMhz = double.tryParse(opts['today-mhz']!) ?? _usage('--today-mhz needs a number');
  final ghzMhz = double.tryParse(opts['ghz-mhz']!) ?? _usage('--ghz-mhz needs a number');
  final maxCycles = int.tryParse(opts['max-cycles']!) ?? _usage('--max-cycles needs a number');
  final work = Directory(opts['work']!)..createSync(recursive: true);
  final benchDir = Directory(opts['bench']!);
  if (!benchDir.existsSync()) _usage('${benchDir.path} not found');
  final sources = benchDir
      .listSync()
      .whereType<File>()
      .where((f) =>
          (f.path.endsWith('.asm') || f.path.endsWith('.act')) &&
          !f.uri.pathSegments.last.startsWith('._') &&
          (opts['only'] == null || f.uri.pathSegments.last.startsWith(opts['only']!)))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  if (sources.isEmpty) _usage('no programs in ${benchDir.path}');

  final exe = await _buildModel(work);
  // pbuild runs from the repository's root
  final pbuild = File(File('../../pbuild').resolveSymbolicLinksSync());

  String f2(double v) => v.toStringAsFixed(2);
  String pct(int n, int of) => of == 0 ? '-' : '${(100 * n / of).round()}%';
  final rows = <String>[];
  final variantRows = <String>[];
  final details = [for (final _ in _ghzCores) <String>[]];
  var allOk = true;
  var logSpeedup = 0.0;
  final logVariant = [for (final _ in _ghzCores) 0.0];
  for (final src in sources) {
    final file = src.uri.pathSegments.last;
    final name = file.replaceAll(RegExp(r'\.(asm|act)$'), '');
    stdout.writeln('==> $name');
    final bin = '${work.absolute.path}/$name.bin';
    final build = file.endsWith('.asm')
        ? Process.runSync('$_toolDir/pasm', [src.path, '-I', _libDir, '-o', bin])
        : Process.runSync(pbuild.path, [src.absolute.path, '-o', bin],
            workingDirectory: pbuild.parent.path);
    if (build.exitCode != 0) {
      stderr.writeln('Building ${src.path} failed:\n${build.stdout}${build.stderr}');
      exit(1);
    }
    final binary = File(bin).readAsBytesSync();
    final (instructions, want) = _psim(bin, maxCycles);

    final (bank0, bank1) = ParticleBlockRamTdp.bankFiles(binary,
        loadOffset: _base, depthWords: _todayConfig.tcmSizeBytes ~/ 4);
    File('${work.path}/today_bank0.hex').writeAsStringSync(bank0);
    File('${work.path}/today_bank1.hex').writeAsStringSync(bank1);
    File('${work.path}/ghz_imem.hex').writeAsStringSync(ParticleSram2p.hexFile(binary,
        loadOffset: _base, depthWords: _ghzConfig.imemBytes ~/ 4));
    File('${work.path}/ghz_dmem.hex').writeAsStringSync(ParticleSram2p.hexFile(binary,
        loadOffset: _base, depthWords: _ghzConfig.tcmSizeBytes ~/ 4));

    final run = Process.runSync(exe.path, const [],
        environment: {'MAX_CYCLES': '${maxCycles * 4}'});
    if (run.exitCode != 0) {
      stderr.writeln('The benchmark model failed on $name:\n${run.stdout}${run.stderr}');
      exit(1);
    }
    final out = '${run.stdout}';
    final t = RegExp(r'^TODAY (\d) (\d+)$', multiLine: true).firstMatch(out)!;
    List<int> regs(String tag) {
      final r = List<int>.filled(16, 0);
      for (final m in RegExp('^$tag (\\d+) ([0-9a-f]{8})\$', multiLine: true).allMatches(out)) {
        r[int.parse(m.group(1)!)] = int.parse(m.group(2)!, radix: 16);
      }
      return r;
    }

    final problems = <String>[];
    void check(String core, bool halted, List<int> got) {
      if (!halted) {
        problems.add('$core: no HALT');
        return;
      }
      for (var i = 1; i < 16; i++) {
        if (got[i] != want[i]) {
          problems.add('$core R$i 0x${got[i].toRadixString(16)}, '
              'psim 0x${want[i].toRadixString(16)}');
        }
      }
    }

    final tCycles = int.parse(t.group(2)!);
    check('today', t.group(1) == '1', regs('TR'));
    // Each GHz core: cycles, instructions out of EX, bubbles by kind
    final ghz = <(int, int, List<int>)>[];
    for (final (_, tag, _, label) in _ghzCores) {
      final g = RegExp('^$tag (\\d) (\\d+) (\\d+)((?: \\d+){6})\$', multiLine: true)
          .firstMatch(out)!;
      check(label, g.group(1) == '1', regs('${tag}R'));
      ghz.add((
        int.parse(g.group(2)!),
        int.parse(g.group(3)!),
        g.group(4)!.trim().split(' ').map(int.parse).toList(),
      ));
    }
    allOk &= problems.isEmpty;
    final gCycles = ghz[0].$1;
    final tUs = tCycles / todayMhz, gUs = gCycles / ghzMhz;
    logSpeedup += math.log(tUs / gUs);
    for (var c = 1; c < ghz.length; c++) {
      logVariant[c] += math.log(ghz[c].$1 / gCycles);
    }
    rows.add('  ${name.padRight(12)} ${'$instructions'.padLeft(8)}   '
        '${'$tCycles'.padLeft(8)} ${f2(tCycles / instructions).padLeft(5)} ${f2(tUs).padLeft(8)}   '
        '${'$gCycles'.padLeft(8)} ${f2(gCycles / instructions).padLeft(5)} ${f2(gUs).padLeft(8)}   '
        '${f2(tUs / gUs).padLeft(5)}x  ${problems.isEmpty ? 'ok' : problems.join('; ')}');
    String change(int c) {
      final pct = 100 * (ghz[c].$1 / gCycles - 1);
      return '${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(1)}%';
    }

    variantRows.add('  ${name.padRight(12)} ${'$gCycles'.padLeft(8)} ${f2(gCycles / instructions).padLeft(5)}'
        '${[for (var c = 1; c < ghz.length; c++) '   ${'${ghz[c].$1}'.padLeft(8)} ${f2(ghz[c].$1 / instructions).padLeft(5)} ${change(c).padLeft(7)}'].join()}');
    for (var c = 0; c < ghz.length; c++) {
      final (cycles, retired, kinds) = ghz[c];
      details[c].add('  ${name.padRight(12)} ${'${cycles - retired}'.padLeft(8)}  '
          '${[for (var k = 0; k < _kinds.length; k++) pct(kinds[k], cycles).padLeft(_kinds[k].length)].join(' ')}');
    }
  }
  stdout.writeln();
  stdout.writeln('Core-level benchmarks: today\'s core at ${todayMhz.toStringAsFixed(0)} MHz, '
      'the GHz core (every option) at ${ghzMhz.toStringAsFixed(0)} MHz');
  stdout.writeln('  Program        Instrs   Today: cycles  CPI       us     GHz: cycles  CPI       us   Speedup');
  rows.forEach(stdout.writeln);
  stdout.writeln('  Speedup (time), geometric mean: '
      '${f2(math.exp(logSpeedup / sources.length))}x');
  stdout.writeln();
  stdout.writeln('  The GHz core\'s variants: their cycles, and the change from the GHz core\'s');
  for (var c = 1; c < _ghzCores.length; c++) {
    stdout.writeln('    ${String.fromCharCode(0x60 + c)}) ${_ghzCores[c].$4}');
  }
  stdout.writeln('  Program        GHz: cycles  CPI'
      '${[for (var c = 1; c < _ghzCores.length; c++) '   ${String.fromCharCode(0x60 + c)}): cycles  CPI  change'].join()}');
  variantRows.forEach(stdout.writeln);
  for (var c = 1; c < _ghzCores.length; c++) {
    final pct = 100 * (math.exp(logVariant[c] / sources.length) - 1);
    // Fewer cycles at the same clock: 1 / (1 + pct) times as fast
    final faster = 100 * (1 / (1 + pct / 100) - 1);
    stdout.writeln('  ${String.fromCharCode(0x60 + c)}) ${_ghzCores[c].$4}: '
        '${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(1)}% cycles (geometric mean): '
        '${pct >= 0 ? 'its clock must be that much higher to break even' : '${faster.toStringAsFixed(1)}% faster at the same clock'}');
  }
  for (var c = 0; c < _ghzCores.length; c++) {
    stdout.writeln();
    stdout.writeln(c == 0
        ? '  The GHz core\'s bubbles, as a share of its cycles'
        : '  ${String.fromCharCode(0x60 + c)}) ${_ghzCores[c].$4}: its bubbles, as a share of its cycles');
    stdout.writeln('  Program       Bubbles  ${_kinds.join(' ')}');
    details[c].forEach(stdout.writeln);
  }
  if (!allOk) exit(1);
}
