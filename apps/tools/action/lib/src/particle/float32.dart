part of '../compiler.dart';

// ------------------------------------------------------------------------------
// IEEE 754 binary32 (f32) on Particle (--float=soft|hard)
// ------------------------------------------------------------------------------
//
// In both modes, f32 values travel as 32-bit IEEE 754 bit patterns in GPRs
// and memory so locals, globals, fast zero-page globals, type fields, arrays,
// slices, parameters, return values, tuples, and CSP channels all work without
// changing the existing ABI.
//
//   --float=soft (default): emits RCALLs to lib/float32.asm (included only
//                           when a program uses a soft-float operation, so
//                           integer programs stay byte-identical).
//   --float=hard:           moves operands into F1/F2 with FMV.W.X, executes
//                           native XTRA FPU32 instructions, and moves the
//                           result back with FMV.X.W (no soft-float library).

/// The registers that an operation of `--float=hard` uses. Nothing is in them
/// between operations, so a call or a change of task keeps nothing of the FPU.
const _floatScratch = [1, 2];

extension _Float32 on CodeGen {
  /// Packs a Dart double into an unsigned 32-bit IEEE 754 binary32 pattern.
  int _f32Bits(double v) {
    final bd = ByteData(4)..setFloat32(0, v, Endian.little);
    return bd.getUint32(0, Endian.little);
  }

  /// The starting value of an `f32` global as its bits; null for another type.
  int? _f32Init(VarDeclNode d) {
    final init = d.initExpr;
    if (init == null || d.isPtr || cleanName(d.typeName) != 'f32') return null;
    return _f32Bits(_tryFloatConst(init)?.$1 ?? _constExact(init).value.toDouble());
  }

  /// Whether [e] is an f32 expression (literal, float constant, float variable,
  /// float conversion, or arithmetic on floats).
  bool _isF32(AstNode e) {
    if (e is FloatLitNode || e.asFloat != null) return true;
    if (e is ConvertNode) return cleanName(e.typeName) == 'f32';
    if (e is UnaryOpNode && e.op == '-') return _isF32(e.operand);
    if (e is BinaryOpNode && !e.identity) {
      if (e.op == '=') return _isF32(e.left);
      if (const ['+', '-', '*', '/'].contains(e.op)) {
        return _isF32(e.left) || _isF32(e.right);
      }
      return false;
    }
    if (e is CompoundAssignNode) return _isF32(e.lhs);
    if (e is VarAccessNode) {
      final fc = _floatConsts[e.name];
      if (fc != null && fc.$2 == 'f32' && !locals.containsKey(e.name) && !globals.contains(e.name)) {
        return true;
      }
    }
    try {
      final (t, isPtr) = _getExprType(e);
      return !isPtr && cleanName(t) == 'f32';
    } on CompileError {
      return false;
    }
  }

  /// Whether [e] is a relational comparison on f32 operands.
  bool _comparesF32(AstNode e) =>
      e is BinaryOpNode &&
      _isRelationalOp(e.op) &&
      !e.identity &&
      (_isF32(e.left) || _isF32(e.right));

  /// Emits an f32 constant (literal or `const f32`).
  void _emitF32Lit(double v, int targetReg) {
    final bits = _f32Bits(v);
    emitImmediate(targetReg, bits);
  }

  /// Emits an f32 binary arithmetic or relational operation on operands
  /// already loaded into R1 (`lhs`) and R2 (`rhs`). Result is left in R1.
  void _emitF32BinaryCalc(String op, int targetReg) {
    if (hardFloat) {
      switch (op) {
        case '+':
          emit('FMV.W.X F1, R1');
          emit('FMV.W.X F2, R2');
          emit('FADD.S  F1, F1, F2');
          emit('FMV.X.W R$targetReg, F1');
        case '-':
          emit('FMV.W.X F1, R1');
          emit('FMV.W.X F2, R2');
          emit('FSUB.S  F1, F1, F2');
          emit('FMV.X.W R$targetReg, F1');
        case '*':
          emit('FMV.W.X F1, R1');
          emit('FMV.W.X F2, R2');
          emit('FMUL.S  F1, F1, F2');
          emit('FMV.X.W R$targetReg, F1');
        case '/':
          emit('FMV.W.X F1, R1');
          emit('FMV.W.X F2, R2');
          emit('FDIV.S  F1, F1, F2');
          emit('FMV.X.W R$targetReg, F1');
        case '==':
          emit('FMV.W.X F1, R1');
          emit('FMV.W.X F2, R2');
          emit('FEQ.S   R$targetReg, F1, F2');
        case '!=':
          emit('FMV.W.X F1, R1');
          emit('FMV.W.X F2, R2');
          emit('FEQ.S   R$targetReg, F1, F2');
          emit('SEQ     R$targetReg, R0');
        case '<':
          emit('FMV.W.X F1, R1');
          emit('FMV.W.X F2, R2');
          emit('FLT.S   R$targetReg, F1, F2');
        case '<=':
          emit('FMV.W.X F1, R1');
          emit('FMV.W.X F2, R2');
          emit('FLE.S   R$targetReg, F1, F2');
        case '>':
          emit('FMV.W.X F1, R1');
          emit('FMV.W.X F2, R2');
          emit('FLT.S   R$targetReg, F2, F1');
        case '>=':
          emit('FMV.W.X F1, R1');
          emit('FMV.W.X F2, R2');
          emit('FLE.S   R$targetReg, F2, F1');
        default:
          throw CompileError("unsupported f32 operator '$op'");
      }
      return;
    }

    // Soft-float path (lib/float32.asm)
    _usesFloat32Routines = true;
    switch (op) {
      case '+':
        emit('RCALL   __fadd32');
      case '-':
        emit('RCALL   __fsub32');
      case '*':
        emit('RCALL   __fmul32');
      case '/':
        emit('RCALL   __fdiv32');
      case '==':
        emit('RCALL   __feq32');
      case '!=':
        emit('RCALL   __feq32');
        emit('SEQ     R1, R0');
      case '<':
        emit('RCALL   __flt32');
      case '<=':
        emit('RCALL   __fle32');
      case '>':
        emit('LD      R3, R1');
        emit('LD      R1, R2');
        emit('LD      R2, R3');
        emit('RCALL   __flt32');
      case '>=':
        emit('LD      R3, R1');
        emit('LD      R1, R2');
        emit('LD      R2, R3');
        emit('RCALL   __fle32');
      default:
        throw CompileError("unsupported f32 operator '$op'");
    }
    if (targetReg != 1) emit('LD      R$targetReg, R1');
  }

