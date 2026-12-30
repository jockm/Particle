// =============================================================================
// File: apps/tools/psim/lib/fpu32.dart
// Project: Particle RISC Architecture
// Description: Full IEEE 754 binary32 software engine for psim (XTRA fam=000).
//              Supports subnormals, all 5 rounding modes, sticky exception
//              flags, canonical qNaN (0x7FC00000), FMADD.S/FMSUB.S, FCLASS.S,
//              FMIN.S/FMAX.S, comparisons, and integer conversions.
// =============================================================================

import 'dart:typed_data';

const int fpuMask32 = 0xFFFFFFFF;
const int fpuSign32 = 0x80000000;
const int fpuCanonicalQNaN = 0x7FC00000;
const int fpuPosInf = 0x7F800000;
const int fpuNegInf = 0xFF800000;
const int fpuMaxFinite = 0x7F7FFFFF;

// FPCSR rounding mode codes (bits 2:0)
const int fpuRmRNE = 0; // Round to nearest, ties to even
const int fpuRmRTZ = 1; // Round toward zero
const int fpuRmRDN = 2; // Round down (toward -Inf)
const int fpuRmRUP = 3; // Round up (toward +Inf)
const int fpuRmRMM = 4; // Round to nearest, ties away from zero

// FPCSR sticky exception flag masks (bits 7:3)
const int fpuFlagNX = 0x08; // Inexact
const int fpuFlagUF = 0x10; // Underflow
const int fpuFlagOF = 0x20; // Overflow
const int fpuFlagDZ = 0x40; // Divide by zero
const int fpuFlagNV = 0x80; // Invalid operation

const int fpuCsrMask = 0xFF;

/// Result of an FPU32 operation that produces a 32-bit value and sticky flags.
class FpuResult {
  final int bits;
  final int flags;
  const FpuResult(this.bits, this.flags);
}

bool fpuIsNaN(int bits) {
  final u = bits & fpuMask32;
  return ((u >> 23) & 0xFF) == 0xFF && (u & 0x7FFFFF) != 0;
}

bool fpuIsSNaN(int bits) => fpuIsNaN(bits) && (bits & 0x00400000) == 0;

bool fpuIsQNaN(int bits) => fpuIsNaN(bits) && (bits & 0x00400000) != 0;

bool fpuIsInf(int bits) {
  final u = bits & fpuMask32;
  return (u & 0x7FFFFFFF) == fpuPosInf;
}

bool fpuIsZero(int bits) => (bits & 0x7FFFFFFF) == 0;

bool fpuIsSubnormal(int bits) {
  final u = bits & fpuMask32;
  return ((u >> 23) & 0xFF) == 0 && (u & 0x7FFFFF) != 0;
}

int _sign(int bits) => (bits >>> 31) & 1;

int _toSigned32(int val) {
  final u = val & fpuMask32;
  return (u < fpuSign32) ? u : u - 0x100000000;
}

/// Converts a binary32 bit pattern to a Dart double for debugger display.
double fpuBitsToDouble(int bits) {
  final bd = ByteData(4)..setUint32(0, bits & fpuMask32, Endian.little);
  return bd.getFloat32(0, Endian.little);
}

/// Resolves the effective rounding mode from the XTRA `rm` field (0..5) and
/// `fpcsr`. Returns -1 for reserved/invalid modes.
int fpuResolveRm(int rmField, int fpcsr) {
  if (rmField == 0) {
    final dyn = fpcsr & 0x7;
    return dyn <= 4 ? dyn : -1;
  }
  if (rmField >= 1 && rmField <= 5) {
    return rmField - 1;
  }
  return -1;
}

/// Unpacks a finite nonzero binary32 value into `(sign, sig, exp2)` where
/// `value = (-1)^sign * sig * 2^exp2` and `sig > 0`.
(int, BigInt, int) _unpackFiniteNonZero(int bits) {
  final u = bits & fpuMask32;
  final s = (u >>> 31) & 1;
  final e = (u >> 23) & 0xFF;
  final frac = u & 0x7FFFFF;
  if (e == 0) {
    return (s, BigInt.from(frac), -149);
  }
  return (s, BigInt.from((1 << 23) | frac), e - 150);
}

