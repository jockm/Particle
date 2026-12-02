// =============================================================================
// File: hdl/parcore/lib/parcore_top.dart
// Architecture: Parcore Distributed RISC Pipeline & Conductor Supervisor
// Framework: Intel ROHD (Dart sdk >= 3.0.0)
// =============================================================================

import 'dart:math';
import 'package:rohd/rohd.dart';
import 'package:particle_rohd/constants.dart';
import 'package:particle_rohd/cpu_config.dart';
import 'package:particle_rohd/cpu_core.dart';
import 'package:particle_rohd/ghz/particle_ghz_core.dart';
import 'package:particle_rohd/ghz/sram_2p.dart';
import 'package:particle_rohd/network_interface.dart';
import 'package:particle_rohd/ring_interface.dart';
import 'package:particle_rohd/ring_router.dart';
import 'package:particle_rohd/uart.dart';
import 'package:parcore_rohd/parcore_config.dart';
import 'package:parcore_rohd/parcore_tcm.dart';
import 'package:parcore_rohd/spi_controller.dart';

class ParcoreTop extends Module {
  /// When set, the generated SystemVerilog loads each TCM from
  /// `<tcmInitDir>/<name>_tcm_bank0.hex` and `..._bank1.hex` ($readmemh)
  /// instead of from the binaries, so a test can change programs without
  /// rebuilding its Verilator model. Simulation always uses the binaries.
  final String? tcmInitDir;

  /// FTDI UART divisor: clock cycles per bit (clkFreqMhz MHz / ftdiBaud).
  final int ftdiDivisor;

  /// The console UART's divisor (clkFreqMhz MHz / consoleBaud).
  final int consoleDivisor;

  /// The SPI lines go to a flash that can be written (STATUS bit 9).
  final bool flashWritable;

  /// Cores 0 to 3 are ParticleGhzCore (road_to_ghz.md step B2b, 567), each
  /// with its instruction and data memories (ParticleSram2p, the image in
  /// both; the conductor's port writes both and reads the one the core
  /// uses), for Verilator; the conductor stays ParticleCpuCore. With
  /// [tcmInitDir] they load `<tcmInitDir>/<name>_ghz.hex` (one word a line
  /// from word 0).
  final bool ghzCores;

  Logic get clk => input('clk');
  Logic get reset => input('reset');

  // FTDI UART pins
  Logic get uartRx => input('uart_rx');
  Logic get uartTx => output('uart_tx');

  // The pmon console's UART (the conductor's; item 16), 115200 baud by
  // default
  Logic get consoleRx => input('console_rx');
  Logic get consoleTx => output('console_tx');

  // Physical SPI Flash Pins (ULX3S)
  Logic get spiCsN => output('spi_cs_n');
  Logic get spiSck => output('spi_sck');
  Logic get spiMosi => output('spi_mosi');
  Logic get spiMiso => input('spi_miso');

  // Board LEDs and buttons: the conductor shows boot progress and faults on
  // the LEDs, then hands them to the guest (core 3's I/O, 0x1000_0008).
  // Buttons, 1 = pressed: bit 0 FIRE1, 1 FIRE2, 2 UP, 3 DOWN, 4 LEFT, 5 RIGHT.
  Logic get leds => output('leds');
  Logic get buttons => input('buttons');

  // Diagnostic observability
  Logic get branchRedirectStrobe => output('branch_redirect_strobe');
  Logic get branchRedirectVector => output('branch_redirect_vector');

  ParcoreTop({
    required Logic clk,
    required Logic reset,
    required Logic uartRx,
    Logic? spiMiso,
    Logic? buttons,
    int clkFreqMhz = 25,
    int ftdiBaud = 1000000,
    Logic? consoleRx,
    int consoleBaud = 115200,
    this.flashWritable = false,
    this.ghzCores = false,
    List<int>? conductorBinary,
    List<int>? core0Binary,
    List<int>? core1Binary,
    List<int>? core2Binary,
    List<int>? core3Binary,
    this.tcmInitDir,
    super.name = 'parcore_top',
  })  : ftdiDivisor = (clkFreqMhz * 1000000 / ftdiBaud).round(),
        consoleDivisor = (clkFreqMhz * 1000000 / consoleBaud).round() {
    if (consoleDivisor < 2 || consoleDivisor > 0xFFFF) {
      throw ArgumentError('consoleBaud $consoleBaud gives divisor '
          '$consoleDivisor at $clkFreqMhz MHz; it must be 2 to 65535');
    }
    if (ftdiDivisor < 2 || ftdiDivisor > 0xFFFF) {
      throw ArgumentError('ftdiBaud $ftdiBaud gives divisor $ftdiDivisor '
          'at $clkFreqMhz MHz; it must be 2 to 65535');
    }
    addInput('clk', clk);
    addInput('reset', reset);
    addInput('uart_rx', uartRx);
    addInput('console_rx', consoleRx ?? Const(1));
    addInput('spi_miso', spiMiso ?? Const(0));
    addInput('buttons', buttons ?? Const(0, width: 6), width: 6);

    addOutput('uart_tx');
    addOutput('console_tx');
    addOutput('spi_cs_n');
    addOutput('spi_sck');
    addOutput('spi_mosi');
    addOutput('leds', width: 8);
    addOutput('branch_redirect_strobe');
    addOutput('branch_redirect_vector', width: 4);

    _build(
      clkFreqMhz,
      conductorBinary: conductorBinary,
      core0Binary: core0Binary,
      core1Binary: core1Binary,
      core2Binary: core2Binary,
      core3Binary: core3Binary,
    );
  }

