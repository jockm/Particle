// =============================================================================
// File: hdl/particleman/lib/particleman_mcb_stage.dart
// Architecture: ParticleMan on Particle cores
// Description: A register stage between a port's arbiter and MIG's port, so
//              that only these registers need be near the memory controller
//              (phase 10, step 3).
// =============================================================================
//
// The first DDR2 builds left signals unrouted around the workers on
// controller 1: their caches and arbiter, wired straight to the controller's
// port, were pulled to its corner of the chip, next to the cores' own logic.
// With this stage every signal between them goes through a register here,
// and the read data through a buffer of four words, so the placer can put
// the arbiter and caches by their cores.
//
// To the arbiter it looks like MIG's port (ParticleManMcbArbiter's port
// side), a clock later:
//   - cmd_en, wr_en and their fields reach MIG a clock after the arbiter
//     gives them, and MIG's full flags reach the arbiter a clock after MIG
//     gives them. So MIG's flag shows a command (or a write word) two
//     clocks after the arbiter gives it, and for those two clocks the
//     arbiter sees full.
//   - Read words: this stage takes each from MIG's read queue as soon as it
//     comes (rd_en while not rd_empty and the buffer has room), into the
//     buffer, which the arbiter reads first-word fall-through (rd_empty,
//     rd_data, rd_en) as it would MIG's queue.

import 'package:rohd/rohd.dart';

class ParticleManMcbStage extends Module {
  // To the arbiter
  Logic get aCmdFull => output('a_cmd_full');
  Logic get aWrFull => output('a_wr_full');
  Logic get aRdEmpty => output('a_rd_empty');
  Logic get aRdData => output('a_rd_data');

  // To MIG's port
  Logic get cmdEn => output('cmd_en');
  Logic get cmdInstr => output('cmd_instr');
  Logic get cmdBl => output('cmd_bl');
  Logic get cmdByteAddr => output('cmd_byte_addr');
  Logic get wrEn => output('wr_en');
  Logic get wrMask => output('wr_mask');
  Logic get wrData => output('wr_data');
  Logic get rdEn => output('rd_en');

  /// The read buffer's words
  static const depth = 4;

  ParticleManMcbStage({
    required Logic clk,
    required Logic reset,
    // From the arbiter
    required Logic aCmdEn,
    required Logic aCmdInstr,
    required Logic aCmdBl,
    required Logic aCmdByteAddr,
    required Logic aWrEn,
    required Logic aWrMask,
    required Logic aWrData,
    required Logic aRdEn,
    // From MIG's port
    required Logic cmdFull,
    required Logic wrFull,
    required Logic rdEmpty,
    required Logic rdData,
    super.name = 'particleman_mcb_stage',
  }) : super(definitionName: 'particleman_mcb_stage') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    aCmdEn = addInput('a_cmd_en', aCmdEn);
    aCmdInstr = addInput('a_cmd_instr', aCmdInstr, width: 3);
    aCmdBl = addInput('a_cmd_bl', aCmdBl, width: 6);
    aCmdByteAddr = addInput('a_cmd_byte_addr', aCmdByteAddr, width: 30);
    aWrEn = addInput('a_wr_en', aWrEn);
    aWrMask = addInput('a_wr_mask', aWrMask, width: 8);
    aWrData = addInput('a_wr_data', aWrData, width: 64);
    aRdEn = addInput('a_rd_en', aRdEn);
    cmdFull = addInput('cmd_full', cmdFull);
    wrFull = addInput('wr_full', wrFull);
    rdEmpty = addInput('rd_empty', rdEmpty);
    rdData = addInput('rd_data', rdData, width: 64);
    addOutput('a_cmd_full');
    addOutput('a_wr_full');
    addOutput('a_rd_empty');
    addOutput('a_rd_data', width: 64);
    addOutput('cmd_en');
    addOutput('cmd_instr', width: 3);
    addOutput('cmd_bl', width: 6);
    addOutput('cmd_byte_addr', width: 30);
    addOutput('wr_en');
    addOutput('wr_mask', width: 8);
    addOutput('wr_data', width: 64);
    addOutput('rd_en');

    Const c(int v, int w) => Const(v, width: w);

    // Toward MIG: the arbiter's signals, a clock later
    final cmdEnQ = Logic(name: 'cmd_en_q');
    final wrEnQ = Logic(name: 'wr_en_q');
    final instrQ = Logic(name: 'cmd_instr_q', width: 3);
    final blQ = Logic(name: 'cmd_bl_q', width: 6);
    final addrQ = Logic(name: 'cmd_byte_addr_q', width: 30);
    final maskQ = Logic(name: 'wr_mask_q', width: 8);
    final dataQ = Logic(name: 'wr_data_q', width: 64);
    // From MIG: its full flags, a clock later
    final cmdFullQ = Logic(name: 'cmd_full_q');
    final wrFullQ = Logic(name: 'wr_full_q');
    // A command and a write word on their way: a clock after the arbiter
    // gave them (cmdEnQ, wrEnQ, at MIG now) and two (MIG's flag not yet back)
    final cmdEnQ2 = Logic(name: 'cmd_en_q2');
    final wrEnQ2 = Logic(name: 'wr_en_q2');
    Sequential(clk, reset: reset, [
      cmdEnQ < aCmdEn,
      wrEnQ < aWrEn,
      cmdEnQ2 < cmdEnQ,
      wrEnQ2 < wrEnQ,
      cmdFullQ < cmdFull,
      wrFullQ < wrFull,
      instrQ < aCmdInstr,
      blQ < aCmdBl,
      addrQ < aCmdByteAddr,
      maskQ < aWrMask,
      dataQ < aWrData,
    ]);
    cmdEn <= cmdEnQ;
    cmdInstr <= instrQ;
    cmdBl <= blQ;
    cmdByteAddr <= addrQ;
    wrEn <= wrEnQ;
    wrMask <= maskQ;
    wrData <= dataQ;
    aCmdFull <= cmdFullQ | cmdEnQ | cmdEnQ2;
    aWrFull <= wrFullQ | wrEnQ | wrEnQ2;

    // The read buffer
    final words = [for (var i = 0; i < depth; i++) Logic(name: 'rbuf$i', width: 64)];
    final head = Logic(name: 'rbuf_head', width: 2);
    final tail = Logic(name: 'rbuf_tail', width: 2);
    final count = Logic(name: 'rbuf_count', width: 3);
    final push = (~rdEmpty & count.lt(c(depth, 3))).named('rbuf_push');
    final pop = (aRdEn & count.neq(c(0, 3))).named('rbuf_pop');
    rdEn <= push;
    Sequential(clk, reset: reset, [
      If(push, then: [tail < tail + c(1, 2)]),
      If(pop, then: [head < head + c(1, 2)]),
      count < count + push.zeroExtend(3) - pop.zeroExtend(3),
    ]);
    Sequential(clk, [
      for (var i = 0; i < depth; i++) If(push & tail.eq(c(i, 2)), then: [words[i] < rdData]),
    ]);
    aRdEmpty <= count.eq(c(0, 3));
    Logic out = words[depth - 1];
    for (var i = depth - 2; i >= 0; i--) {
      out = mux(head.eq(c(i, 2)), words[i], out);
    }
    aRdData <= out;
  }
}