/// Returns whether a rounding increment of +1 ulp should be applied for the
/// given sign, LSB of the truncated significand, half/sticky bits, and mode.
bool _shouldRoundUp(int sign, bool lsb, bool half, bool sticky, int rm) {
  if (!half && !sticky) return false;
  return switch (rm) {
    fpuRmRNE => half && (sticky || lsb),
    fpuRmRTZ => false,
    fpuRmRDN => sign == 1,
    fpuRmRUP => sign == 0,
    fpuRmRMM => half,
    _ => false,
  };
}

/// Exact rounding of `(-1)^sign * sig * 2^exp2` (with `sig > 0`) to binary32,
/// returning the packed 32-bit pattern and sticky flags (`NX`, `UF`, `OF`).
/// Uses after-rounding tininess detection for `UF`.
FpuResult _roundFromBigInt(int sign, BigInt sig, int exp2, int rm) {
  if (sig == BigInt.zero) {
    return FpuResult(sign << 31, 0);
  }

  // Exact bit length gives MSB exponent: unbiased = exp2 + bitLen - 1.
  final bitLen = sig.bitLength;
  var expUnbiased = exp2 + bitLen - 1;

  // First check unbounded-range rounding for tininess after rounding:
  // If we shift to 24 significant bits (p = 24), does it round to >= 2^-126?
  bool isTinyAfterRounding() {
    if (expUnbiased >= -126) return false;
    if (expUnbiased < -127) return true;
    // expUnbiased == -127: only non-tiny after rounding if rounding carries
    // out to 2^24 * 2^-150 = 2^-126.
    final shift = bitLen - 24;
    BigInt q;
    bool half = false;
    bool sticky = false;
    if (shift <= 0) {
      q = sig << (-shift);
    } else {
      q = sig >> shift;
      final remMask = (BigInt.one << shift) - BigInt.one;
      final rem = sig & remMask;
      final halfVal = BigInt.one << (shift - 1);
      half = rem >= halfVal;
      sticky = (rem & (halfVal - BigInt.one)) != BigInt.zero;
    }
    final inc = _shouldRoundUp(sign, q.isOdd, half, sticky, rm);
    if (inc) q += BigInt.one;
    return q < (BigInt.one << 24);
  }

  // Target shift so that the LSB of `q` is at weight 2^targetExp.
  // For normal range: targetExp = expUnbiased - 23.
  // For subnormal range (expUnbiased < -126): targetExp = -149.
  final subnormalPath = expUnbiased < -126;
  final targetExp = subnormalPath ? -149 : (expUnbiased - 23);
  final shift = targetExp - exp2;

  BigInt q;
  bool half = false;
  bool sticky = false;
  if (shift <= 0) {
    q = sig << (-shift);
  } else {
    q = sig >> shift;
    final remMask = (BigInt.one << shift) - BigInt.one;
    final rem = sig & remMask;
    final halfVal = BigInt.one << (shift - 1);
    half = rem >= halfVal;
    sticky = (rem & (halfVal - BigInt.one)) != BigInt.zero;
  }

  final inexact = half || sticky;
  final inc = _shouldRoundUp(sign, q.isOdd, half, sticky, rm);
  if (inc) {
    q += BigInt.one;
  }

  var flags = inexact ? fpuFlagNX : 0;

  if (subnormalPath) {
    if (inexact && isTinyAfterRounding()) {
      flags |= fpuFlagUF;
    }
    final qInt = q.toInt();
    if (qInt >= (1 << 23)) {
      // Rounded up to smallest normal (expBits = 1, frac = 0).
      return FpuResult((sign << 31) | (1 << 23), flags);
    }
    return FpuResult((sign << 31) | qInt, flags);
  }

  // Normal path: handle mantissa carry-out (1.111... -> 10.000...)
  if (q >= (BigInt.one << 24)) {
    q >>= 1;
    expUnbiased += 1;
  }

  if (expUnbiased > 127) {
    flags |= fpuFlagOF | fpuFlagNX;
    final roundToInf = switch (rm) {
      fpuRmRNE || fpuRmRMM => true,
      fpuRmRTZ => false,
      fpuRmRDN => sign == 1,
      fpuRmRUP => sign == 0,
      _ => true,
    };
    final mag = roundToInf ? fpuPosInf : fpuMaxFinite;
    return FpuResult((sign << 31) | mag, flags);
  }

  final expBits = expUnbiased + 127;
  final frac = q.toInt() & 0x7FFFFF;
  return FpuResult((sign << 31) | (expBits << 23) | frac, flags);
}

