// =============================================================================
// File: hdl/particle/lib/fast/particle_fast_top.dart
// Description: Top-level wrapper integrating ParticleFastCore with the
//              verified 64-word 4-banked L0Icache2s (0.867 ns),
//              ParticleSramDivClock (sramDiv=4), ParticleMulticycleSram, and
//              ParticleSram1p macros (Documentation/fast_core.md, decision 619).
// =============================================================================

import 'package:rohd/rohd.dart';

import '../ghz/multicycle_sram.dart';
import '../ghz/sram_1p.dart';
import 'l0_icache_2s.dart';
import 'particle_fast_core.dart';

class ParticleFastTop extends Module {
  Logic get pc => output('pc');
  Logic get halted => output('halted');
  Logic get retireValid => output('retireValid');
  Logic get dbgWbEn => output('dbgWbEn');
  Logic get dbgWbAddr => output('dbgWbAddr');
  Logic get dbgWbData => output('dbgWbData');
  Logic get dbgL0Hit => output('dbgL0Hit');

  ParticleFastTop({
    required Logic clk,
    required Logic reset,
    this.sramDiv = 4,
    this.l0Words = 64,
    this.depthWords = 1024,
    this.addrBits = 10,
    ParticleSramMacro? macro,
    List<int>? initialWordsImem,
    String? initFileImem,
    String? initFileDmem,
    super.name = 'particle_fast_top',
  }) : super(definitionName: 'ParticleFastTop_d${sramDiv}_w$l0Words') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);

    // Core <-> L0 / dmem signals.
    final iRData = Logic(name: 'iRData', width: 16);
    final iValid = Logic(name: 'iValid');
    final dRData = Logic(name: 'dRData', width: 32);
    final dValid = Logic(name: 'dValid');

    final core = ParticleFastCore(
      clk: clk,
      reset: reset,
      imemRData: iRData,
      imemValid: iValid,
      dmemRData: dRData,
      dmemValid: dValid,
      imemAddrWidth: addrBits + 1, // halfword address width
      dmemAddrWidth: addrBits, // word address width
    );

    // Divided SRAM clock (reuses proven +4.44 ns slack divider).
    final divClk = ParticleSramDivClock(
      clk: clk,
      reset: reset,
      div: sramDiv,
      name: 'sram_div_clk',
    );

    // Fetch halfword address -> 32-bit word address + halfword select.
    final fetchWordAddr = core.imemAddr.getRange(1, 1 + addrBits);
    final fetchHalfSel = core.imemAddr[0];
    final fetchHalfSelQ = Logic(name: 'fetchHalfSelQ');
    final pendingRefillAddrQ = Logic(name: 'pendingRefillAddrQ', width: addrBits);

    final imemMacroRd = Logic(name: 'imemMacroRd', width: 32);
    final dmemMacroRd = Logic(name: 'dmemMacroRd', width: 32);
    final l0RefillValid = Logic(name: 'l0RefillValid');
    final l0RefillData = Logic(name: 'l0RefillData', width: 32);

    // Verified 64-word, 4-banked coherent flop L0 instruction buffer (0.867 ns).
    final l0 = L0Icache2s(
      clk: clk,
      reset: reset,
      reqValid: core.imemRe,
      reqWe: Const(0),
      reqAddr: fetchWordAddr,
      reqWData: Const(0, width: 32),
      reqWMask: Const(0, width: 32),
      refillValid: l0RefillValid,
      refillAddr: pendingRefillAddrQ,
      refillData: l0RefillData,
      addrBits: addrBits,
      words: l0Words,
      name: 'l0_icache',
    );

    // Backing multicycle instruction SRAM (triggered only on L0 miss).
    final imemMc = ParticleMulticycleSram(
      clk: clk,
      reset: reset,
      sramCapture: divClk.sramCapture,
      ce: l0.missValid,
      we: Const(0),
      addr: l0.missAddr,
      wData: Const(0, width: 32),
      wMask: Const(0, width: 32),
      macroRData: imemMacroRd,
      addrBits: addrBits,
      div: sramDiv,
      enableL0: false,
      name: 'imem_mc',
    );

    // Backing multicycle data SRAM (pure-FF request from core).
    final dmemCe = core.dmemRe | core.dmemWe;
    final dmemMc = ParticleMulticycleSram(
      clk: clk,
      reset: reset,
      sramCapture: divClk.sramCapture,
      ce: dmemCe,
      we: core.dmemWe,
      addr: core.dmemAddr,
      wData: core.dmemWData,
      wMask: core.dmemWMask,
      macroRData: dmemMacroRd,
      addrBits: addrBits,
      div: sramDiv,
      enableL0: false,
      name: 'dmem_mc',
    );

    // Unbanked 1-port SRAM macros clocked on sram_clk.
    final imem = ParticleSram1p(
      clk: divClk.sramClk,
      ce: imemMc.sramCe,
      we: imemMc.sramWe,
      addr: imemMc.sramAddr,
      wData: imemMc.sramWData,
      wMask: imemMc.sramWMask,
      depthWords: depthWords,
      banked: false,
      macro: macro,
      initialWords: initialWordsImem,
      initFile: initFileImem,
      name: 'imem',
    );
    final dmem = ParticleSram1p(
      clk: divClk.sramClk,
      ce: dmemMc.sramCe,
      we: dmemMc.sramWe,
      addr: dmemMc.sramAddr,
      wData: dmemMc.sramWData,
      wMask: dmemMc.sramWMask,
      depthWords: depthWords,
      banked: false,
      macro: macro,
      initFile: initFileDmem,
      name: 'dmem',
    );

    imemMacroRd <= imem.rdOut;
    dmemMacroRd <= dmem.rdOut;

    l0RefillValid <= imemMc.done;
    l0RefillData <= imemMc.rData;

    // Registered return mux back to core (pure FFs!).
    final iRDataQ = Logic(name: 'iRDataQ', width: 16);
    final iValidQ = Logic(name: 'iValidQ');
    final l0Word = mux<Logic>(l0.hitValid, l0.hitData, imemMc.rData);
    final pickedHalf = mux<Logic>(
      fetchHalfSelQ,
      l0Word.getRange(16, 32),
      l0Word.getRange(0, 16),
    );

    Sequential(clk, reset: reset, resetValues: {
      fetchHalfSelQ: Const(0),
      pendingRefillAddrQ: Const(0, width: addrBits),
      iRDataQ: Const(0, width: 16),
      iValidQ: Const(0),
    }, [
      If(core.imemRe, then: [
        fetchHalfSelQ < fetchHalfSel,
      ]),
      If(l0.missValid, then: [
        pendingRefillAddrQ < l0.missAddr,
      ]),
      iValidQ < (l0.hitValid | imemMc.done),
      If(l0.hitValid | imemMc.done, then: [
        iRDataQ < pickedHalf,
      ]),
    ]);

    iRData <= iRDataQ;
    iValid <= iValidQ;
    dRData <= dmemMc.rData;
    dValid <= dmemMc.done;

    addOutput('pc', width: 32) <= core.pc;
    addOutput('halted') <= core.halted;
    addOutput('retireValid') <= core.retireValid;
    addOutput('dbgWbEn') <= core.dbgWbEn;
    addOutput('dbgWbAddr', width: 4) <= core.dbgWbAddr;
    addOutput('dbgWbData', width: 32) <= core.dbgWbData;
    addOutput('dbgL0Hit') <= l0.hitValid;
  }

  final int sramDiv;
  final int l0Words;
  final int depthWords;
  final int addrBits;
}
