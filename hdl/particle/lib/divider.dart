// =============================================================================
// File: hdl/particle/lib/divider.dart
// Architecture: Particle 32-bit RISC
// =============================================================================

import 'package:rohd/rohd.dart';
import 'constants.dart';
import 'ks_adder.dart';

class ParticleDivider extends Module {
  Logic get clk => input('clk');
  Logic get reset => input('reset');
  Logic get start => input('start');
  /// Abandons a division in progress (the core takes an MBOX trap).
  Logic get abort => input('abort');
  Logic get isSigned => input('isSigned');
  Logic get dividend => input('dividend');
  Logic get divisor => input('divisor');

  Logic get quotient => output('quotient');
  Logic get remainder => output('remainder');
  Logic get done => output('done');

  /// The deep core's (step D): one Kogge-Stone subtract a step (its carry is
  /// the compare), and the result's sign applied in a cycle of its own, so
  /// no step chains adders. One cycle longer. Default: false.
  final bool fast;

  ParticleDivider({
    required Logic clk,
    required Logic reset,
    required Logic start,
    required Logic isSigned,
    required Logic dividend,
    required Logic divisor,
    Logic? abort,
    Logic? hold,
    this.fast = false,
    super.name = 'particle_divider',
  }) {
    addInput('clk', clk);
    addInput('reset', reset);
    addInput('start', start);
    addInput('abort', abort ?? Const(0));
    if (hold != null) addInput('hold', hold);
    addInput('isSigned', isSigned);
    addInput('dividend', dividend, width: ParticleWidths.word);
    addInput('divisor', divisor, width: ParticleWidths.word);

    addOutput('quotient', width: ParticleWidths.word);
    addOutput('remainder', width: ParticleWidths.word);
    addOutput('done');

    _build();
  }

  void _build() {
    final busy = Logic(name: 'busy');
    final count = Logic(name: 'count', width: 6);
    final regDivisor = Logic(name: 'regDivisor', width: 32);
    final acc = Logic(name: 'acc', width: 64);
    final signResQuot = Logic(name: 'signResQuot');
    final signResRem = Logic(name: 'signResRem');
    final divByZero = Logic(name: 'divByZero');
    final overflow = Logic(name: 'overflow');

    final absDividend = mux(
      isSigned & dividend.slice(31, 31).eq(1),
      Const(0, width: 32) - dividend,
      dividend,
    );
    final absDivisor = mux(
      isSigned & divisor.slice(31, 31).eq(1),
      Const(0, width: 32) - divisor,
      divisor,
    );

    // One bit shift left of the 64-bit working register
    final accShifted = [acc.slice(62, 0), Const(0, width: 1)].concat();
    final remPart = accShifted.slice(63, 32);
    final quotPart = accShifted.slice(31, 0);

    // (fast: one adder, remPart + ~regDivisor + 1, its carry the compare)
    final sub = fast ? ksAddCarry(remPart, ~regDivisor, Const(1)) : null;
    final subDiff = fast ? sub!.sum : remPart - regDivisor;
    final subOk = fast ? sub!.carry : remPart >= regDivisor;
    // (fast: the last step's result, registered, then its sign applied)
    final fin = Logic(name: 'finish');

    final nextAcc = mux(
      subOk,
      [subDiff, quotPart.slice(31, 1), Const(1, width: 1)].concat(),
      [remPart, quotPart.slice(31, 1), Const(0, width: 1)].concat(),
    );

    final resAcc = fast ? acc : nextAcc;
    final finalQuot = mux(
      signResQuot,
      fast
          ? ksAdd(~resAcc.slice(31, 0), Const(0, width: 32), Const(1))
          : Const(0, width: 32) - resAcc.slice(31, 0),
      resAcc.slice(31, 0),
    );
    final finalRem = mux(
      signResRem,
      fast
          ? ksAdd(~resAcc.slice(63, 32), Const(0, width: 32), Const(1))
          : Const(0, width: 32) - resAcc.slice(63, 32),
      resAcc.slice(63, 32),
    );

    // With a hold input (the core's memWait) the divider keeps its state
    // while it is high: done is a single cycle's pulse, which a held core
    // would miss
    List<Conditional> _held(List<Conditional> body) =>
        inputs.containsKey('hold') ? [If(~input('hold'), then: body)] : body;
    Sequential(clk, reset: reset, resetValues: {
      busy: Const(0),
      count: Const(0, width: 6),
      done: Const(0),
      quotient: Const(0, width: 32),
      remainder: Const(0, width: 32),
      acc: Const(0, width: 64),
      regDivisor: Const(0, width: 32),
      if (fast) fin: Const(0),
    }, _held([
      If(abort, then: [
        busy < Const(0),
        done < Const(0),
        if (fast) fin < Const(0),
      ], orElse: [
      If(start & ~busy, then: [
        busy < Const(1),
        done < Const(0),
        count < Const(32, width: 6),
        divByZero < divisor.eq(0),
        overflow < isSigned & dividend.eq(0x80000000) & divisor.eq(0xFFFFFFFF),
        signResQuot <
            isSigned & (dividend.slice(31, 31) ^ divisor.slice(31, 31)),
        signResRem < isSigned & dividend.slice(31, 31),
        regDivisor < absDivisor,
        acc < [Const(0, width: 32), absDividend].concat(),
      ], orElse: [
        If(busy, then: [
          If(divByZero, then: [
            busy < Const(0),
            done < Const(1),
            quotient < Const(0xFFFFFFFF, width: 32),
            remainder < dividend,
          ], orElse: [
            If(overflow, then: [
              busy < Const(0),
              done < Const(1),
              quotient < Const(0x80000000, width: 32),
              remainder < Const(0, width: 32),
            ], orElse: [
              if (fast) ...[
                If(fin, then: [
                  fin < Const(0),
                  busy < Const(0),
                  done < Const(1),
                  quotient < finalQuot,
                  remainder < finalRem,
                ], orElse: [
                  acc < nextAcc,
                  count < count - Const(1, width: 6),
                  If(count.eq(1), then: [fin < Const(1)]),
                ]),
              ] else ...[
                acc < nextAcc,
                count < count - Const(1, width: 6),
                If(count.eq(1), then: [
                  busy < Const(0),
                  done < Const(1),
                  quotient < finalQuot,
                  remainder < finalRem,
                ]),
              ],
            ]),
          ]),
        ], orElse: [
          done < Const(0),
        ]),
      ]),
      ]),
    ]));
  }
}