FpuResult fpuAdd(int a, int b, int rm) {
  final ua = a & fpuMask32;
  final ub = b & fpuMask32;
  final sa = _sign(ua);
  final sb = _sign(ub);
  final sNaN = fpuIsSNaN(ua) || fpuIsSNaN(ub);
  if (fpuIsNaN(ua) || fpuIsNaN(ub)) {
    return FpuResult(fpuCanonicalQNaN, sNaN ? fpuFlagNV : 0);
  }
  final infA = fpuIsInf(ua);
  final infB = fpuIsInf(ub);
  if (infA && infB) {
    if (sa != sb) return const FpuResult(fpuCanonicalQNaN, fpuFlagNV);
    return FpuResult(ua, 0);
  }
  if (infA) return FpuResult(ua, 0);
  if (infB) return FpuResult(ub, 0);

  final zA = fpuIsZero(ua);
  final zB = fpuIsZero(ub);
  if (zA && zB) {
    if (sa == sb) return FpuResult(sa << 31, 0);
    return FpuResult(rm == fpuRmRDN ? fpuSign32 : 0, 0);
  }
  if (zA) return FpuResult(ub, 0);
  if (zB) return FpuResult(ua, 0);

  final (_, sigA, expA) = _unpackFiniteNonZero(ua);
  final (_, sigB, expB) = _unpackFiniteNonZero(ub);
  final minExp = expA < expB ? expA : expB;
  final valA = sigA << (expA - minExp);
  final valB = sigB << (expB - minExp);
  final signedSum = (sa == 1 ? -valA : valA) + (sb == 1 ? -valB : valB);
  if (signedSum == BigInt.zero) {
    return FpuResult(rm == fpuRmRDN ? fpuSign32 : 0, 0);
  }
  final sign = signedSum.isNegative ? 1 : 0;
  return _roundFromBigInt(sign, signedSum.abs(), minExp, rm);
}

FpuResult fpuSub(int a, int b, int rm) => fpuAdd(a, (b ^ fpuSign32) & fpuMask32, rm);

FpuResult fpuMul(int a, int b, int rm) {
  final ua = a & fpuMask32;
  final ub = b & fpuMask32;
  final sign = _sign(ua) ^ _sign(ub);
  final sNaN = fpuIsSNaN(ua) || fpuIsSNaN(ub);
  if (fpuIsNaN(ua) || fpuIsNaN(ub)) {
    return FpuResult(fpuCanonicalQNaN, sNaN ? fpuFlagNV : 0);
  }
  final infA = fpuIsInf(ua);
  final infB = fpuIsInf(ub);
  final zA = fpuIsZero(ua);
  final zB = fpuIsZero(ub);
  if ((infA && zB) || (zA && infB)) {
    return const FpuResult(fpuCanonicalQNaN, fpuFlagNV);
  }
  if (infA || infB) return FpuResult((sign << 31) | fpuPosInf, 0);
  if (zA || zB) return FpuResult(sign << 31, 0);

  final (_, sigA, expA) = _unpackFiniteNonZero(ua);
  final (_, sigB, expB) = _unpackFiniteNonZero(ub);
  return _roundFromBigInt(sign, sigA * sigB, expA + expB, rm);
}

