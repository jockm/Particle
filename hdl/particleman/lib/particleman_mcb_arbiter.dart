// =============================================================================
// File: hdl/particleman/lib/particleman_mcb_arbiter.dart
// Description: Shares one port of a Spartan-6 memory controller (MIG's MCB
//              native port, 64 bits) between the caches of several cores
//              (phase 10, step 3).
// =============================================================================
//
// Each client is a ParticleManCaches' memory side: a command (valid/ready),
// a word write (address, data, byte mask) or a line read (16 bytes), the line
// answered as four words on rValid/rData. The arbiter takes one command at a
// time, the clients in turn (round robin), and makes it a port operation:
//
// * a word write: the word into the port's write queue, in its half of a
//   64-bit word, the other half's bytes masked (the port's mask: 1 = not
//   written), then a write command for that 8-byte word (burst of one);
// * a line read: a read command for two 64-bit words (burst of two), then the
//   two words from the port's read queue (first-word fall-through: its data
//   is there while it isn't empty), each given to the client as two words,
//   the lower half first.
//
// The port's clocks are the system's (MIG's ports may run on any clock); the
// port's addresses are its controller's: a core's slice base is where its
// slice is in that controller's memory. Byte order: the lowest address in
// bits 7:0, as the port keeps it.

import 'package:rohd/rohd.dart';

/// One client's signals, as the arbiter sees them.
class McbClient {
  final Logic cmdValid, cmdWrite, cmdAddr, cmdData, cmdMask;
  McbClient(this.cmdValid, this.cmdWrite, this.cmdAddr, this.cmdData, this.cmdMask);
}

class ParticleManMcbArbiter extends Module {
  final int clients;

  /// Client [i]'s ready and answer
  Logic cmdReady(int i) => output('cmdReady$i');
  Logic rValid(int i) => output('rValid$i');
  Logic get rData => output('rData');

  // The port (MIG's names without the cN_pM_ prefix)
  Logic get cmdEn => output('cmd_en');
  Logic get cmdInstr => output('cmd_instr');
  Logic get cmdBl => output('cmd_bl');
  Logic get cmdByteAddr => output('cmd_byte_addr');
  Logic get wrEn => output('wr_en');
  Logic get wrMask => output('wr_mask');
  Logic get wrData => output('wr_data');
  Logic get rdEn => output('rd_en');

  ParticleManMcbArbiter({
    required Logic clk,
    required Logic reset,
    required List<McbClient> from,
    required Logic cmdFull,
    required Logic wrFull,
    required Logic rdEmpty,
    required Logic rdData,
    super.name = 'particleman_mcb_arbiter',
  }) : clients = from.length {
    if (clients < 1) throw ArgumentError('at least one client');
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    cmdFull = addInput('cmd_full', cmdFull);
    wrFull = addInput('wr_full', wrFull);
    rdEmpty = addInput('rd_empty', rdEmpty);
    rdData = addInput('rd_data', rdData, width: 64);
    final cs = <McbClient>[];
    for (var i = 0; i < clients; i++) {
      final f = from[i];
      cs.add(McbClient(
        addInput('cmdValid$i', f.cmdValid),
        addInput('cmdWrite$i', f.cmdWrite),
        addInput('cmdAddr$i', f.cmdAddr, width: 32),
        addInput('cmdData$i', f.cmdData, width: 32),
        addInput('cmdMask$i', f.cmdMask, width: 4),
      ));
      addOutput('cmdReady$i');
      addOutput('rValid$i');
    }
    addOutput('rData', width: 32);
    for (final (n, w) in [
      ('cmd_en', 1), ('cmd_instr', 3), ('cmd_bl', 6), ('cmd_byte_addr', 30),
      ('wr_en', 1), ('wr_mask', 8), ('wr_data', 64), ('rd_en', 1),
    ]) {
      addOutput(n, width: w);
    }
    _build(clk, reset, cs, cmdFull, wrFull, rdEmpty, rdData);
  }