  void _build(
    int clkFreqMhz, {
    List<int>? conductorBinary,
    List<int>? core0Binary,
    List<int>? core1Binary,
    List<int>? core2Binary,
    List<int>? core3Binary,
  }) {
    // Each core's configuration with the real clock, which CPUINFO
    // CLOCK_KHZ reports (the conductor's watchdog times itself by it)
    CpuConfig clocked(CpuConfig c) => c.withClockHz(clkFreqMhz * 1000000);

    // -------------------------------------------------------------------------
    // Conductor Supervisor Core & Control Registers
    // -------------------------------------------------------------------------
    final condMemARData = Logic(name: 'cond_mem_a_rdata', width: ParticleWidths.halfWord);
    final condMemBRData = Logic(name: 'cond_mem_b_rdata', width: ParticleWidths.word);
    // The next halfword, for a core with enableWideFetch (row 26)
    Logic? nextHalf(String name, CpuConfig c) => c.enableWideFetch
        ? Logic(name: name, width: ParticleWidths.halfWord)
        : null;
    final condMemARDataNext = nextHalf(
        'cond_mem_a_rdata_next', ParcoreConfig.conductorConfig);

    // The conductor's MBOX goes through its network interface (built below)
    final condMboxSendWait = Logic(name: 'cond_mbox_send_wait');
    final conductor = ParticleCpuCore(
      clk: clk,
      reset: reset,
      memPortARData: condMemARData,
      memPortARDataNext: condMemARDataNext,
      memPortBRData: condMemBRData,
      mboxStrobeIn: Const(0),
      mboxVectorIn: Const(0, width: 4),
      mboxSendWait: condMboxSendWait,
      config: clocked(ParcoreConfig.conductorConfig),
      name: 'parcore_conductor',
    );

    final condMemAddr  = conductor.memPortBAddr;
    final condMemWData = conductor.memPortBWData;
    final condMemBEn   = conductor.memPortBBEn;
    final condMemWEn   = conductor.memPortBWEn;
    final condMemREn   = conductor.memPortBREn;

    // Conductor local TCM (8 KB)
    final condAddrBits = (log(ParcoreConfig.conductorConfig.tcmSizeBytes) / ln2).round();
    final condLocalSelect = condMemAddr.slice(31, 28).eq(Const(0x0, width: 4));
    final condTcm = ParcoreTcm(
      clk: clk,
      addrA: conductor.memPortAAddr.slice(condAddrBits - 1, 1),
      addrA0: condMemARDataNext == null
          ? null
          : conductor.memPortABank0Addr.slice(condAddrBits - 1, 2),
      addrB: condMemAddr.slice(condAddrBits - 1, 2),
      wDataB: condMemWData,
      bEnB: condMemBEn,
      wEnB: condMemWEn & condLocalSelect,
      rEnB: condMemREn & condLocalSelect,
      depthWords: ParcoreConfig.conductorConfig.tcmSizeBytes ~/ 4,
      initialBytes: conductorBinary,
      initFileBank0: tcmInitDir == null ? null : '$tcmInitDir/conductor_tcm_bank0.hex',
      initFileBank1: tcmInitDir == null ? null : '$tcmInitDir/conductor_tcm_bank1.hex',
      wideA: condMemARDataNext != null,
      name: 'conductor_tcm',
    );
    condMemARData <= condTcm.rDataA;
    if (condMemARDataNext != null) condMemARDataNext <= condTcm.rDataANext;

    // RST_CTRL Register (0xF000_0000):
    //   Bits [5:0]: Per-core reset/hold lines (default 0x3F when conductorBinary != null, else 0x00)
    //   Bit  [31]:  Boot complete flag
    final regRstCtrl = Logic(name: 'reg_rst_ctrl', width: 32);
    final defaultRst = conductorBinary != null ? 0x0000003F : 0x00000000;
    final isRstCtrlSel = condMemAddr.eq(Const(0xF0000000, width: 32));

    Sequential(clk, reset: reset, resetValues: {
      regRstCtrl: Const(defaultRst, width: 32),
    }, [
      If(condMemWEn & isRstCtrlSel, then: [
        regRstCtrl < condMemWData,
      ]),
    ]);

    final condCoreReset = regRstCtrl.slice(5, 0);
    final condTargetCore = condMemAddr.slice(18, 16);
    final isCoreWindow = condMemAddr.slice(31, 28).eq(Const(0x1, width: 4));

    // SPI Master Controller (0xF000_0010 - 0xF000_0018)
    final spiCtrl = SpiController(
      clk: clk,
      reset: reset,
      addr: condMemAddr,
      wData: condMemWData,
      wEn: condMemWEn,
      rEn: condMemREn,
      spiMiso: spiMiso,
    );
    spiCsN <= spiCtrl.spiCsN;
    spiSck <= spiCtrl.spiSck;
    spiMosi <= spiCtrl.spiMosi;

    final isSpiSel = condMemAddr.slice(31, 4).eq(Const(0xF000001, width: 28));

    // Buttons, through two flip-flops (they're asynchronous to the clock)
    final buttonsMeta = Logic(name: 'buttons_meta', width: 6);
    final buttonsSync = Logic(name: 'buttons_sync', width: 6);
    Sequential(clk, [buttonsMeta < buttons, buttonsSync < buttonsMeta]);

    // STATUS (0xF000_0020): bits [7:0] the LEDs while the conductor has them,
    // bit 8 gives them to the guest. Without a conductor the guest has them
    // from reset. Bit 9 (read only): the SPI lines go to a flash that can be
    // written (flashWritable), so pmon may erase and program it.
    // BUTTONS (0xF000_0024, read only).
    final regStatus = Logic(name: 'reg_status', width: 9);
    final isStatusSel = condMemAddr.eq(Const(0xF0000020, width: 32));
    final isButtonsSel = condMemAddr.eq(Const(0xF0000024, width: 32));
    // CORE_STATE (0xF000_0028, read only): 2 bits per stage core, core n at
    // bits 2n+1:2n: 0 running, 1 asleep in a WAIT, 2 halted (HALT), 3 held
    // in reset (RST_CTRL). The cores' outputs are driven once they exist.
    final isCoreStateSel = condMemAddr.eq(Const(0xF0000028, width: 32));
    final coreWaiting = [for (var n = 0; n < 4; n++) Logic(name: 'core${n}_waiting')];
    final coreHalted = [for (var n = 0; n < 4; n++) Logic(name: 'core${n}_halted')];
    final coreState = [
      for (var n = 0; n < 4; n++)
        mux<Logic>(condCoreReset[n], Const(3, width: 2),
            mux<Logic>(coreHalted[n], Const(2, width: 2),
                mux<Logic>(coreWaiting[n], Const(1, width: 2), Const(0, width: 2)))),
    ].rconcat();
    // CYCLES (0xF000_002C, read only): cycles since reset, for the
    // watchdog's and the console's timing. CORE_PC (0xF000_0030 + 4n, read
    // only): the PC of the instruction in core n's E stage.
    final isCyclesSel = condMemAddr.eq(Const(0xF000002C, width: 32));
    final isCorePcSel =
        condMemAddr.getRange(4, 32).eq(Const(0xF000003, width: 28));
    final cycles = Logic(name: 'cond_cycles', width: 32);
    Sequential(clk, reset: reset, resetValues: {cycles: Const(0, width: 32)},
        [cycles < cycles + 1]);
    final corePc = [
      for (var n = 0; n < 4; n++) Logic(name: 'core${n}_pc', width: 32)
    ];
    // ACTIVITY (0xF000_0040, read only; a read clears it): bit n is set once
    // stage core n has run a cycle without being blocked (asleep, or waiting
    // to send), bit 8 once a packet has moved on the ring, since the last
    // read. The conductor's watchdog polls it (446).
    final isActivitySel = condMemAddr.eq(Const(0xF0000040, width: 32));
    final coreBlocked = [for (var n = 0; n < 4; n++) Logic(name: 'core${n}_blocked')];
    final ringBusy = Logic(name: 'ring_busy');
    final activity = Logic(name: 'cond_activity', width: 9);
    final activityNow = [
      for (var n = 0; n < 4; n++) ~coreBlocked[n] & ~condCoreReset[n],
      Const(0, width: 4),
      ringBusy,
    ].rconcat();
    final activityRead = condMemREn & isActivitySel;
    Sequential(clk, reset: reset, resetValues: {activity: Const(0, width: 9)}, [
      activity < (mux(activityRead, Const(0, width: 9), activity) | activityNow),
    ]);
    // The console UART (pmon): CONSOLE_DATA (0xF000_0050) sends a byte when
    // written (dropped if the transmitter is busy: check CONSOLE_STATUS
    // first) and, read, gives the oldest byte received and takes it;
    // CONSOLE_STATUS (0xF000_0054, read only): bit 0 a byte has been
    // received, bit 1 the transmitter is busy. Bytes received wait in a
    // 16-byte FIFO, so that those arriving while pmon sends (an echo, a
    // command's answer) aren't lost; past 16, they are.
    final isConsoleDataSel = condMemAddr.eq(Const(0xF0000050, width: 32));
    final isConsoleStatusSel = condMemAddr.eq(Const(0xF0000054, width: 32));
    final consoleRxMeta = Logic(name: 'console_rx_meta');
    final consoleRxSync = Logic(name: 'console_rx_sync');
    Sequential(clk, reset: reset, resetValues: {
      consoleRxMeta: Const(1),
      consoleRxSync: Const(1),
    }, [
      consoleRxMeta < consoleRx,
      consoleRxSync < consoleRxMeta,
    ]);
    final consoleRxTake = Logic(name: 'console_rx_take');
    final consoleUart = ParticleUartTransceiver(
      clk: clk,
      reset: reset,
      rxPin: consoleRxSync,
      txData: condMemWData.slice(7, 0),
      txValid: condMemWEn & isConsoleDataSel,
      rxReady: consoleRxTake,
      baudDivisor: Const(consoleDivisor, width: 16),
      name: 'parcore_console_uart',
    );
    consoleTx <= consoleUart.output('txPin');
    // The FIFO takes each byte from the UART as it arrives
    const consoleRxDepth = 16;
    consoleRxTake <= consoleUart.output('rxValid');
    final rxFifo = [
      for (var i = 0; i < consoleRxDepth; i++)
        Logic(name: 'console_rx_fifo_$i', width: 8),
    ];
    final rxHead = Logic(name: 'console_rx_head', width: 4);
    final rxTail = Logic(name: 'console_rx_tail', width: 4);
    final rxCount = Logic(name: 'console_rx_count', width: 5);
    final rxPush = consoleUart.output('rxValid') &
        rxCount.lt(Const(consoleRxDepth, width: 5));
    final rxNotEmpty = rxCount.neq(Const(0, width: 5));
    final rxPop = condMemREn & isConsoleDataSel & rxNotEmpty;
    Sequential(clk, [
      for (var i = 0; i < consoleRxDepth; i++)
        If(rxPush & rxTail.eq(Const(i, width: 4)), then: [
          rxFifo[i] < consoleUart.output('rxData'),
        ]),
    ]);
    Sequential(clk, reset: reset, resetValues: {
      rxHead: Const(0, width: 4),
      rxTail: Const(0, width: 4),
      rxCount: Const(0, width: 5),
    }, [
      If(rxPush, then: [rxTail < rxTail + Const(1, width: 4)]),
      If(rxPop, then: [rxHead < rxHead + Const(1, width: 4)]),
      rxCount < rxCount +
          rxPush.zeroExtend(5) -
          rxPop.zeroExtend(5),
    ]);
    var rxHeadData = rxFifo[0];
    for (var i = 1; i < consoleRxDepth; i++) {
      rxHeadData = mux(rxHead.eq(Const(i, width: 4)), rxFifo[i], rxHeadData);
    }
    final consoleStatus = [
      rxNotEmpty,
      ~consoleUart.output('txReady'),
    ].rconcat();
    final corePcRead = mux(
        condMemAddr[3],
        mux(condMemAddr[2], corePc[3], corePc[2]),
        mux(condMemAddr[2], corePc[1], corePc[0]));
    Sequential(clk, reset: reset, resetValues: {
      regStatus: Const(conductorBinary != null ? 0 : 0x100, width: 9),
    }, [
      If(condMemWEn & isStatusSel, then: [
        regStatus < condMemWData.slice(8, 0),
      ]),
    ]);

    // Conductor Port B Readback Multiplexer. Memory is synchronous: a load's
    // data is used in the cycle after its address, so the source selection
    // and the register values are captured at the clock edge, like the TCM.
    final readSelRst = Logic(name: 'cond_read_sel_rst');
    final readSelSpi = Logic(name: 'cond_read_sel_spi');
    final readSelIo = Logic(name: 'cond_read_sel_io');
    final readRstVal = Logic(name: 'cond_read_rst_val', width: 32);
    final readSpiVal = Logic(name: 'cond_read_spi_val', width: 32);
    final readIoVal = Logic(name: 'cond_read_io_val', width: 32);
    Sequential(clk, [
      readSelRst < isRstCtrlSel,
      readSelSpi < isSpiSel,
      readSelIo < isStatusSel |
          isButtonsSel |
          isCoreStateSel |
          isCyclesSel |
          isCorePcSel |
          isActivitySel |
          isConsoleDataSel |
          isConsoleStatusSel,
      readRstVal < regRstCtrl,
      readSpiVal < spiCtrl.rData,
      readIoVal <
          mux(isStatusSel,
              [Const(flashWritable ? 1 : 0), regStatus].concat().zeroExtend(32),
              mux(isCoreStateSel, coreState.zeroExtend(32),
                  mux(isCyclesSel, cycles,
                      mux(isCorePcSel, corePcRead,
                          mux(isActivitySel, activity.zeroExtend(32),
                              mux(isConsoleDataSel,
                                  rxHeadData.zeroExtend(32),
                                  mux(isConsoleStatusSel,
                                      consoleStatus.zeroExtend(32),
                                      buttonsSync.zeroExtend(32)))))))),
    ]);
    final condOwnRData = Logic(name: 'cond_own_rdata', width: 32);
    condOwnRData <= mux(
      readSelRst,
      readRstVal,
      mux(readSelSpi, readSpiVal,
          mux(readSelIo, readIoVal, condTcm.rDataB)),
    );

    // -------------------------------------------------------------------------
    // Helper: Build Core TCM with Port B Conductor Staging Multiplexer
    // -------------------------------------------------------------------------
    // The conductor reads a held core's TCM (for pmon) through its port B:
    // the data comes the cycle after the address, as from its own TCM
    final condCoreReadSel = <Logic>[];
    final condCoreReadData = <Logic>[];

    void buildTcm({
      required int coreIndex,
      required String name,
      required int sizeBytes,
      required Logic portAAddr,
      required Logic portARData,
      Logic? portARDataNext,
      Logic? portABank0Addr,
      required Logic portBAddr,
      required Logic portBWData,
      required Logic portBBEn,
      required Logic portBWEn,
      required Logic portBREn,
      required Logic portBRData,
      List<int>? initialBytes,
    }) {
      final addrBits = (log(sizeBytes) / ln2).round();
      final halfAddrBits = addrBits - 1;

      final coreHeldInReset = condCoreReset.slice(coreIndex, coreIndex);
      final isConductorActive = coreHeldInReset &
          isCoreWindow &
          condTargetCore.eq(Const(coreIndex, width: 3));

      final muxedAddrB  = mux(isConductorActive, condMemAddr.slice(addrBits - 1, 2), portBAddr.slice(addrBits - 1, 2));
      final muxedWDataB = mux(isConductorActive, condMemWData, portBWData);
      final muxedBEnB   = mux(isConductorActive, condMemBEn, portBBEn);
      final muxedWEnB   = mux(
        isConductorActive,
        condMemWEn,
        portBWEn & portBAddr.slice(31, 28).neq(Const(0xF, width: 4)),
      );
      final muxedREnB   = mux(isConductorActive, condMemREn, portBREn);

      final tcm = ParcoreTcm(
        clk: clk,
        addrA: portAAddr.slice(halfAddrBits, 1),
        addrA0: portABank0Addr?.slice(halfAddrBits, 2),
        addrB: muxedAddrB,
        wDataB: muxedWDataB,
        bEnB: muxedBEnB,
        wEnB: muxedWEnB,
        rEnB: muxedREnB,
        depthWords: sizeBytes ~/ 4,
        initialBytes: initialBytes,
        initFileBank0: tcmInitDir == null ? null : '$tcmInitDir/${name}_tcm_bank0.hex',
        initFileBank1: tcmInitDir == null ? null : '$tcmInitDir/${name}_tcm_bank1.hex',
        wideA: portARDataNext != null,
        name: '${name}_tcm',
      );

      portARData <= tcm.rDataA;
      if (portARDataNext != null) portARDataNext <= tcm.rDataANext;
      portBRData <= tcm.rDataB;

      final readSel = Logic(name: '${name}_cond_read_sel');
      Sequential(clk, [readSel < isConductorActive]);
      condCoreReadSel.add(readSel);
      condCoreReadData.add(tcm.rDataB);
    }

    // -------------------------------------------------------------------------
    // The network (step 2 of Documentation/noc_design.md): a one-way ring of
    // routers, conductor -> core 0 -> core 1 -> core 2 -> core 3 ->
    // conductor. Each stage core has a network interface holding its receive
    // buffers, the credits of its output links, an injection queue and its
    // channel table (which CONFIG can change); the conductor's interface
    // only sends CONFIG packets (step 3b). A store of a channel number to
    // 0xFFFF_FF00 sends a FLUSH on it (core 0 flushes ifToId on a redirect);
    // a core's network interface resets with the core.
    // -------------------------------------------------------------------------
    const pw = NocPacket.width;
    const ringOrder = [7, 0, 1, 2, 3]; // router ids: the conductor is 7
    final ringOut = [
      for (final id in ringOrder) Logic(name: 'ring_out_$id', width: pw),
    ];
    final ringOutValid = [
      for (final id in ringOrder) Logic(name: 'ring_out_valid_$id'),
    ];
    final ringInject = [
      for (final id in ringOrder) Logic(name: 'ring_inject_$id', width: pw),
    ];
    final ringInjectValid = [
      for (final id in ringOrder) Logic(name: 'ring_inject_valid_$id'),
    ];
    final routers = [
      for (var r = 0; r < ringOrder.length; r++)
        ParticleRingRouter(
          clk: clk,
          reset: reset,
          ringIn: ringOut[(r + ringOrder.length - 1) % ringOrder.length],
          ringInValid:
              ringOutValid[(r + ringOrder.length - 1) % ringOrder.length],
          inject: ringInject[r],
          injectValid: ringInjectValid[r],
          coreId: ringOrder[r],
          name: 'ring_router_${ringOrder[r]}',
        ),
    ];
    for (var r = 0; r < ringOrder.length; r++) {
      ringOut[r] <= routers[r].ringOut;
      ringOutValid[r] <= routers[r].ringOutValid;
    }
    // A packet on any link: for ACTIVITY
    ringBusy <= ringOutValid.reduce((a, b) => a | b);
    // The conductor's network interface only sends CONFIG: a store to its
    // CONFIG register (0xFFFF_FF0C) sets one table entry of a core, or of
    // every core (Documentation/mbox_design.md, part 6). With
    // ParcoreConfig.writableNocTables off it sends nothing.
    final condNi = ParticleRingInterface(
      clk: clk,
      reset: reset,
      chanSelect: Const(0, width: 2),
      pushData: Const(0, width: ParticleWidths.word),
      pushEn: Const(0),
      popEn: Const(0),
      channels: const [
        NiChannel.unused,
        NiChannel.unused,
        NiChannel.unused,
        NiChannel.unused,
      ],
      coreId: ringOrder[0],
      eject: routers[0].eject,
      ejectValid: routers[0].ejectValid,
      injectTaken: routers[0].injectTaken,
      ringCores: ringOrder,
      // The conductor's MBOX Rr, Rl reaches any core (to wake one from a
      // WAIT, say); MBOX Rr, Imm4 has no default target and is dropped
      mboxSend: true,
      mboxSendStrobe: conductor.mboxStrobeOut,
      mboxSendVector: conductor.mboxVectorOut,
      mboxSendData: conductor.mboxDataOut,
      mboxSendTarget: conductor.mboxTargetOut,
      mboxSendTargetValid: conductor.mboxTargetValid,
      mboxReceive: false,
      acceptConfig: false,
      configSender: ParcoreConfig.writableNocTables,
      configStrobe:
          condMemWEn & condMemAddr.eq(Const(niConfigRegister, width: 32)),
      configWord: condMemWData,
      name: 'conductor_ni',
    );
    ringInject[0] <= condNi.inject;
    ringInjectValid[0] <= condNi.injectValid;
    condMboxSendWait <= condNi.mboxSendWait;

    // Each core's FIFO port, and its stores to the FLUSH register, driven
    // once the core exists
    (Logic, Logic, Logic, Logic, Logic, Logic) fifoPort(String n) => (
          Logic(name: '${n}_fifo_chan', width: 2),
          Logic(name: '${n}_fifo_push_data', width: ParticleWidths.word),
          Logic(name: '${n}_fifo_push_en'),
          Logic(name: '${n}_fifo_pop_en'),
          Logic(name: '${n}_ni_flush'),
          Logic(name: '${n}_ni_flush_chan', width: 2),
        );
    // Each core's MBOX outputs, driven once the core exists
    (Logic, Logic, Logic, Logic, Logic, Logic) mboxPort(String n) => (
          Logic(name: '${n}_mbox_send'),
          Logic(name: '${n}_mbox_send_vector', width: 4),
          Logic(name: '${n}_mbox_send_data', width: ParticleWidths.word),
          Logic(name: '${n}_mbox_send_target', width: 8),
          Logic(name: '${n}_mbox_send_target_valid'),
          Logic(name: '${n}_mbox_ready'),
        );
    final c0Mbox = mboxPort('c0');
    final c1Mbox = mboxPort('c1');
    final c2Mbox = mboxPort('c2');
    final c3Mbox = mboxPort('c3');
    final c0Port = fifoPort('c0');
    final c1Port = fifoPort('c1');
    final c2Port = fifoPort('c2');
    final c3Port = fifoPort('c3');

    ParticleRingInterface ni(
      int core,
      (Logic, Logic, Logic, Logic, Logic, Logic) port,
      List<NiChannel> channels, {
      List<NocAddress> txRoutes = const [],
      List<NocAddress> rxSenders = const [],
      List<String> bufferNames = const [],
      Logic? devPopData,
      Logic? devStatus,
      required (Logic, Logic, Logic, Logic, Logic, Logic) mbox,
      int? mboxDefaultTarget,
      bool mboxSend = false,
      required bool mboxReceive,
    }) {
      final r = ringOrder.indexOf(core);
      final iface = ParticleRingInterface(
        clk: clk,
        reset: reset | condCoreReset.slice(core, core),
        chanSelect: port.$1,
        pushData: port.$2,
        pushEn: port.$3,
        popEn: port.$4,
        flushStrobe: port.$5,
        flushChannel: port.$6,
        channels: channels,
        coreId: core,
        txRoutes: txRoutes,
        rxSenders: rxSenders,
        eject: routers[r].eject,
        ejectValid: routers[r].ejectValid,
        injectTaken: routers[r].injectTaken,
        devPopData: devPopData,
        devStatus: devStatus,
        bufferNames: bufferNames,
        mboxSendStrobe: mbox.$1,
        mboxSendVector: mbox.$2,
        mboxSendData: mbox.$3,
        mboxSendTarget: mbox.$4,
        mboxSendTargetValid: mbox.$5,
        mboxCoreReady: mbox.$6,
        mboxDefaultTarget: mboxDefaultTarget,
        // Only what each core uses is built (411)
        mboxSend: mboxSend,
        mboxReceive: mboxReceive,
        ringCores: ringOrder,
        acceptConfig: ParcoreConfig.writableNocTables,
        name: 'core${core}_ni',
      );
      ringInject[r] <= iface.inject;
      ringInjectValid[r] <= iface.injectValid;
      return iface;
    }

    // Core 0: channel 1 sends to core 1 (FIFO.STAT: its room, checked before
    // each packet); channel 2 receives core 3's mirrored stores
    final ni0 = ni(0, c0Port, const [
      NiChannel.unused,
      NiChannel(tx: 0, status: NiStatus.tx(0)),
      NiChannel(rx: 0, status: NiStatus.rx(0)),
      NiChannel.unused,
    ], txRoutes: const [(core: 1, channel: 0)],
        rxSenders: const [(core: 3, channel: 2)],
        bufferNames: ['parcore_fifo_mem_to_if'],
        mbox: c0Mbox,
        mboxReceive: ParcoreConfig.core0If.enableMboxReceive);

    // Core 1: channel 0 receives from core 0, channel 1 sends to core 2
    // (FIFO.STAT: its room, checked before decoding), channel 2 receives the
    // writebacks from core 3; channel 3 reports channel 0's status
    final ni1 = ni(1, c1Port, const [
      NiChannel(rx: 0, status: NiStatus.rx(0)),
      NiChannel(tx: 0, status: NiStatus.tx(0)),
      NiChannel(rx: 1, status: NiStatus.rx(1)),
      NiChannel(status: NiStatus.rx(0)),
    ], txRoutes: const [(core: 2, channel: 0)],
        rxSenders: const [(core: 0, channel: 1), (core: 3, channel: 1)],
        bufferNames: ['parcore_fifo_if_to_id', 'parcore_fifo_mem_to_wb'],
        mbox: c1Mbox,
        mboxReceive: ParcoreConfig.core1Id.enableMboxReceive);

    // Core 2: every channel receives from core 1 and reports that input's
    // status; channel 1 also sends to core 3
    const c2In = NiChannel(rx: 0, status: NiStatus.rx(0));
    final ni2 = ni(2, c2Port, const [
      c2In,
      NiChannel(rx: 0, tx: 0, status: NiStatus.rx(0)),
      c2In,
      c2In,
    ], txRoutes: const [(core: 3, channel: 0)],
        rxSenders: const [(core: 1, channel: 1)],
        bufferNames: ['parcore_fifo_id_to_ex'],
        // Its MBOXes (redirects and FENCE.I) go to core 0
        mbox: c2Mbox, mboxDefaultTarget: 0, mboxSend: true,
        mboxReceive: ParcoreConfig.core2Ex.enableMboxReceive);

    // Core 3: channels 0-2 receive from core 2; channel 1 sends the
    // writebacks to core 1, channel 2 mirrors stores to core 0 (FIFO.STAT:
    // its room); channel 3 is the FTDI UART
    final c3DevPopData = Logic(name: 'c3_dev_pop_data', width: ParticleWidths.word);
    final c3DevStatus = Logic(name: 'c3_dev_status', width: ParticleWidths.word);
    final ni3 = ni(3, c3Port, const [
      NiChannel(rx: 0, status: NiStatus.rx(0)),
      NiChannel(rx: 0, tx: 0, status: NiStatus.rx(0)),
      NiChannel(rx: 0, tx: 1, status: NiStatus.tx(1)),
      NiChannel(device: true, status: NiStatus.device()),
    ], txRoutes: const [(core: 1, channel: 2), (core: 0, channel: 2)],
        rxSenders: const [(core: 2, channel: 1)],
        bufferNames: ['parcore_fifo_ex_to_mem'],
        devPopData: c3DevPopData, devStatus: c3DevStatus, mbox: c3Mbox,
        mboxReceive: ParcoreConfig.core3Mem.enableMboxReceive);

    // A stage core: today's core or the GHz core (the same port names),
    // and where its stores go (port B, or the GHz core's I/O port)
    void driveMbox((Logic, Logic, Logic, Logic, Logic, Logic) m,
        ({Module core, Logic stWe, Logic stAddr, Logic stWData}) c) {
      final core = c.core;
      final n = [c0Mbox, c1Mbox, c2Mbox, c3Mbox].indexOf(m);
      coreWaiting[n] <= core.output('waiting');
      coreHalted[n] <= core.output('halted');
      corePc[n] <= core.output('pc');
      coreBlocked[n] <= core.output('blocked');
      m.$1 <= core.output('mboxStrobeOut');
      m.$2 <= core.output('mboxVectorOut');
      m.$3 <= core.output('mboxDataOut');
      m.$4 <= core.output('mboxTargetOut');
      m.$5 <= core.output('mboxTargetValid');
      m.$6 <= core.output('mboxReady');
    }

    void drivePort((Logic, Logic, Logic, Logic, Logic, Logic) port,
        ({Module core, Logic stWe, Logic stAddr, Logic stWData}) c) {
      final core = c.core;
      port.$1 <= core.output('fifoChanSelect');
      port.$2 <= core.output('fifoPushData');
      port.$3 <= core.output('fifoPushEn');
      port.$4 <= core.output('fifoPopEn');
      // The FLUSH register: a store of a channel number to 0xFFFF_FF00
      port.$5 <= c.stWe & c.stAddr.eq(Const(niFlushRegister, width: 32));
      port.$6 <= c.stWData.slice(1, 0);
    }

    // A GHz core's memories (567): the instruction and data memories, both
    // loaded with the image; the conductor's port B (while the core is
    // held) writes both and reads the instruction memory in the window
    // (0x100 up), else the data memory
    void buildGhzMem(int coreIndex, String name, int sizeBytes,
        ParticleGhzCore core, Logic imemRData, Logic dmemRData,
        List<int>? binary) {
      final words = sizeBytes ~/ 4;
      final aBits = (words - 1).bitLength;
      final active = condCoreReset.slice(coreIndex, coreIndex) &
          isCoreWindow &
          condTargetCore.eq(Const(coreIndex, width: 3));
      final cAddr = condMemAddr.getRange(2, 2 + aBits);
      List<int>? initWords;
      if (binary != null) {
        initWords = List<int>.filled(words, 0);
        for (var i = 0; i < binary.length; i++) {
          final a = 0x100 + i;
          if (a >> 2 >= words) break;
          initWords[a >> 2] |= (binary[i] & 0xFF) << ((a & 3) * 8);
        }
      }
      final file = tcmInitDir == null ? null : '$tcmInitDir/${name}_ghz.hex';
      ParticleSram2p mem(String which, Logic ce, Logic we, Logic addr,
              Logic wd, Logic mask) =>
          ParticleSram2p(
            clk: clk,
            ce: ce,
            we: we,
            addr: addr,
            wData: wd,
            wMask: mask,
            addrB: cAddr,
            wDataB: condMemWData,
            bEnB: condMemBEn,
            wEnB: active & condMemWEn,
            rEnB: active & condMemREn,
            depthWords: words,
            initialWords: initWords,
            initFile: file,
            name: '${name}_$which',
          );
      final imem = mem('imem', core.imemCe, core.imemWe, core.imemAddr,
          core.imemWData, core.imemWMask);
      final dmem = mem('dmem', core.dmemCe, core.dmemWe, core.dmemAddr,
          core.dmemWData, core.dmemWMask);
      imemRData <= imem.rdOut;
      dmemRData <= dmem.rdOut;
      final readSel = Logic(name: '${name}_cond_read_sel');
      final readImem = Logic(name: '${name}_cond_read_imem');
      Sequential(clk, [
        readSel < active,
        readImem < condMemAddr.getRange(0, aBits + 2).gte(0x100),
      ]);
      condCoreReadSel.add(readSel);
      condCoreReadData.add(mux(readImem, imem.rdB, dmem.rdB));
    }

    // A stage core and its memory: today's core and its TCM, or with
    // ghzCores the GHz core and its memories. [memBRData] and [tcmBRData]:
    // today's core's port B data and where its TCM's goes, when they differ
    // (core 3's I/O); [ioRData]: the GHz core's I/O read data
    ({Module core, Logic stWe, Logic stAddr, Logic stWData}) stageCore({
      required int index,
      required String name,
      required String coreName,
      required CpuConfig cfg,
      required ParticleRingInterface ni,
      required Logic fifoPopData,
      required Logic fifoStatus,
      List<int>? binary,
      Logic? memBRData,
      Logic? tcmBRData,
      Logic? ioRData,
    }) {
      final coreReset = reset | condCoreReset.slice(index, index);
      if (ghzCores) {
        final imemRData = Logic(name: '${name}_imem_rdata', width: 32);
        final dmemRData = Logic(name: '${name}_dmem_rdata', width: 32);
        final core = ParticleGhzCore(
          clk: clk,
          reset: coreReset,
          imemRData: imemRData,
          dmemRData: dmemRData,
          ioRData: ioRData,
          mboxStrobeIn: ni.mboxStrobe,
          mboxVectorIn: ni.mboxVector,
          mboxDataIn: ni.mboxData,
          mboxSourceIn: ni.mboxSource,
          mboxSendWait: ni.mboxSendWait,
          fifoPopData: fifoPopData,
          fifoStatus: fifoStatus,
          fifoPushWait: ni.pushWait,
          config: clocked(cfg).withImemBytes(cfg.tcmSizeBytes),
          name: coreName,
        );
        buildGhzMem(index, name, cfg.tcmSizeBytes, core, imemRData,
            dmemRData, binary);
        return (
          core: core,
          stWe: core.ioWe,
          stAddr: core.ioAddr,
          stWData: core.ioWData,
        );
      }
      final aRData = Logic(name: 'c${index}_mem_a_rdata', width: ParticleWidths.halfWord);
      final aNext = nextHalf('c${index}_mem_a_rdata_next', cfg);
      final bRData = memBRData ?? Logic(name: 'c${index}_mem_b_rdata', width: ParticleWidths.word);
      final core = ParticleCpuCore(
        clk: clk,
        reset: coreReset,
        memPortARData: aRData,
        memPortARDataNext: aNext,
        memPortBRData: bRData,
        mboxStrobeIn: ni.mboxStrobe,
        mboxVectorIn: ni.mboxVector,
        mboxDataIn: ni.mboxData,
        mboxSourceIn: ni.mboxSource,
        mboxSendWait: ni.mboxSendWait,
        fifoPopData: fifoPopData,
        fifoStatus: fifoStatus,
        fifoPushWait: ni.pushWait,
        config: clocked(cfg),
        name: coreName,
      );
      buildTcm(
        coreIndex: index,
        name: name,
        sizeBytes: cfg.tcmSizeBytes,
        portAAddr: core.memPortAAddr,
        portARData: aRData,
        portARDataNext: aNext,
        portABank0Addr: aNext == null ? null : core.memPortABank0Addr,
        portBAddr: core.memPortBAddr,
        portBWData: core.memPortBWData,
        portBBEn: core.memPortBBEn,
        portBWEn: core.memPortBWEn,
        portBREn: core.memPortBREn,
        portBRData: tcmBRData ?? bRData,
        initialBytes: binary,
      );
      return (
        core: core,
        stWe: core.memPortBWEn,
        stAddr: core.memPortBAddr,
        stWData: core.memPortBWData,
      );
    }

    // -------------------------------------------------------------------------
    // Core 0: IF & UART
    // -------------------------------------------------------------------------
    final core0 = stageCore(
      index: 0,
      name: 'core0',
      coreName: 'core0_if',
      cfg: ParcoreConfig.core0If,
      ni: ni0,
      fifoPopData: ni0.popData,
      fifoStatus: ni0.statusWord,
      binary: core0Binary,
    );
    drivePort(c0Port, core0);
    driveMbox(c0Mbox, core0);

    // -------------------------------------------------------------------------
    // Core 1: ID & Register Scoreboard
    // -------------------------------------------------------------------------
    final core1 = stageCore(
      index: 1,
      name: 'core1',
      coreName: 'core1_id',
      cfg: ParcoreConfig.core1Id,
      ni: ni1,
      fifoPopData: ni1.popData,
      fifoStatus: ni1.statusWord,
      binary: core1Binary,
    );
    drivePort(c1Port, core1);
    driveMbox(c1Mbox, core1);


    // -------------------------------------------------------------------------
    // Core 2: EX & Branch Resolution
    // -------------------------------------------------------------------------
    final core2 = stageCore(
      index: 2,
      name: 'core2',
      coreName: 'core2_ex',
      cfg: ParcoreConfig.core2Ex,
      ni: ni2,
      fifoPopData: ni2.popData,
      fifoStatus: ni2.statusWord,
      binary: core2Binary,
    );
    drivePort(c2Port, core2);
    driveMbox(c2Mbox, core2);



    branchRedirectStrobe <= core2.core.output('mboxStrobeOut');
    branchRedirectVector <= core2.core.output('mboxVectorOut');

    // -------------------------------------------------------------------------
    // Core 3: MEM & Alignment
    // -------------------------------------------------------------------------
    final c3MemBRData = Logic(name: 'c3_mem_b_rdata', width: ParticleWidths.word);
    final c3TcmBRData = Logic(name: 'c3_tcm_b_rdata', width: ParticleWidths.word);
    final c3IoRData = Logic(name: 'c3_io_rdata', width: ParticleWidths.word);

    // FIFO.STAT: channel 2 memToIf (core 3 waits for room before mirroring
    // a store), channel 3 the FTDI UART, any other channel exToMem
    final c3FifoStatus = Logic(name: 'c3_fifo_status', width: ParticleWidths.word);
    final c3FifoPopData = Logic(name: 'c3_fifo_pop_data', width: ParticleWidths.word);
    final core3 = stageCore(
      index: 3,
      name: 'core3',
      coreName: 'core3_mem',
      cfg: ParcoreConfig.core3Mem,
      ni: ni3,
      fifoPopData: c3FifoPopData,
      fifoStatus: c3FifoStatus,
      binary: core3Binary,
      memBRData: c3MemBRData,
      tcmBRData: c3TcmBRData,
      ioRData: c3IoRData,
    );
    drivePort(c3Port, core3);
    driveMbox(c3Mbox, core3);

    var condRData = condOwnRData;
    for (var n = condCoreReadSel.length - 1; n >= 0; n--) {
      condRData = mux(condCoreReadSel[n], condCoreReadData[n], condRData);
    }
    condMemBRData <= condRData;

    // Core 3's own I/O, at 0xF000_0000 in its address space (writes there
    // never reach its TCM): 0xF000_0000 the guest's LEDs (bits 7:0, written),
    // 0xF000_0004 the buttons (read). Its firmware maps them to the guest
    // addresses 0x1000_0008 and 0x1000_000C. Reads answer like memory: the
    // selection and value are captured at the clock edge.
    final c3IoSel = core3.stAddr.slice(31, 28).eq(Const(0xF, width: 4));
    final guestLeds = Logic(name: 'guest_leds', width: 8);
    Sequential(clk, reset: reset, resetValues: {
      guestLeds: Const(0, width: 8),
    }, [
      If(core3.stWe & core3.stAddr.eq(Const(0xF0000000, width: 32)), then: [
        guestLeds < core3.stWData.slice(7, 0),
      ]),
    ]);
    final c3ReadIo = Logic(name: 'c3_read_io');
    final c3ReadIoVal = Logic(name: 'c3_read_io_val', width: 32);
    Sequential(clk, [
      c3ReadIo < c3IoSel,
      c3ReadIoVal <
          mux(core3.stAddr.slice(2, 2), buttonsSync.zeroExtend(32),
              guestLeds.zeroExtend(32)),
    ]);
    c3MemBRData <= mux(c3ReadIo, c3ReadIoVal, c3TcmBRData);
    c3IoRData <= c3ReadIoVal;

    leds <= mux(regStatus[8], guestLeds, regStatus.slice(7, 0));


    // Core 3's channel 3 is the FTDI UART: the guest's memory-mapped UART
    // (core 3 does every guest load and store). FIFO.W/FIFO.TRYW send the
    // low byte, FIFO.TRYR receives one; FIFO.STAT gives bit 0 = nothing
    // received and bit 1 = the transmitter is busy, so FIFO.TRYW only sends
    // when it can.
    final ftdiUart = ParticleUartTransceiver(
      clk: clk,
      reset: reset,
      rxPin: uartRx,
      txData: ni3.devPushData.slice(7, 0),
      txValid: ni3.devPushEn,
      rxReady: ni3.devPopEn,
      baudDivisor: Const(ftdiDivisor, width: 16),
      name: 'parcore_ftdi_uart',
    );
    uartTx <= ftdiUart.output('txPin');

    c3DevStatus <= [Const(0, width: 30), ~ftdiUart.output('txReady'), ~ftdiUart.output('rxValid')].concat();
    c3DevPopData <= [Const(0, width: 24), ftdiUart.output('rxData')].concat();
    c3FifoStatus <= ni3.statusWord;
    c3FifoPopData <= ni3.popData;
  }
}