FpuResult fpuFma(int a, int b, int c, int rm) {
  final ua = a & fpuMask32;
  final ub = b & fpuMask32;
  final uc = c & fpuMask32;
  final infA = fpuIsInf(ua);
  final infB = fpuIsInf(ub);
  final zA = fpuIsZero(ua);
  final zB = fpuIsZero(ub);
  final prodInvalid = (infA && zB) || (zA && infB);
  if (fpuIsSNaN(ua) || fpuIsSNaN(ub) || fpuIsSNaN(uc)) {
    return const FpuResult(fpuCanonicalQNaN, fpuFlagNV);
  }
  if (prodInvalid) {
    return const FpuResult(fpuCanonicalQNaN, fpuFlagNV);
  }
  if (fpuIsNaN(ua) || fpuIsNaN(ub) || fpuIsNaN(uc)) {
    return const FpuResult(fpuCanonicalQNaN, 0);
  }
  final prodSign = _sign(ua) ^ _sign(ub);
  final cSign = _sign(uc);
  if (infA || infB) {
    if (fpuIsInf(uc) && prodSign != cSign) {
      return const FpuResult(fpuCanonicalQNaN, fpuFlagNV);
    }
    return FpuResult((prodSign << 31) | fpuPosInf, 0);
  }
  if (fpuIsInf(uc)) {
    return FpuResult(uc, 0);
  }
  if (zA || zB) {
    if (fpuIsZero(uc)) {
      if (prodSign == cSign) return FpuResult(prodSign << 31, 0);
      return FpuResult(rm == fpuRmRDN ? fpuSign32 : 0, 0);
    }
    return FpuResult(uc, 0);
  }
  final (_, sigA, expA) = _unpackFiniteNonZero(ua);
  final (_, sigB, expB) = _unpackFiniteNonZero(ub);
  final prodMag = sigA * sigB;
  final prodExp = expA + expB;
  if (fpuIsZero(uc)) {
    return _roundFromBigInt(prodSign, prodMag, prodExp, rm);
  }
  final (_, sigC, expC) = _unpackFiniteNonZero(uc);
  final minExp = prodExp < expC ? prodExp : expC;
  final valP = prodMag << (prodExp - minExp);
  final valC = sigC << (expC - minExp);
  final sum = (prodSign == 1 ? -valP : valP) + (cSign == 1 ? -valC : valC);
  if (sum == BigInt.zero) {
    return FpuResult(rm == fpuRmRDN ? fpuSign32 : 0, 0);
  }
  final sign = sum.isNegative ? 1 : 0;
  return _roundFromBigInt(sign, sum.abs(), minExp, rm);
}

FpuResult fpuDiv(int a, int b, int rm) {
  final ua = a & fpuMask32;
  final ub = b & fpuMask32;
  final sign = _sign(ua) ^ _sign(ub);
  final sNaN = fpuIsSNaN(ua) || fpuIsSNaN(ub);
  if (fpuIsNaN(ua) || fpuIsNaN(ub)) {
    return FpuResult(fpuCanonicalQNaN, sNaN ? fpuFlagNV : 0);
  }
  final infA = fpuIsInf(ua);
  final infB = fpuIsInf(ub);
  final zA = fpuIsZero(ua);
  final zB = fpuIsZero(ub);
  if ((infA && infB) || (zA && zB)) {
    return const FpuResult(fpuCanonicalQNaN, fpuFlagNV);
  }
  if (zB) return FpuResult((sign << 31) | fpuPosInf, fpuFlagDZ);
  if (infA || zA) return FpuResult((sign << 31) | (infA ? fpuPosInf : 0), 0);
  if (infB) return FpuResult(sign << 31, 0);

  final (_, sigA, expA) = _unpackFiniteNonZero(ua);
  final (_, sigB, expB) = _unpackFiniteNonZero(ub);
  // Shift dividend left so quotient has plenty of bits for both normal and
  // subnormal rounding, plus an exact sticky bit from the remainder.
  final shift = 64;
  final q = (sigA << shift) ~/ sigB;
  final rem = (sigA << shift) % sigB;
  final sigWithSticky = rem == BigInt.zero ? (q << 1) : ((q << 1) | BigInt.one);
  return _roundFromBigInt(sign, sigWithSticky, expA - expB - shift - 1, rm);
}

