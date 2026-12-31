// =============================================================================
// File: hdl/particle/lib/fast/mesh_router.dart
// Description: MR4-style pipelined 2D XY mesh NoC router stage for
//              ParticleFastCore tiles (Documentation/noc_design.md,
//              decision 619).
// =============================================================================
//
// Scales cleanly to 256 cores/die (16x16 mesh node), 256 nodes/package
// (cluster), and beyond, or multiple Parcore groups on a die:
//   * 5 ports: Local (NI), North, South, East, West.
//   * Turn-pruned XY routing (deadlock-free, 0 virtual channels).
//   * Registered output pipeline stage on EVERY hop so tile-to-tile wires
//     never enter core_clk combinational paths.
//   * Packet layout (64 bits):
//       [63:56] clusterId (8b)
//       [55:48] nodeId    (8b)
//       [47:44] dstX      (4b, 0..15)
//       [43:40] dstY      (4b, 0..15)
//       [39:32] chan/meta (8b)
//       [31:0]  payload   (32b)

import 'package:rohd/rohd.dart';

/// Single pipelined hop of a 2D XY turn-pruned mesh router (0 VCs).
class MeshRouterXY extends Module {
  final int tileX;
  final int tileY;
  final int flitWidth;

  Logic get outLocalValid => output('outLocalValid');
  Logic get outLocalFlit => output('outLocalFlit');
  Logic get outNValid => output('outNValid');
  Logic get outNFlit => output('outNFlit');
  Logic get outSValid => output('outSValid');
  Logic get outSFlit => output('outSFlit');
  Logic get outEValid => output('outEValid');
  Logic get outEFlit => output('outEFlit');
  Logic get outWValid => output('outWValid');
  Logic get outWFlit => output('outWFlit');

  Logic get readyLocal => output('readyLocal');
  Logic get readyN => output('readyN');
  Logic get readyS => output('readyS');
  Logic get readyE => output('readyE');
  Logic get readyW => output('readyW');

