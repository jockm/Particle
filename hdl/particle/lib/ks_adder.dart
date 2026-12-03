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

/// [a] + [b] + [cin] as a Kogge-Stone adder, with its carry out.
({Logic sum, Logic carry}) ksAddCarry(Logic a, Logic b, [Logic? cin]) {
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