FpuResult fpuSqrt(int a, int rm) {
  final ua = a & fpuMask32;
  if (fpuIsSNaN(ua)) return const FpuResult(fpuCanonicalQNaN, fpuFlagNV);
  if (fpuIsQNaN(ua)) return const FpuResult(fpuCanonicalQNaN, 0);
  if (fpuIsZero(ua)) return FpuResult(ua, 0); // sqrt(-0) = -0, sqrt(+0) = +0
  if (_sign(ua) == 1) return const FpuResult(fpuCanonicalQNaN, fpuFlagNV);
  if (fpuIsInf(ua)) return const FpuResult(fpuPosInf, 0);

  final (_, sigA, expA) = _unpackFiniteNonZero(ua);
  // Choose even shift exponent so sqrt(sigA * 2^expA) = sqrt(scaled) * 2^(resExp).
  var shift = 64;
  if (((expA - shift) & 1) != 0) shift++;
  final scaled = sigA << shift;
  final resExp = (expA - shift) >> 1;

  // Exact integer square root using Newton's method on BigInt.
  var x = BigInt.one << ((scaled.bitLength + 1) >> 1);
  while (true) {
    final next = (x + scaled ~/ x) >> 1;
    if (next >= x) break;
    x = next;
  }
  while ((x + BigInt.one) * (x + BigInt.one) <= scaled) {
    x += BigInt.one;
  }
  while (x * x > scaled) {
    x -= BigInt.one;
  }
  final exact = (x * x) == scaled;
  final sigWithSticky = exact ? (x << 1) : ((x << 1) | BigInt.one);
  return _roundFromBigInt(0, sigWithSticky, resExp - 1, rm);
}

/// IEEE 754-2008 minNum (FMIN.S).
FpuResult fpuMin(int a, int b) {
  final ua = a & fpuMask32;
  final ub = b & fpuMask32;
  final nanA = fpuIsNaN(ua);
  final nanB = fpuIsNaN(ub);
  final flags = (fpuIsSNaN(ua) || fpuIsSNaN(ub)) ? fpuFlagNV : 0;
  if (nanA && nanB) return FpuResult(fpuCanonicalQNaN, flags);
  if (nanA) return FpuResult(ub, flags);
  if (nanB) return FpuResult(ua, flags);
  if (fpuIsZero(ua) && fpuIsZero(ub)) {
    return FpuResult((_sign(ua) == 1 || _sign(ub) == 1) ? fpuSign32 : 0, 0);
  }
  final da = fpuBitsToDouble(ua);
  final db = fpuBitsToDouble(ub);
  return FpuResult(da < db ? ua : ub, 0);
}

/// IEEE 754-2008 maxNum (FMAX.S).
FpuResult fpuMax(int a, int b) {
  final ua = a & fpuMask32;
  final ub = b & fpuMask32;
  final nanA = fpuIsNaN(ua);
  final nanB = fpuIsNaN(ub);
  final flags = (fpuIsSNaN(ua) || fpuIsSNaN(ub)) ? fpuFlagNV : 0;
  if (nanA && nanB) return FpuResult(fpuCanonicalQNaN, flags);
  if (nanA) return FpuResult(ub, flags);
  if (nanB) return FpuResult(ua, flags);
  if (fpuIsZero(ua) && fpuIsZero(ub)) {
    return FpuResult((_sign(ua) == 0 || _sign(ub) == 0) ? 0 : fpuSign32, 0);
  }
  final da = fpuBitsToDouble(ua);
  final db = fpuBitsToDouble(ub);
  return FpuResult(da > db ? ua : ub, 0);
}

FpuResult fpuEq(int a, int b) {
  final ua = a & fpuMask32;
  final ub = b & fpuMask32;
  if (fpuIsSNaN(ua) || fpuIsSNaN(ub)) return const FpuResult(0, fpuFlagNV);
  if (fpuIsNaN(ua) || fpuIsNaN(ub)) return const FpuResult(0, 0);
  if (fpuIsZero(ua) && fpuIsZero(ub)) return const FpuResult(1, 0);
  return FpuResult(ua == ub ? 1 : 0, 0);
}

FpuResult fpuLt(int a, int b) {
  final ua = a & fpuMask32;
  final ub = b & fpuMask32;
  if (fpuIsNaN(ua) || fpuIsNaN(ub)) return const FpuResult(0, fpuFlagNV);
  if (fpuIsZero(ua) && fpuIsZero(ub)) return const FpuResult(0, 0);
  return FpuResult(fpuBitsToDouble(ua) < fpuBitsToDouble(ub) ? 1 : 0, 0);
}

