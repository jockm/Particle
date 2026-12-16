// hdl/particleman's tests: the configuration's checks, the system builds,
// and the console sends what core 0 writes and takes what it receives.
// The whole system runs the kernel test in Verilator (make
// test-particleman-hdl): ROHD's simulator is too slow for it.

import 'dart:async';

import 'package:particleman_rohd/particleman_rohd.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  group('the board file (PM-699)', () {
    test('the Pano G2 rev C: the PHY out of reset, a PLL to 25 MHz', () {
      final b = ParticleManBoard.byName('panog2c');
      final v = b.topVerilog(coreModule: 'core', systemHz: 25000000, phyOut: true);
      expect(v, contains('assign eth_rst_n = 1\'b1;'));
      expect(v, contains('PLL_BASE'));
      expect(v, contains('.CLKIN_PERIOD(8.0)'));
      expect(v, contains('in_reset = !btn_known || btn_pressed || !locked_s2'));
      expect(v, contains('locked_s1 <= pll_locked;'));
      final u = b.ucf(phyOut: true);
      expect(u, contains('PERIOD "clk" 6.4 ns'));
      expect(u, contains('"eth_rst_n" LOC = "R11"'));
      expect(u, contains('NET "pll_locked" TIG;'));
      expect(u, contains('"uart_rx"   LOC = "C17"'));
    });

    test('with the PHY held in reset: step 1, no PLL, 32 ns', () {
      final b = ParticleManBoard.panoG2C;
      final v = b.topVerilog(coreModule: 'core', systemHz: 25000000, phyOut: false);
      expect(v, contains('assign eth_rst_n = 1\'b0;'));
      expect(v.contains('PLL_BASE'), equals(false));
      expect(b.ucf(phyOut: false), contains('PERIOD "clk" 32.0 ns'));
    });

    test('an unknown board is refused', () {
      var refused = false;
      try {
        ParticleManBoard.byName('colorlight');
      } on ArgumentError {
        refused = true;
      }
      expect(refused, isTrue);
    });
  });

  group('the configuration', () {
    test('the Pano G2 step 1 build is core 0 and workers 2 to 4', () {
      const c = ParticleManConfig.panoG2Step1;
      c.validate();
      expect(c.ringOrder, equals([0, 2, 3, 4]));
      expect(c.consoleBaudDivisor, equals(25));
      expect(c.cpu(3).coreId, equals(3));
      expect(c.cpu(0).tcmSizeBytes, equals(256 * 1024));
      expect(c.cpu(2).tcmSizeBytes, equals(64 * 1024));
    });

    test('what it refuses', () {
      for (final bad in [
        const ParticleManConfig(workers: 0),
        const ParticleManConfig(core0Bytes: 100000),
        const ParticleManConfig(workerBytes: 8 * 1024),
        const ParticleManConfig(clockHz: 25000000, consoleBaud: 3000000),
      ]) {
        var refused = false;
        try {
          bad.validate();
        } on ArgumentError {
          refused = true;
        }
        expect(refused, isTrue);
      }
    });
  });

  test('the system builds: a memory, a network interface and a core each', () async {
    const config = ParticleManConfig(workers: 2, core0Bytes: 16 * 1024, workerBytes: 16 * 1024);
    final top = ParticleManTop(
      clk: Logic(name: 'clk'),
      resetN: Logic(name: 'reset_n'),
      ftdiRxPin: Logic(name: 'ftdi_rx_pin'),
      gpioRxPin: Logic(name: 'gpio_rx_pin'),
      config: config,
      core0Image: const [0, 0, 0, 0],
      workerImage: const [0, 0, 0, 0],
    );
    await top.build();
    final sv = top.dumpSystemVerilog();
    expect(sv, contains('module particleman_top'));
    for (final id in [0, 2, 3]) {
      expect(top.cores.containsKey(id), isTrue);
      expect(top.memories.containsKey(id), isTrue);
    }
    final files = ParticleManTop.memoryBankFiles(config, const [1, 2, 3, 4], const [5, 6, 7, 8]);
    expect(files.length, equals(6));
  });

  test('the console sends what is pushed (a newline as CR LF), and takes what it receives', () async {
    const divisor = 4;
    final clk = SimpleClockGenerator(2).clk;
    final reset = Logic(name: 'reset');
    final rxPin = Logic(name: 'rx_pin');
    final pushEn = Logic(name: 'push_en');
    final pushData = Logic(name: 'push_data', width: 32);
    final popEn = Logic(name: 'pop_en');
    final console = ParticleManConsole(
      clk: clk,
      reset: reset,
      rxPin: rxPin,
      pushEn: pushEn,
      pushData: pushData,
      popEn: popEn,
      baudDivisor: divisor,
    );
    await console.build();
    reset.inject(1);
    rxPin.inject(1);
    pushEn.inject(0);
    pushData.inject(0);
    popEn.inject(0);
    Simulator.setMaxSimTime(4000);
    unawaited(Simulator.run());

    Future<void> cycles(int n) async {
      for (var i = 0; i < n; i++) {
        await clk.nextPosedge;
      }
    }

    await cycles(3);
    reset.inject(0);
    // Three bytes pushed back to back: none lost while the UART is busy
    final sent = <int>[];
    var line = <int>[];
    clk.posedge.listen((_) => line.add(console.txPin.value.toInt()));
    for (final b in 'Hi\n'.codeUnits) {
      pushEn.inject(1);
      pushData.inject(b);
      await cycles(1);
    }
    pushEn.inject(0);
    await cycles(divisor * 10 * 4 + 20);
    // Decode the line: a start bit, eight data bits, a stop bit
    var i = 0;
    while (i < line.length) {
      if (line[i] == 0) {
        var byte = 0;
        for (var b = 0; b < 8; b++) {
          byte |= line[i + divisor + divisor ~/ 2 + b * divisor] << b;
        }
        sent.add(byte);
        i += divisor * 10;
      } else {
        i++;
      }
    }
    // The newline goes out as CR LF
    expect(String.fromCharCodes(sent), equals('Hi\r\n'));

    // A byte typed: FIFO.STAT's bit 0 clears, and it pops
    expect(console.statusWord.value.toInt() & 1, equals(1));
    final bits = [0, for (var b = 0; b < 8; b++) (0x41 >> b) & 1, 1];
    for (final bit in bits) {
      rxPin.inject(bit);
      await cycles(divisor);
    }
    await cycles(divisor * 2);
    expect(console.statusWord.value.toInt() & 1, equals(0));
    expect(console.popData.value.toInt() & 0xFF, equals(0x41));
    await Simulator.endSimulation();
  });
}
