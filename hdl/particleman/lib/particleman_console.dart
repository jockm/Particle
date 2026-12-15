// =============================================================================
// File: hdl/particleman/lib/particleman_console.dart
// Architecture: ParticleMan on Particle cores
// Description: Core 0's console: a UART with a FIFO each way, on core 0's
//              channel 0.
// =============================================================================
//
// psim's channel 0 takes a write at once, and StubOS writes the console with
// plain FIFO.Ws. A UART takes about 250 cycles a byte at 1 Mbaud and 25 MHz,
// and a FIFO.W the network interface can't take is dropped; so the console
// has a 256-byte transmit FIFO, and FIFO.W waits while it is full
// (pushWait). Received bytes wait in a 256-byte FIFO too.
//
// FIFO.STAT, as psim's channel 0: bit 0 when nothing has been received, bit
// 1 when the transmit FIFO is full (FIFO.TRYW then answers 0), and the bytes
// waiting in bits 15:8.

import 'package:particle_rohd/fifo_subsystem.dart';
import 'package:particle_rohd/uart.dart';
import 'package:rohd/rohd.dart';

class ParticleManConsole extends Module {
  Logic get txPin => output('txPin');
  Logic get popData => output('popData');
  Logic get statusWord => output('statusWord');
  Logic get pushWait => output('pushWait');

  /// The bytes the console sends and receives, for simulation
  Logic get sent => output('sent');
  Logic get sentValid => output('sentValid');

  ParticleManConsole({
    required Logic clk,
    required Logic reset,
    required Logic rxPin,
    required Logic pushEn,
    required Logic pushData,
    required Logic popEn,
    required int baudDivisor,
    super.name = 'particleman_console',
  }) {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    rxPin = addInput('rxPin', rxPin);
    pushEn = addInput('pushEn', pushEn);
    pushData = addInput('pushData', pushData, width: 32);
    popEn = addInput('popEn', popEn);
    addOutput('txPin');
    addOutput('popData', width: 32);
    addOutput('statusWord', width: 32);
    addOutput('pushWait');
    addOutput('sent', width: 8);
    addOutput('sentValid');

    final chan = Const(0, width: 2);
    final txPop = Logic(name: 'txPop');
    final rxTake = Logic(name: 'rxTake');
    final rxByte = Logic(name: 'rxByte', width: 8);

    final tx = ParticleFifoSubsystem(
      clk: clk,
      reset: reset,
      chanSelect: chan,
      pushData: pushData,
      pushEn: pushEn,
      popEn: txPop,
      channels: 1,
      name: 'console_tx',
    );
    final uart = ParticleUartTransceiver(
      clk: clk,
      reset: reset,
      rxPin: rxPin,
      txData: tx.popData.slice(7, 0),
      txValid: txPop,
      rxReady: rxTake,
      baudDivisor: Const(baudDivisor, width: 16),
      name: 'console_uart',
    );
    final rx = ParticleFifoSubsystem(
      clk: clk,
      reset: reset,
      chanSelect: chan,
      pushData: rxByte.zeroExtend(32),
      pushEn: rxTake,
      popEn: popEn,
      channels: 1,
      name: 'console_rx',
    );
    txPop <= ~tx.empty & uart.output('txReady');
    rxByte <= uart.output('rxData');
    rxTake <= uart.output('rxValid') & ~rx.full;

    txPin <= uart.output('txPin');
    popData <= rx.popData;
    pushWait <= tx.full;
    statusWord <= [
      Const(0, width: 16),
      rx.statusWord.slice(15, 8),
      Const(0, width: 6),
      tx.full,
      rx.empty,
    ].concat();
    sent <= tx.popData.slice(7, 0);
    sentValid <= txPop;
  }
}