FpuResult fpuLe(int a, int b) {
  final ua = a & fpuMask32;
  final ub = b & fpuMask32;
  if (fpuIsNaN(ua) || fpuIsNaN(ub)) return const FpuResult(0, fpuFlagNV);
  if (fpuIsZero(ua) && fpuIsZero(ub)) return const FpuResult(1, 0);
  return FpuResult(fpuBitsToDouble(ua) <= fpuBitsToDouble(ub) ? 1 : 0, 0);
}

/// RISC-V compatible 10-bit FCLASS.S mask.
int fpuClassify(int a) {
  final u = a & fpuMask32;
  final s = _sign(u);
  final exp = (u >> 23) & 0xFF;
  final frac = u & 0x7FFFFF;
  if (exp == 0xFF) {
    if (frac == 0) return s == 1 ? (1 << 0) : (1 << 7); // -Inf / +Inf
    return (frac & 0x400000) == 0 ? (1 << 8) : (1 << 9); // sNaN / qNaN
  }
  if (exp == 0) {
    if (frac == 0) return s == 1 ? (1 << 3) : (1 << 4); // -0 / +0
    return s == 1 ? (1 << 2) : (1 << 5); // neg / pos subnormal
  }
  return s == 1 ? (1 << 1) : (1 << 6); // neg / pos normal
}

FpuResult fpuCvtSFromW(int s32, int rm) {
  final v = _toSigned32(s32);
  if (v == 0) return const FpuResult(0, 0);
  final sign = v < 0 ? 1 : 0;
  return _roundFromBigInt(sign, BigInt.from(v.abs()), 0, rm);
}

FpuResult fpuCvtSFromWU(int u32, int rm) {
  final v = u32 & fpuMask32;
  if (v == 0) return const FpuResult(0, 0);
  return _roundFromBigInt(0, BigInt.from(v), 0, rm);
}

FpuResult _cvtToInt(int a, int rm, {required bool signed}) {
  final ua = a & fpuMask32;
  final maxInt = signed ? BigInt.from(0x7FFFFFFF) : BigInt.from(0xFFFFFFFF);
  final minInt = signed ? BigInt.from(-0x80000000) : BigInt.zero;

  if (fpuIsNaN(ua)) {
    return FpuResult(maxInt.toInt() & fpuMask32, fpuFlagNV);
  }
  final s = _sign(ua);
  if (fpuIsInf(ua)) {
    final res = s == 1 ? minInt : maxInt;
    return FpuResult(res.toInt() & fpuMask32, fpuFlagNV);
  }
  if (fpuIsZero(ua)) {
    return const FpuResult(0, 0);
  }

  final (_, sig, exp2) = _unpackFiniteNonZero(ua);
  BigInt mag;
  bool inexact = false;
  if (exp2 >= 0) {
    // Already an exact integer; check overflow quickly without huge shifts.
    if (exp2 > 32) {
      final res = s == 1 ? minInt : maxInt;
      return FpuResult(res.toInt() & fpuMask32, fpuFlagNV);
    }
    mag = sig << exp2;
  } else {
    final shift = -exp2;
    if (shift > sig.bitLength + 1) {
      mag = BigInt.zero;
      inexact = true;
      final inc = _shouldRoundUp(s, false, false, true, rm);
      if (inc) mag = BigInt.one;
    } else {
      mag = sig >> shift;
      final remMask = (BigInt.one << shift) - BigInt.one;
      final rem = sig & remMask;
      final halfVal = BigInt.one << (shift - 1);
      final half = rem >= halfVal;
      final sticky = (rem & (halfVal - BigInt.one)) != BigInt.zero;
      inexact = half || sticky;
      if (_shouldRoundUp(s, mag.isOdd, half, sticky, rm)) {
        mag += BigInt.one;
      }
    }
  }

  final val = s == 1 ? -mag : mag;
  if (val > maxInt) {
    return FpuResult(maxInt.toInt() & fpuMask32, fpuFlagNV);
  }
  if (val < minInt) {
    return FpuResult(minInt.toInt() & fpuMask32, fpuFlagNV);
  }
  return FpuResult(val.toInt() & fpuMask32, inexact ? fpuFlagNX : 0);
}

FpuResult fpuCvtWFromS(int a, int rm) => _cvtToInt(a, rm, signed: true);
FpuResult fpuCvtWUFromS(int a, int rm) => _cvtToInt(a, rm, signed: false);
