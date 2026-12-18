// =============================================================================
// File: hdl/particleman/bin/generate_cache_synth.dart
// Description: Three designs for a size count (phase 10, step 3; PM-615),
//              each synthesized alone by make particleman-cache-synth:
//                plain_core   a worker's core, its memory ports as pins (as
//                             it is today, on block RAM)
//                cached_core  the same core with memWait, behind its
//                             caches (ParticleManCaches), their memory side
//                             as pins
//                mcb_arbiter8 one controller port's arbiter for eight cores
//              Every input and output of each is a pin, so synthesis keeps
//              all of its logic.
//
// usage: dart run bin/generate_cache_synth.dart --out DIR
// =============================================================================

import 'dart:io';

import 'package:particle_rohd/cpu_config.dart';
import 'package:particle_rohd/cpu_core.dart';
import 'package:particleman_rohd/particleman_caches.dart';
import 'package:particleman_rohd/particleman_mcb_arbiter.dart';
import 'package:rohd/rohd.dart';

/// A core's inputs other than memory, as pins of [m]
Map<String, Logic> _coreInputs(Module m) => {
      'mboxStrobeIn': m.addInput('mboxStrobeIn', Logic()),
      'mboxVectorIn': m.addInput('mboxVectorIn', Logic(width: 4), width: 4),
      'mboxDataIn': m.addInput('mboxDataIn', Logic(width: 32), width: 32),
      'mboxSourceIn': m.addInput('mboxSourceIn', Logic(width: 8), width: 8),
      'mboxSendWait': m.addInput('mboxSendWait', Logic()),
      'fifoPopData': m.addInput('fifoPopData', Logic(width: 32), width: 32),
      'fifoStatus': m.addInput('fifoStatus', Logic(width: 32), width: 32),
      'fifoPushWait': m.addInput('fifoPushWait', Logic()),
    };

/// Every output of [core] not already a pin of [m], as a pin
void _coreOutputs(Module m, ParticleCpuCore core, Set<String> skip) {
  for (final o in core.outputs.entries) {
    if (skip.contains(o.key)) continue;
    m.addOutput('core_${o.key}', width: o.value.width) <= o.value;
  }
}

ParticleCpuCore _core(Logic clk, Logic reset, Map<String, Logic> ins, Logic aData, Logic aNext,
        Logic bData, CpuConfig cfg, [Logic? memWait]) =>
    ParticleCpuCore(
      clk: clk,
      reset: reset,
      memPortARData: aData,
      memPortARDataNext: aNext,
      memPortBRData: bData,
      mboxStrobeIn: ins['mboxStrobeIn']!,
      mboxVectorIn: ins['mboxVectorIn']!,
      mboxDataIn: ins['mboxDataIn']!,
      mboxSourceIn: ins['mboxSourceIn']!,
      mboxSendWait: ins['mboxSendWait']!,
      fifoPopData: ins['fifoPopData']!,
      fifoStatus: ins['fifoStatus']!,
      fifoPushWait: ins['fifoPushWait']!,
      memWait: memWait,
      config: cfg,
    );

// A ParticleMan worker's configuration (particleman_config.dart's cpu())
const _worker = CpuConfig(
  coreId: 2,
  tcmSizeBytes: 8 * 1024 * 1024,
  enableUlx3sFtdiUart: false,
  enableAuxGpioUart: false,
  enableWideFetch: true,
);

class PlainCore extends Module {
  PlainCore() : super(name: 'plain_core', definitionName: 'plain_core') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final aData = addInput('memPortARData', Logic(width: 16), width: 16);
    final aNext = addInput('memPortARDataNext', Logic(width: 16), width: 16);
    final bData = addInput('memPortBRData', Logic(width: 32), width: 32);
    final core = _core(clk, reset, _coreInputs(this), aData, aNext, bData, _worker);
    _coreOutputs(this, core, {});
  }
}

class CachedCore extends Module {
  CachedCore() : super(name: 'cached_core', definitionName: 'cached_core') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final cmdReady = addInput('memCmdReady', Logic());
    final rValid = addInput('memRValid', Logic());
    final rData = addInput('memRData', Logic(width: 32), width: 32);
    final aData = Logic(width: 16), aNext = Logic(width: 16), bData = Logic(width: 32);
    final memWait = Logic();
    final core = _core(clk, reset, _coreInputs(this), aData, aNext, bData, _worker.withMemWait(), memWait);
    final caches = ParticleManCaches(
      clk: clk,
      reset: reset,
      aAddr: core.memPortAAddr,
      bAddr: core.memPortBAddr,
      bWData: core.memPortBWData,
      bBEn: core.memPortBBEn,
      bWEn: core.memPortBWEn,
      bREn: core.memPortBREn,
      memCmdReady: cmdReady,
      memRValid: rValid,
      memRData: rData,
    );
    aData <= caches.aData;
    aNext <= caches.aDataNext;
    bData <= caches.bData;
    memWait <= caches.memWait;
    for (final n in ['memCmdValid', 'memCmdWrite', 'memCmdAddr', 'memCmdData', 'memCmdMask']) {
      addOutput(n, width: caches.output(n).width) <= caches.output(n);
    }
    // The core's memory outputs go to the caches, not to pins
    _coreOutputs(this, core, {
      'memPortAAddr', 'memPortABank0Addr', 'memPortBAddr', 'memPortBWData',
      'memPortBBEn', 'memPortBWEn', 'memPortBREn',
    });
  }
}

class Arbiter8 extends Module {
  Arbiter8() : super(name: 'mcb_arbiter8', definitionName: 'mcb_arbiter8') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final cs = [
      for (var i = 0; i < 8; i++)
        McbClient(
          addInput('cmdValid$i', Logic()),
          addInput('cmdWrite$i', Logic()),
          addInput('cmdAddr$i', Logic(width: 32), width: 32),
          addInput('cmdData$i', Logic(width: 32), width: 32),
          addInput('cmdMask$i', Logic(width: 4), width: 4),
        )
    ];
    final arb = ParticleManMcbArbiter(
      clk: clk,
      reset: reset,
      from: cs,
      cmdFull: addInput('cmd_full', Logic()),
      wrFull: addInput('wr_full', Logic()),
      rdEmpty: addInput('rd_empty', Logic()),
      rdData: addInput('rd_data', Logic(width: 64), width: 64),
    );
    for (final o in arb.outputs.entries) {
      addOutput(o.key, width: o.value.width) <= o.value;
    }
  }
}

Future<void> main(List<String> args) async {
  final i = args.indexOf('--out');
  if (i < 0 || i + 1 >= args.length) {
    stderr.writeln('usage: dart run bin/generate_cache_synth.dart --out DIR');
    exit(2);
  }
  final out = Directory(args[i + 1])..createSync(recursive: true);
  for (final m in [PlainCore(), CachedCore(), Arbiter8()]) {
    await m.build();
    File('${out.path}/${m.name}.sv').writeAsStringSync(m.dumpSystemVerilog());
    print('==> ${out.path}/${m.name}.sv');
  }
}