  void _build(Logic clk, Logic reset, List<McbClient> cs, Logic cmdFull,
      Logic wrFull, Logic rdEmpty, Logic rdData) {
    Logic c(int v, int w) => Const(v, width: w);
    final cb = clients <= 1 ? 1 : (clients - 1).bitLength;

    // idle; a write's data into the queue; its command; a read's command;
    // the read's words (beat 0-3)
    const sIdle = 0, sWData = 1, sWCmd = 2, sRCmd = 3, sRData = 4;
    final state = Logic(name: 'state', width: 3);
    final turn = Logic(name: 'turn', width: cb); // who is first in line
    final who = Logic(name: 'who', width: cb); // the client served
    final addr = Logic(name: 'addr', width: 32);
    final data = Logic(name: 'data', width: 32);
    final mask = Logic(name: 'mask', width: 4);
    final beat = Logic(name: 'beat', width: 2);

    // The client taken: the lowest asking at or after turn, else the lowest
    // asking
    final asking = [for (final x in cs) x.cmdValid];
    Logic pickHi = c(0, cb), pickLo = c(0, cb);
    Logic anyHi = c(0, 1), any = c(0, 1);
    for (var i = clients - 1; i >= 0; i--) {
      final hiOk = asking[i] & c(i, cb).gte(turn);
      pickHi = mux(hiOk, c(i, cb), pickHi);
      anyHi = anyHi | hiOk;
      pickLo = mux(asking[i], c(i, cb), pickLo);
      any = any | asking[i];
    }
    final pick = mux(anyHi, pickHi, pickLo).named('pick');
    final idle = state.eq(c(sIdle, 3));
    final take = idle & any;
    Logic field(Logic Function(McbClient) f, int w) {
      var r = c(0, w);
      for (var j = 0; j < clients; j++) {
        r = mux(pick.eq(c(j, cb)), f(cs[j]), r);
      }
      return r;
    }

    for (var j = 0; j < clients; j++) {
      cmdReady(j) <= take & pick.eq(c(j, cb));
      rValid(j) <= state.eq(c(sRData, 3)) & ~rdEmpty & who.eq(c(j, cb));
    }

    // The port
    final hi = addr[2];
    wrEn <= state.eq(c(sWData, 3)) & ~wrFull;
    wrData <= [data, data].swizzle();
    // Mask: 1 = not written; the word's half takes the client's mask
    wrMask <= mux(hi, [~mask, c(0xF, 4)].swizzle(), [c(0xF, 4), ~mask].swizzle());
    final wCmd = state.eq(c(sWCmd, 3));
    final rCmd = state.eq(c(sRCmd, 3));
    cmdEn <= (wCmd | rCmd) & ~cmdFull;
    cmdInstr <= mux(rCmd, c(1, 3), c(0, 3)); // 001 read, 000 write
    cmdBl <= mux(rCmd, c(1, 6), c(0, 6)); // words - 1
    cmdByteAddr <= mux(rCmd, [addr.slice(29, 4), c(0, 4)].swizzle(), [addr.slice(29, 3), c(0, 3)].swizzle());
    // A 64-bit word goes after its second half
    final rStep = state.eq(c(sRData, 3)) & ~rdEmpty;
    rdEn <= rStep & beat[0];
    rData <= mux(beat[0], rdData.slice(63, 32), rdData.slice(31, 0));

    Sequential(clk, reset: reset, resetValues: {
      state: c(sIdle, 3),
      turn: c(0, cb),
      who: c(0, cb),
      addr: c(0, 32),
      data: c(0, 32),
      mask: c(0, 4),
      beat: c(0, 2),
    }, [
      Case(state, [
        CaseItem(c(sIdle, 3), [
          If(take, then: [
            who < pick,
            turn < mux(pick.eq(c(clients - 1, cb)), c(0, cb), pick + c(1, cb)),
            addr < field((x) => x.cmdAddr, 32),
            data < field((x) => x.cmdData, 32),
            mask < field((x) => x.cmdMask, 4),
            state < mux(field((x) => x.cmdWrite, 1), c(sWData, 3), c(sRCmd, 3)),
          ]),
        ]),
        CaseItem(c(sWData, 3), [If(~wrFull, then: [state < c(sWCmd, 3)])]),
        CaseItem(c(sWCmd, 3), [If(~cmdFull, then: [state < c(sIdle, 3)])]),
        CaseItem(c(sRCmd, 3), [If(~cmdFull, then: [beat < c(0, 2), state < c(sRData, 3)])]),
        CaseItem(c(sRData, 3), [
          If(rStep, then: [
            beat < beat + c(1, 2),
            If(beat.eq(c(3, 2)), then: [state < c(sIdle, 3)]),
          ]),
        ]),
      ]),
    ]);
  }
}
