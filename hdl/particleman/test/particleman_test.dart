// hdl/particleman's tests: the board file, the configuration's checks, the
// system builds, the console sends what core 0 writes and takes what it
// receives, the MAC's transmitter looped into its receiver, the MDIO
// port's frames, and the SPI flash port's reads from a flash model.
// The whole system runs the kernel test in Verilator (make
// test-particleman-hdl): ROHD's simulator is too slow for it.

import 'dart:async';
import 'dart:io';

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

    test('the SPI flash: its pins, and the system\'s ports for it (PM-698)', () {
      final b = ParticleManBoard.panoG2C;
      final v = b.topVerilog(coreModule: 'core', systemHz: 25000000, phyOut: true, flash: true);
      expect(v, contains('output wire flash_cs_n'));
      expect(v, contains('.flash_miso(flash_miso)'));
      final u = b.ucf(phyOut: true, flash: true);
      expect(u, contains('"flash_cs_n" LOC = "T5"'));
      expect(u, contains('"flash_sck" LOC = "Y21"'));
      expect(u, contains('"flash_mosi" LOC = "AB20"'));
      expect(u, contains('"flash_miso" LOC = "AA20"'));
      expect(b.ucf(phyOut: true).contains('flash_'), equals(false));
    });

    test('StubOS\'s defines in make/particleman.mk are the board file\'s factory blocks (PM-697)', () {
      final mk = File('../../make/particleman.mk').readAsStringSync();
      for (final b in ParticleManBoard.all) {
        final line = mk.split('\n').firstWhere((l) => l.startsWith('PM_BOARD_DEFINES_${b.name} '),
            orElse: () => '');
        final given = RegExp(r'-D PmFlashFactory[AB]=(0x[0-9A-Fa-f]+)')
            .allMatches(line)
            .map((m) => int.parse(m.group(1)!))
            .toList();
        expect(given, equals(b.flash?.factoryBlocks ?? const <int>[]));
      }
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

    test('every core says how many cores there are, up to the last worker\'s (PM-739)', () {
      const small = ParticleManConfig.panoG2Step1;
      expect(small.cpu(0).cpuinfoCounts >> 16, equals(5));
      const full = ParticleManConfig(workers: 8, ioCore: true, dram: true);
      for (final core in full.ringOrder) {
        expect(full.cpu(core).cpuinfoCounts >> 16, equals(10));
      }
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

  test('with the I/O core (step 2): core 1, its 8 KiB, the MAC, MDIO and the PHY\'s lines', () async {
    const config = ParticleManConfig(workers: 2, core0Bytes: 16 * 1024, workerBytes: 16 * 1024, ioCore: true);
    expect(config.ringOrder, equals([0, 1, 2, 3]));
    expect(config.cpu(1).tcmSizeBytes, equals(8 * 1024));
    expect(config.cpu(1).enableMultiplier, equals(false));
    final top = ParticleManTop(
      clk: Logic(name: 'clk'),
      resetN: Logic(name: 'reset_n'),
      ftdiRxPin: Logic(name: 'ftdi_rx_pin'),
      gpioRxPin: Logic(name: 'gpio_rx_pin'),
      config: config,
      core0Image: const [0, 0, 0, 0],
      workerImage: const [0, 0, 0, 0],
      ioImage: const [0, 0, 0, 0],
      miiTxClk: Logic(name: 'mii_tx_clk'),
      miiRxClk: Logic(name: 'mii_rx_clk'),
      miiRxDv: Logic(name: 'mii_rx_dv'),
      miiRxEr: Logic(name: 'mii_rx_er'),
      miiRxd: Logic(name: 'mii_rxd', width: 4),
      mdioIn: Logic(name: 'mdio_in'),
    );
    await top.build();
    expect(top.cores.containsKey(1), isTrue);
    expect(top.mac != null, isTrue);
    expect(top.mdio != null, isTrue);
    final sv = top.dumpSystemVerilog();
    for (final port in ['mii_tx_clk', 'mii_rxd', 'mii_txd', 'mdc', 'mdio_oe']) {
      expect(sv, contains(port));
    }
    final files = ParticleManTop.memoryBankFiles(config, const [1, 2, 3, 4], const [5, 6, 7, 8], const [9]);
    expect(files.length, equals(8));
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

  group('the MAC (PM-695), its transmitter looped into its receiver', () {
    // The words a frame is sent as: the length, then the bytes after two of
    // padding, four to a word, network order
    List<int> pack(List<int> bytes) {
      final padded = [0, 0, ...bytes];
      while (padded.length % 4 != 0) {
        padded.add(0);
      }
      return [
        for (var i = 0; i < padded.length; i += 4)
          (padded[i] << 24) | (padded[i + 1] << 16) | (padded[i + 2] << 8) | padded[i + 3],
      ];
    }

    List<int> unpack(List<int> words) => [
          for (final w in words) ...[(w >> 24) & 0xFF, (w >> 16) & 0xFF, (w >> 8) & 0xFF, w & 0xFF],
        ];

    // Sends [frames] and returns the frames received (bytes, FCS last), with
    // [corrupt] flipping one bit of the line at that PHY clock cycle of the first
    Future<List<List<int>>> loop(List<List<int>> frames, {int? corrupt}) async {
      final clk = SimpleClockGenerator(10).clk; // the system's
      final phy = SimpleClockGenerator(14).clk; // the PHY's, TX_CLK and RX_CLK
      final reset = Logic(name: 'reset');
      final pushEn = Logic(name: 'push_en');
      final pushData = Logic(name: 'push_data', width: 32);
      final popEn = Logic(name: 'pop_en');
      final txEn = Logic(name: 'tx_en_line');
      final txd = Logic(name: 'txd_line', width: 4);
      final flip = Logic(name: 'flip');
      final mac = ParticleManMiiMac(
        clk: clk,
        reset: reset,
        pushEn: pushEn,
        pushData: pushData,
        popEn: popEn,
        txClk: phy,
        rxClk: phy,
        rxDv: txEn,
        rxEr: Const(0),
        rxd: txd ^ [Const(0, width: 3), flip].swizzle(),
      );
      txEn <= mac.txEn;
      txd <= mac.txd;
      await mac.build();
      reset.inject(1);
      pushEn.inject(0);
      pushData.inject(0);
      popEn.inject(0);
      flip.inject(0);
      Simulator.setMaxSimTime(400000);
      unawaited(Simulator.run());
      Future<void> cycles(int n) async {
        for (var i = 0; i < n; i++) {
          await clk.nextPosedge;
        }
      }

      await cycles(4);
      reset.inject(0);
      await cycles(8);
      if (corrupt != null) {
        var n = 0;
        phy.posedge.listen((_) {
          n++;
          flip.inject(n == corrupt ? 1 : 0);
        });
      }
      for (final f in frames) {
        for (final w in [f.length, ...pack(f)]) {
          pushEn.inject(1);
          pushData.inject(w);
          await cycles(1);
          while (mac.pushWait.value.toInt() == 1) {
            await cycles(1);
          }
        }
        pushEn.inject(0);
      }
      // Each frame takes about (16 + 2 * max(60, n) + 8 + 24) TX_CLK cycles
      var phyCycles = 0;
      for (final f in frames) {
        phyCycles += 48 + 2 * (f.length < 60 ? 60 : f.length) + 20;
      }
      await cycles(phyCycles * 14 ~/ 10 + 200);
      final got = <List<int>>[];
      Future<int> pop() async {
        final w = mac.popData.value.toInt();
        popEn.inject(1);
        await cycles(1);
        popEn.inject(0);
        await cycles(1);
        return w;
      }

      while (mac.statusWord.value.toInt() & 1 == 0) {
        final header = await pop();
        final len = header & 0xFFFF;
        final words = header >> 16;
        final body = <int>[for (var i = 0; i < words; i++) await pop()];
        final bytes = unpack(body).sublist(2, 2 + len + 4);
        got.add(bytes);
      }
      await Simulator.endSimulation();
      return got;
    }

    List<int> frame(int n, int seed) => [for (var i = 0; i < n; i++) (i * 7 + seed) & 0xFF];

    List<int> withFcs(List<int> bytes) {
      final crc = particleManCrc32(bytes);
      return [...bytes, crc & 0xFF, (crc >> 8) & 0xFF, (crc >> 16) & 0xFF, crc >> 24];
    }

    test('a 61-byte frame comes back whole, with its FCS', () async {
      final f = frame(61, 3);
      final got = await loop([f]);
      expect(got.length, equals(1));
      expect(got[0], equals(withFcs(f)));
    });

    test('a short frame is padded with zeros to 60 bytes', () async {
      final f = frame(20, 9);
      final got = await loop([f]);
      expect(got.length, equals(1));
      expect(got[0], equals(withFcs([...f, for (var i = 20; i < 60; i++) 0])));
    });

    test('two frames back to back', () async {
      final a = frame(64, 1), b = frame(100, 2);
      final got = await loop([a, b]);
      expect(got.length, equals(2));
      expect(got[0], equals(withFcs(a)));
      expect(got[1], equals(withFcs(b)));
    });

    test('a frame with a bit flipped on the line is dropped, the next one kept', () async {
      final b = frame(70, 6);
      final got = await loop([frame(60, 5), b], corrupt: 60);
      expect(got.length, equals(1));
      expect(got[0], equals(withFcs(b)));
    });
  });

  test('with the SPI flash port: core 0\'s channel 3, and its lines; not with the bring-up counters', () async {
    const config = ParticleManConfig(workers: 1, core0Bytes: 16 * 1024, workerBytes: 16 * 1024);
    ParticleManTop make({bool debug = false}) => ParticleManTop(
          clk: Logic(name: 'clk'),
          resetN: Logic(name: 'reset_n'),
          ftdiRxPin: Logic(name: 'ftdi_rx_pin'),
          gpioRxPin: Logic(name: 'gpio_rx_pin'),
          config: config,
          core0Image: const [0, 0, 0, 0],
          workerImage: const [0, 0, 0, 0],
          flashMiso: Logic(name: 'flash_miso'),
          debugCounters: debug,
        );
    final top = make();
    await top.build();
    expect(top.flash != null, isTrue);
    final sv = top.dumpSystemVerilog();
    for (final port in ['flash_cs_n', 'flash_sck', 'flash_mosi', 'flash_miso']) {
      expect(sv, contains(port));
    }
    var refused = false;
    try {
      make(debug: true);
    } on ArgumentError {
      refused = true;
    }
    expect(refused, isTrue);
  });

  group('the SPI flash port (PM-698)', () {
    // A flash holding [bytes] from address 0 (0xFF past them), in SPI mode 0:
    // it takes MOSI as SCK rises and gives each data bit as SCK falls. Runs
    // the reads at [addresses] one after another; returns the status word
    // after each, and the command bytes the flash saw for each
    Future<(List<int>, List<List<int>>)> run(List<int> addresses, List<int> bytes) async {
      final clk = SimpleClockGenerator(2).clk;
      final reset = Logic(name: 'reset');
      final cmdEn = Logic(name: 'cmd_en');
      final cmdW = Logic(name: 'cmd', width: 32);
      final miso = Logic(name: 'miso');
      final f = ParticleManSpiFlash(clk: clk, reset: reset, cmdEn: cmdEn, cmd: cmdW, miso: miso);
      await f.build();
      reset.inject(1);
      cmdEn.inject(0);
      cmdW.inject(0);
      miso.inject(1);
      Simulator.setMaxSimTime(100000);
      unawaited(Simulator.run());
      Future<void> cycles(int n) async {
        for (var i = 0; i < n; i++) {
          await clk.nextPosedge;
        }
      }

      // The flash
      var taken = 0; // bits taken since CS fell
      var inWord = 0;
      final seen = <List<int>>[];
      f.csN.negedge.listen((_) {
        taken = 0;
        inWord = 0;
        seen.add([]);
      });
      f.sck.posedge.listen((_) {
        if (f.csN.value.toInt() != 0) return;
        if (taken < 32) {
          inWord = (inWord << 1) | f.mosi.value.toInt();
          if (taken % 8 == 7) seen.last.add(inWord & 0xFF);
        }
        taken++;
      });
      f.sck.negedge.listen((_) {
        if (f.csN.value.toInt() != 0 || taken < 32) return;
        final k = taken - 32; // the data bit to give, 0..15
        final address = (inWord & 0xFFFFFF) + (k >> 3);
        final byte = address < bytes.length ? bytes[address] : 0xFF;
        miso.inject((byte >> (7 - (k & 7))) & 1);
      });

      await cycles(3);
      reset.inject(0);
      final statuses = <int>[];
      for (final a in addresses) {
        cmdEn.inject(1);
        cmdW.inject(a);
        await cycles(1);
        cmdEn.inject(0);
        await cycles(48 * 2 * ParticleManSpiFlash.halfPeriod + 10);
        statuses.add(f.statusWord.value.toInt());
        expect(f.csN.value.toInt(), equals(1));
      }
      await Simulator.endSimulation();
      return (statuses, seen);
    }

    test('a read: READ and the address, then two bytes, big-endian', () async {
      final bytes = [for (var i = 0; i < 16; i++) 0x10 + i];
      final (statuses, seen) = await run([0x000004], bytes);
      expect(seen.length, equals(1));
      expect(seen[0], equals([0x03, 0x00, 0x00, 0x04]));
      expect(statuses, equals([0x40001415]));
    });

    test('reads one after another, and a high address', () async {
      final bytes = [0x10, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x1C];
      final (statuses, seen) = await run([0x000000, 0x000006, 0x6C0000], bytes);
      expect(seen.expand((c) => c).toList(), equals([
        0x03, 0x00, 0x00, 0x00, //
        0x03, 0x00, 0x00, 0x06,
        0x03, 0x6C, 0x00, 0x00,
      ]));
      expect(statuses, equals([0x40001000, 0x4000001C, 0x4000FFFF]));
    });
  });

  group('the MDIO port (PM-696)', () {
    // Runs one command; returns the bits on the line as MDC rose (while the
    // MAC drove it) and the status word after. A read's PHY answers [answer]
    Future<(List<int>, int)> run(int cmd, {int answer = 0}) async {
      final clk = SimpleClockGenerator(2).clk;
      final reset = Logic(name: 'reset');
      final cmdEn = Logic(name: 'cmd_en');
      final cmdW = Logic(name: 'cmd', width: 32);
      final mdioIn = Logic(name: 'mdio_in');
      final m = ParticleManMdio(clk: clk, reset: reset, cmdEn: cmdEn, cmd: cmdW, mdioIn: mdioIn);
      await m.build();
      reset.inject(1);
      cmdEn.inject(0);
      cmdW.inject(0);
      mdioIn.inject(1);
      Simulator.setMaxSimTime(20000);
      unawaited(Simulator.run());
      Future<void> cycles(int n) async {
        for (var i = 0; i < n; i++) {
          await clk.nextPosedge;
        }
      }

      await cycles(3);
      reset.inject(0);
      final seen = <int>[];
      var rises = 0;
      m.mdc.posedge.listen((_) {
        if (m.mdioOe.value.toInt() == 1) seen.add(m.mdioOut.value.toInt());
        rises++;
      });
      // The PHY drives a read's data after MDC rises: bit k of the frame
      // (48..63) is there for the k-th rise
      m.mdc.negedge.listen((_) {
        final k = rises; // the next rise's bit
        if (k >= 48 && k < 64) mdioIn.inject((answer >> (63 - k)) & 1);
      });
      cmdEn.inject(1);
      cmdW.inject(cmd);
      await cycles(1);
      cmdEn.inject(0);
      await cycles(64 * 2 * ParticleManMdio.halfPeriod + 20);
      final status = m.statusWord.value.toInt();
      await Simulator.endSimulation();
      return (seen, status);
    }

    List<int> bits(int v, int n) => [for (var i = n - 1; i >= 0; i--) (v >> i) & 1];

    test('a write: preamble, 01, 01, the PHY, the register, 10, the data', () async {
      final (seen, status) = await run((1 << 30) | (3 << 25) | (9 << 20) | 0x1E00);
      expect(seen, equals([
        ...List.filled(32, 1), ...bits(1, 2), ...bits(1, 2), ...bits(3, 5), ...bits(9, 5),
        ...bits(2, 2), ...bits(0x1E00, 16),
      ]));
      expect(status >> 31, equals(0));
    });

    test('a read: the MAC lets go at the turnaround and takes the PHY\'s 16 bits', () async {
      final (seen, status) = await run((2 << 30) | (1 << 25) | (2 << 20), answer: 0x0141);
      expect(seen, equals([
        ...List.filled(32, 1), ...bits(1, 2), ...bits(2, 2), ...bits(1, 5), ...bits(2, 5),
      ]));
      expect(status & 0xFFFF, equals(0x0141));
      expect(status >> 31, equals(0));
    });
  });
}
