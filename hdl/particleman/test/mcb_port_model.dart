// =============================================================================
// File: hdl/particleman/test/mcb_port_model.dart
// Description: A model of one port of MIG's memory controller (the native
//              port, 64 bits), for hdl/particleman's tests (phase 10,
//              step 3).
// =============================================================================
//
// A command queue, a write queue and a read queue (first-word fall-through),
// the commands done in order after random delays, its full and empty flags
// as they come (at random too). The memory is [bytes], by the controller's
// address. It is driven at the falling edge, for the next rising one, from
// the outputs of [attach]'s module named as MIG's port signals without their
// cN_pM_ prefix (cmd_en, cmd_instr, cmd_bl, cmd_byte_addr, wr_en, wr_mask,
// wr_data, rd_en).

import 'dart:math';

import 'package:rohd/rohd.dart';

/// MIG's native port, modelled
class McbPortModel {
  final Map<int, int> bytes = {};
  final Random rng;
  final cmdFull = Logic(name: 'cmdFull');
  final wrFull = Logic(name: 'wrFull');
  final rdEmpty = Logic(name: 'rdEmpty');
  final rdData = Logic(name: 'rdData', width: 64);
  final _cmds = <(int, int, int)>[]; // instr, bl, addr
  final _wr = <(BigInt, int)>[];
  final _rd = <BigInt>[];
  int _delay = 0;
  (int, int, int, int)? _taken; // cmd_en, wr_en, rd_en as seen, applied next
  BigInt? _wrWord;
  int _wrMask = 0;
  (int, int, int)? _cmd;
  int reads = 0, writes = 0;

  /// What the port was given that MIG's would lose: a command or a write
  /// word into a full queue, a read from an empty one (tests expect none)
  final errors = <String>[];

  /// Slow: it does its commands later (so its queues fill)
  final bool slow;
  McbPortModel(int seed, {this.slow = false}) : rng = Random(seed);

  BigInt word64(int a) {
    var v = BigInt.zero;
    for (var i = 7; i >= 0; i--) {
      v = (v << 8) | BigInt.from(bytes[a + i] ?? 0);
    }
    return v;
  }

  void attach(Logic clk, Module top) {
    cmdFull.inject(0);
    wrFull.inject(0);
    rdEmpty.inject(1);
    rdData.inject(0);
    clk.negedge.listen((_) {
      // What the last rising edge took
      final t = _taken;
      if (t != null) {
        if (t.$1 == 1) {
          if (_cmds.length >= 4) errors.add('a command into a full command queue');
          _cmds.add(_cmd!);
        }
        if (t.$2 == 1) {
          if (_wr.length >= 64) errors.add('a word into a full write queue');
          _wr.add((_wrWord!, _wrMask));
        }
        if (t.$3 == 1) {
          if (_rd.isEmpty) {
            errors.add('a read from an empty read queue');
          } else {
            _rd.removeAt(0);
          }
        }
      }
      // The controller: the next command, after a delay
      if (_delay > 0) {
        _delay--;
      } else if (_cmds.isNotEmpty) {
        final (instr, bl, a) = _cmds.first;
        if (instr == 0) {
          if (_wr.length >= bl + 1) {
            _cmds.removeAt(0);
            for (var k = 0; k <= bl; k++) {
              final (w, m) = _wr.removeAt(0);
              for (var b = 0; b < 8; b++) {
                if ((m >> b) & 1 == 0) bytes[a + 8 * k + b] = ((w >> (8 * b)) & BigInt.from(0xFF)).toInt();
              }
            }
            writes++;
            _delay = slow ? 8 + rng.nextInt(24) : rng.nextInt(4);
          }
        } else if (_rd.length + bl + 1 <= 32) {
          _cmds.removeAt(0);
          for (var k = 0; k <= bl; k++) {
            _rd.add(word64(a + 8 * k));
          }
          reads++;
          _delay = slow ? 10 + rng.nextInt(30) : rng.nextInt(12);
        }
      }
      // The flags and the read queue's head, for the next edge: put, so the
      // arbiter's outputs follow at once (inject would apply them later in
      // this step, after they are read below)
      cmdFull.put(_cmds.length >= 4 || rng.nextInt(8) == 0 ? 1 : 0);
      wrFull.put(_wr.length >= 64 || rng.nextInt(8) == 0 ? 1 : 0);
      rdEmpty.put(_rd.isEmpty || rng.nextInt(6) == 0 ? 1 : 0);
      rdData.put(_rd.isEmpty ? BigInt.zero : _rd.first);
      // What the next edge takes (the arbiter's outputs, now settled)
      int v(String n) => top.output(n).value.toInt();
      _taken = (v('cmd_en'), v('wr_en'), v('rd_en'), 0);
      _cmd = (v('cmd_instr'), v('cmd_bl'), v('cmd_byte_addr'));
      _wrWord = top.output('wr_data').value.toBigInt();
      _wrMask = v('wr_mask');
    });
  }
}