  /// Generates an f32 unary negation in [targetReg].
  void _genF32Neg(AstNode operand, int targetReg) {
    genExpr(operand, targetReg);
    if (hardFloat) {
      emit('FMV.W.X F1, R$targetReg');
      emit('FNEG.S  F1, F1');
      emit('FMV.X.W R$targetReg, F1');
    } else {
      final scratch = targetReg == 11 ? 12 : 11;
      emitImmediate(scratch, 0x80000000);
      emit('XOR     R$targetReg, R$scratch', 'f32 unary -');
    }
  }

  /// Generates an f32 binary arithmetic or comparison expression into [targetReg].
  void _genF32Binary(BinaryOpNode expr, int targetReg) {
    // Evaluate left (handling untyped int constant in float context)
    _genF32Operand(expr.left, 1);
    emit('PUSH32  R1', 'Preserve f32 LHS');
    stackOffset += 4;
    _genF32Operand(expr.right, 2);
    emit('POP32   R1', 'Restore f32 LHS');
    stackOffset -= 4;
    _emitF32BinaryCalc(expr.op, targetReg);
  }

  /// Evaluates [expr] as an f32 bit pattern into [reg], converting an untyped
  /// integer constant (e.g. `x * 2`) to its exact binary32 bit pattern.
  void _genF32Operand(AstNode expr, int reg) {
    if (!_isF32(expr)) {
      final c = _tryConst(expr);
      if (c != null) {
        _emitF32Lit(c.value.toDouble(), reg);
        return;
      }
    }
    genExpr(expr, reg);
  }

  /// Handles `f32(x)`, `s32(f)`, `u32(f)` (and narrower int targets from f32).
  /// Returns true if handled, false for normal integer conversions.
  bool _genF32Convert(ConvertNode expr, int targetReg) {
    final dst = cleanName(expr.typeName);
    final srcIsF32 = _isF32(expr.expr);
    if (dst == 'f32') {
      if (srcIsF32) {
        genExpr(expr.expr, targetReg);
        return true;
      }
      final c = _tryConst(expr.expr);
      if (c != null) {
        _emitF32Lit(c.value.toDouble(), targetReg);
        return true;
      }
      final signed = _isSignedOperand(expr.expr);
      genExpr(expr.expr, 1);
      if (hardFloat) {
        emit(signed ? 'FCVT.S.W F1, R1' : 'FCVT.S.WU F1, R1');
        emit('FMV.X.W R$targetReg, F1');
      } else {
        _usesFloat32Routines = true;
        emit(signed ? 'RCALL   __fcvt_s_w' : 'RCALL   __fcvt_s_wu');
        if (targetReg != 1) emit('LD      R$targetReg, R1');
      }
      return true;
    }
    if (!srcIsF32) return false;
    // Converting f32 -> integer (RTZ, saturating on overflow/NaN)
    final unsigned = dst == 'u32' || dst == 'u16' || dst == 'u8';
    genExpr(expr.expr, 1);
    if (hardFloat) {
      emit('FMV.W.X F1, R1');
      emit(unsigned ? 'FCVT.WU.S R$targetReg, F1, RTZ' : 'FCVT.W.S R$targetReg, F1, RTZ');
    } else {
      _usesFloat32Routines = true;
      emit(unsigned ? 'RCALL   __fcvt_wu_s' : 'RCALL   __fcvt_w_s');
      if (targetReg != 1) emit('LD      R$targetReg, R1');
    }
    // Truncate/extend for sub-word targets
    final scratch = targetReg == 14 ? 13 : 14;
    switch (dst) {
      case 'u8':
        emitImmediate(scratch, 0xFF);
        emit('AND     R$targetReg, R$scratch');
      case 'u16':
        emitImmediate(scratch, 0xFFFF);
        emit('AND     R$targetReg, R$scratch');
      case 's8':
        emit('SEXT8   R$targetReg');
      case 's16':
        emit('SEXT16  R$targetReg');
    }
    return true;
  }
}
