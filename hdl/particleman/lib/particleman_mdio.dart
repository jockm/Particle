// =============================================================================
// File: hdl/particleman/lib/particleman_mdio.dart
// Description: The MDIO port (PM-696): the I/O core's firmware reads and
//              writes the Ethernet PHY's registers through it, to set the PHY
//              up for 100 Mbit/s and to see the link. Clause 22 frames, MDC
//              at the system's clock / 16 (1.56 MHz at 25 MHz; at most 2.5).
// =============================================================================
//
// A command word (cmdEn): bits 31:30 the operation (01 write, 10 read, as on
// the wire), 29:25 the PHY's address, 24:20 the register's, 15:0 the data to
// write. statusWord: bit 31 busy, bits 15:0 the data last read. A command
// given while busy is ignored.
//
// Each frame: 32 ones of preamble, then start (01), the operation, the PHY's
// and the register's addresses, the turnaround (10 for a write; for a read
// the PHY drives it: the MAC lets go of the line) and 16 bits of data. The
// MAC changes MDIO while MDC is low; the PHY takes it as MDC rises, and on a
// read the MAC takes the PHY's bits as MDC rises.

import 'package:rohd/rohd.dart';

class ParticleManMdio extends Module {
  /// System clock cycles per half of an MDC cycle
  static const halfPeriod = 8;

  Logic get statusWord => output('statusWord');
  Logic get mdc => output('mdc');
  Logic get mdioOut => output('mdioOut');
  Logic get mdioOe => output('mdioOe');

  ParticleManMdio({
    required Logic clk,
    required Logic reset,
    required Logic cmdEn,
    required Logic cmd,
    required Logic mdioIn,
    super.name = 'particleman_mdio',
  }) {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    cmdEn = addInput('cmdEn', cmdEn);
    cmd = addInput('cmd', cmd, width: 32);
    mdioIn = addInput('mdioIn', mdioIn);
    addOutput('statusWord', width: 32);
    addOutput('mdc');
    addOutput('mdioOut');
    addOutput('mdioOe');

    final busy = Logic(name: 'busy');
    final read = Logic(name: 'is_read');
    final shift = Logic(name: 'shift', width: 64);
    final bit = Logic(name: 'bit', width: 7); // the bit on the line, 0..63
    final div = Logic(name: 'div', width: 4);
    final clkHigh = Logic(name: 'mdc_q');
    final data = Logic(name: 'data', width: 16);
    final inS1 = Logic(name: 'mdio_in_s1');
    final inS2 = Logic(name: 'mdio_in_s2');
    final oe = Logic(name: 'oe');

    final isRead = cmd.getRange(30, 32).eq(Const(2, width: 2));
    // The frame: preamble, start, op, PHY, register, turnaround, data
    final frame = [
      Const(0xFFFFFFFF, width: 32),
      Const(1, width: 2),
      cmd.getRange(30, 32),
      cmd.getRange(25, 30),
      cmd.getRange(20, 25),
      Const(2, width: 2),
      cmd.getRange(0, 16),
    ].swizzle();
    final edge = div.eq(Const(halfPeriod - 1, width: 4));
    final rising = edge & ~clkHigh;
    final falling = edge & clkHigh;
    final last = bit.eq(Const(63, width: 7));
    Sequential(clk, reset: reset, [
      inS1 < mdioIn,
      inS2 < inS1,
      If(~busy, then: [
        clkHigh < Const(0),
        div < Const(0, width: 4),
        oe < Const(0),
        If(cmdEn, then: [
          busy < Const(1),
          read < isRead,
          shift < frame,
          bit < Const(0, width: 7),
          oe < Const(1),
        ]),
      ], orElse: [
        div < div + 1,
        If(edge, then: [div < Const(0, width: 4), clkHigh < ~clkHigh]),
        // As MDC rises, a read takes the PHY's data bits
        If(rising & read & bit.gte(Const(48, width: 7)), then: [
          data < [data.getRange(0, 15), inS2].swizzle(),
        ]),
        // As MDC falls, the next bit; on a read, let go at the turnaround
        If(falling, then: [
          If(last, then: [
            busy < Const(0),
            oe < Const(0),
          ], orElse: [
            bit < bit + 1,
            shift < [shift.getRange(0, 63), Const(0)].swizzle(),
            If(read & bit.eq(Const(45, width: 7)), then: [oe < Const(0)]),
          ]),
        ]),
      ]),
    ]);
    mdc <= clkHigh;
    mdioOut <= shift[63];
    mdioOe <= oe;
    statusWord <= [busy, Const(0, width: 15), data].swizzle();
  }
}
