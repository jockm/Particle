// =============================================================================
// File: hdl/particle/lib/ks_adder.dart
// Description: A Kogge-Stone adder, written out (the deep core, step D):
//              log2(n) levels of generate and propagate, for adders that
//              must fit about 1 ns at 130 nm.
// =============================================================================

import 'package:rohd/rohd.dart';

/// [a] + [b] + [cin] as a Kogge-Stone adder (written out, not left to
/// synthesis: about 0.86 ns for 32 bits on IHP, against 1.2 for Yosys's).
Logic ksAdd(Logic a, Logic b, [Logic? cin]) => ksAddCarry(a, b, cin).sum;

/// [a] + [b] + [cin] as a Kogge-Stone adder, with its carry out: a module
/// of its own (`ParticleKsAdd<n>`), so synthesis can keep its hierarchy
/// and map it alone. Mapped with the whole core, ABC lets every path that
/// isn't the deepest grow toward the deepest to save area, and turned
/// these adders into ripple carry chains (3.3 ns for 16 bits on IHP, from
/// about 0.7)
({Logic sum, Logic carry}) ksAddCarry(Logic a, Logic b, [Logic? cin]) {
  final m = KsAdder(a, b, cin ?? Const(0));
  return (sum: m.sum, carry: m.carry);
}

/// The Kogge-Stone adder as a module (see [ksAddCarry]).
class KsAdder extends Module {
  /// The sum.
  Logic get sum => output('sum');

  /// The carry out.
  Logic get carry => output('carry');

  /// [a] + [b] + [cin].
  KsAdder(Logic a, Logic b, Logic cin)
      : super(
            name: 'ks_add${a.width}',
            definitionName: 'ParticleKsAdd${a.width}') {
    a = addInput('a', a, width: a.width);
    b = addInput('b', b, width: b.width);
    cin = addInput('cin', cin);
    final r = _ksAddCarry(a, b, cin);
    addOutput('sum', width: a.width) <= r.sum;
    addOutput('carry') <= r.carry;
  }
}

({Logic sum, Logic carry}) _ksAddCarry(Logic a, Logic b, [Logic? cin]) {
  final n = a.width;
  var g = [for (var i = 0; i < n; i++) a[i] & b[i]];
  var p = [for (var i = 0; i < n; i++) a[i] ^ b[i]];
  final p0 = p;
  if (cin != null) {
    // the carry in as a generate below bit 0
    g = [g[0] | (p[0] & cin), ...g.skip(1)];
  }
  for (var d = 1; d < n; d *= 2) {
    final g2 = <Logic>[], p2 = <Logic>[];
    for (var i = 0; i < n; i++) {
      if (i >= d) {
        g2.add(g[i] | (p[i] & g[i - d]));
        p2.add(p[i] & p[i - d]);
      } else {
        g2.add(g[i]);
        p2.add(p[i]);
      }
    }
    g = g2;
    p = p2;
  }
  return (
    sum: [
      for (var i = 0; i < n; i++)
        i == 0 ? (cin == null ? p0[0] : p0[0] ^ cin) : p0[i] ^ g[i - 1],
    ].rconcat(),
    carry: g[n - 1],
  );
}

/// [a] + [k], [k] a constant, as a Kogge-Stone adder in a module of its
/// own (`ParticleKsAdd<n>c<k>`), so the constant simplifies it inside and
/// synthesis can keep it apart (see [ksAddCarry]).
Logic ksAddConst(Logic a, int k) => KsAddConst(a, k).sum;

/// The constant add as a module (see [ksAddConst]).
class KsAddConst extends Module {
  /// The sum.
  Logic get sum => output('sum');

  /// [a] + [k] (modulo 2^width).
  KsAddConst(Logic a, int k)
      : super(
            name: 'ks_add${a.width}c',
            definitionName: 'ParticleKsAdd${a.width}c'
                '${(k & ((1 << a.width) - 1)).toRadixString(16)}') {
    a = addInput('a', a, width: a.width);
    addOutput('sum', width: a.width) <=
        _ksAddCarry(a, Const(k & ((1 << a.width) - 1), width: a.width)).sum;
  }
}