  MeshRouterXY({
    required Logic clk,
    required Logic reset,
    required Logic inLocalValid,
    required Logic inLocalFlit,
    required Logic inNValid,
    required Logic inNFlit,
    required Logic inSValid,
    required Logic inSFlit,
    required Logic inEValid,
    required Logic inEFlit,
    required Logic inWValid,
    required Logic inWFlit,
    required this.tileX,
    required this.tileY,
    this.flitWidth = 64,
    super.name = 'mesh_router_xy',
  }) : super(definitionName: 'ParticleMeshRouterXY_x${tileX}_y${tileY}_w$flitWidth') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);

    final inV = [
      addInput('inLocalValid', inLocalValid),
      addInput('inNValid', inNValid),
      addInput('inSValid', inSValid),
      addInput('inEValid', inEValid),
      addInput('inWValid', inWValid),
    ];
    final inF = [
      addInput('inLocalFlit', inLocalFlit, width: flitWidth),
      addInput('inNFlit', inNFlit, width: flitWidth),
      addInput('inSFlit', inSFlit, width: flitWidth),
      addInput('inEFlit', inEFlit, width: flitWidth),
      addInput('inWFlit', inWFlit, width: flitWidth),
    ];

    // Port indices: 0=Local, 1=N, 2=S, 3=E, 4=W.
    final cx = Const(tileX, width: 4);
    final cy = Const(tileY, width: 4);

    // XY route decision per input port (turn-pruned, combinational & tiny).
    final reqPort = List.generate(5, (p) => List<Logic>.filled(5, Const(0)));
    for (var p = 0; p < 5; p++) {
      final dx = inF[p].getRange(44, 48);
      final dy = inF[p].getRange(40, 44);
      final eqX = dx.eq(cx);
      final gtX = dx.gt(cx);
      final ltX = dx.lt(cx);
      final eqY = dy.eq(cy);
      final gtY = dy.gt(cy);
      final ltY = dy.lt(cy);

      // XY order: route X first (E/W), then Y (S/N), then Local.
      // Turn-pruning: N/S inputs never turn back to E/W.
      final canTurnX = (p == 0 || p == 3 || p == 4);
      reqPort[p][3] = canTurnX ? (inV[p] & gtX) : Const(0); // E
      reqPort[p][4] = canTurnX ? (inV[p] & ltX) : Const(0); // W
      reqPort[p][2] = inV[p] & eqX & gtY; // S
      reqPort[p][1] = inV[p] & eqX & ltY; // N
      reqPort[p][0] = inV[p] & eqX & eqY; // Local
    }

    // Stage 0: fixed-priority arbiter per output (transit ports ahead of Local).
    // Registered grantQ + inFQ split route/arbitration from the 64-bit crossbar
    // mux so each stage fits comfortably within <= 1.0 ns on IHP SG13G2.
    const prio = [1, 2, 3, 4, 0];
    final grant = List.generate(5, (_) => List<Logic>.filled(5, Const(0)));
    final outVNext = List<Logic>.filled(5, Const(0));

    for (var outP = 0; outP < 5; outP++) {
      Logic taken = Const(0);
      for (final inP in prio) {
        final g = reqPort[inP][outP] & ~taken;
        grant[inP][outP] = g;
        taken = taken | g;
      }
      outVNext[outP] = taken;
    }

    // Ready signal back to each input: true if empty or granted.
    final ready = [
      for (var inP = 0; inP < 5; inP++)
        ~inV[inP] |
            (grant[inP][0] |
                grant[inP][1] |
                grant[inP][2] |
                grant[inP][3] |
                grant[inP][4]),
    ];

    // Pipeline registers between route/arbitration (S0) and crossbar (S1).
    final s0VQ = [for (var i = 0; i < 5; i++) Logic(name: 's0VQ$i')];
    final s0FQ = [
      for (var i = 0; i < 5; i++) Logic(name: 's0FQ$i', width: flitWidth)
    ];
    final s0GrantQ = [
      for (var o = 0; o < 5; o++)
        [for (var i = 0; i < 5; i++) Logic(name: 's0G${o}_$i')]
    ];

    // Stage 1: pure registered 64-bit crossbar mux -> registered output hop.
    final outFNext = List<Logic>.filled(5, Const(0, width: flitWidth));
    for (var outP = 0; outP < 5; outP++) {
      Logic flit = Const(0, width: flitWidth);
      for (final inP in prio) {
        flit = mux<Logic>(s0GrantQ[outP][inP], s0FQ[inP], flit);
      }
      outFNext[outP] = flit;
    }

    final outVQ = [for (var i = 0; i < 5; i++) Logic(name: 'outVQ$i')];
    final outFQ = [
      for (var i = 0; i < 5; i++) Logic(name: 'outFQ$i', width: flitWidth)
    ];

    Sequential(clk, reset: reset, resetValues: {
      for (var i = 0; i < 5; i++) s0VQ[i]: Const(0),
      for (var i = 0; i < 5; i++) s0FQ[i]: Const(0, width: flitWidth),
      for (var o = 0; o < 5; o++)
        for (var i = 0; i < 5; i++) s0GrantQ[o][i]: Const(0),
      for (var i = 0; i < 5; i++) outVQ[i]: Const(0),
      for (var i = 0; i < 5; i++) outFQ[i]: Const(0, width: flitWidth),
    }, [
      for (var i = 0; i < 5; i++) ...[
        s0VQ[i] < outVNext[i],
        s0FQ[i] < inF[i],
      ],
      for (var o = 0; o < 5; o++)
        for (var i = 0; i < 5; i++) s0GrantQ[o][i] < grant[i][o],
      for (var i = 0; i < 5; i++) ...[
        outVQ[i] < s0VQ[i],
        outFQ[i] < outFNext[i],
      ],
    ]);

    addOutput('outLocalValid') <= outVQ[0];
    addOutput('outLocalFlit', width: flitWidth) <= outFQ[0];
    addOutput('outNValid') <= outVQ[1];
    addOutput('outNFlit', width: flitWidth) <= outFQ[1];
    addOutput('outSValid') <= outVQ[2];
    addOutput('outSFlit', width: flitWidth) <= outFQ[2];
    addOutput('outEValid') <= outVQ[3];
    addOutput('outEFlit', width: flitWidth) <= outFQ[3];
    addOutput('outWValid') <= outVQ[4];
    addOutput('outWFlit', width: flitWidth) <= outFQ[4];

    addOutput('readyLocal') <= ready[0];
    addOutput('readyN') <= ready[1];
    addOutput('readyS') <= ready[2];
    addOutput('readyE') <= ready[3];
    addOutput('readyW') <= ready[4];
  }
}
