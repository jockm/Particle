// =============================================================================
// File: hdl/particleman/lib/particleman_spi_flash.dart
// Description: The SPI flash port (PM-698): core 0 reads the board's SPI
//              flash through it, two bytes at a time, to find the factory
//              MAC address (PM-697). Read only: it sends only READ (0x03),
//              so it can't change the FPGA's configuration in the flash.
//              SCK at the system's clock / 8 (3.1 MHz at 25 MHz).
// =============================================================================
//
// A command word (cmdEn): bits 23:0 the byte address. statusWord: bit 31
// busy, bit 30 always 1 (the port is there: an unused channel reads 1), bits
// 15:0 the two bytes last read, big-endian (the byte at the address in 15:8). A command given while busy is ignored. Core 0's channel
// 3 (PmChanCore0Flash): FIFO.W gives the command, FIFO.STAT reads the status.
//
// Each read: CS low, then 48 bits in SPI mode 0 (SCK idle low): READ and the
// address, 32 bits the flash takes as SCK rises, then 16 bits it gives as
// SCK falls; then CS high. The port changes MOSI as SCK falls, and takes
// each data bit just before the next fall, through two flip-flops: two
// system cycles before the fall, in the middle of SCK's high half.

import 'package:rohd/rohd.dart';

class ParticleManSpiFlash extends Module {
  /// System clock cycles per half of an SCK cycle
  static const halfPeriod = 4;

  /// The flash's command: READ, at most 20 MHz on an M25P64 and M25P128
  static const readCommand = 0x03;

  Logic get statusWord => output('statusWord');
  Logic get csN => output('csN');
  Logic get sck => output('sck');
  Logic get mosi => output('mosi');

  ParticleManSpiFlash({
    required Logic clk,
    required Logic reset,
    required Logic cmdEn,
    required Logic cmd,
    required Logic miso,
    super.name = 'particleman_spi_flash',
  }) {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    cmdEn = addInput('cmdEn', cmdEn);
    cmd = addInput('cmd', cmd, width: 32);
    miso = addInput('miso', miso);
    addOutput('statusWord', width: 32);
    addOutput('csN');
    addOutput('sck');
    addOutput('mosi');

    final busy = Logic(name: 'busy');
    final shift = Logic(name: 'shift', width: 48);
    final bit = Logic(name: 'bit', width: 6); // the bit on the line, 0..47
    final div = Logic(name: 'div', width: 3);
    final sckHigh = Logic(name: 'sck_q');
    final data = Logic(name: 'data', width: 16);
    final inS1 = Logic(name: 'miso_s1');
    final inS2 = Logic(name: 'miso_s2');

    final frame = [
      Const(readCommand, width: 8),
      cmd.getRange(0, 24),
      Const(0, width: 16),
    ].swizzle();
    final edge = div.eq(Const(halfPeriod - 1, width: 3));
    final falling = edge & sckHigh;
    final last = bit.eq(Const(47, width: 6));
    Sequential(clk, reset: reset, [
      inS1 < miso,
      inS2 < inS1,
      If(~busy, then: [
        sckHigh < Const(0),
        div < Const(0, width: 3),
        If(cmdEn, then: [
          busy < Const(1),
          shift < frame,
          bit < Const(0, width: 6),
        ]),
      ], orElse: [
        div < div + 1,
        If(edge, then: [div < Const(0, width: 3), sckHigh < ~sckHigh]),
        If(falling, then: [
          // The data bits: the flash gave each as SCK last fell
          If(bit.gte(Const(32, width: 6)), then: [
            data < [data.getRange(0, 15), inS2].swizzle(),
          ]),
          If(last, then: [
            busy < Const(0),
          ], orElse: [
            bit < bit + 1,
            shift < [shift.getRange(0, 47), Const(0)].swizzle(),
          ]),
        ]),
      ]),
    ]);
    csN <= ~busy;
    sck <= sckHigh;
    mosi <= busy & shift[47];
    statusWord <= [busy, Const(1), Const(0, width: 14), data].swizzle();
  }
}
