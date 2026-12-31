/* Compact repo-owned IEEE-754 binary64 (double) soft-float library (lib/c/f64_soft.c).
 * All functions operate on raw uint64_t IEEE-754 bit patterns so they compile cleanly
 * with -ffreestanding -fno-builtin and no hardware FPU64.
 *
 * Calling convention matches ll2pasm i64 register pairs:
 *   arg0 in R1:R2, arg1 in R3:R4, return in R1:R2. */

typedef unsigned int       u32;
typedef int                s32;
typedef unsigned long long u64;
typedef long long          s64;

#define F64_SIGN  0x8000000000000000ULL
#define F64_EXP   0x7FF0000000000000ULL
#define F64_FRAC  0x000FFFFFFFFFFFFFULL
#define F64_IMPL  0x0010000000000000ULL
#define F64_BIAS  1023
#define F64_QNAN  0x7FF8000000000000ULL

static u64 f64_pack(u32 sign, s32 exp, u64 mant) {
    if (mant == 0) return ((u64)sign) << 63;
    /* Normalize mantissa so bit 52 (F64_IMPL) is set. */
    while (mant >= (F64_IMPL << 1)) {
        mant >>= 1;
        exp++;
    }
    while ((mant & F64_IMPL) == 0 && exp > 0) {
        mant <<= 1;
        exp--;
    }
    if (exp >= 2047) {
        return (((u64)sign) << 63) | F64_EXP;
    }
    if (exp <= 0) {
        s32 shift = 1 - exp;
        if (shift >= 53) return ((u64)sign) << 63;
        mant >>= shift;
        return (((u64)sign) << 63) | (mant & F64_FRAC);
    }
    return (((u64)sign) << 63) | (((u64)exp) << 52) | (mant & F64_FRAC);
}

static int f64_is_nan(u64 a) {
    return ((a & F64_EXP) == F64_EXP) && ((a & F64_FRAC) != 0);
}

static int f64_is_inf(u64 a) {
    return ((a & F64_EXP) == F64_EXP) && ((a & F64_FRAC) == 0);
}

static int f64_is_zero(u64 a) {
    return (a & ~F64_SIGN) == 0;
}

static void f64_unpack(u64 a, u32 *sign, s32 *exp, u64 *mant) {
    *sign = (u32)(a >> 63);
    s32 e = (s32)((a >> 52) & 0x7FFULL);
    u64 f = a & F64_FRAC;
    if (e == 0) {
        *exp = 1;
        *mant = f;
    } else {
        *exp = e;
        *mant = f | F64_IMPL;
    }
}

u64 __f64_add(u64 a, u64 b) {
    if (f64_is_nan(a) || f64_is_nan(b)) return F64_QNAN;
    if (f64_is_inf(a)) {
        if (f64_is_inf(b) && ((a ^ b) & F64_SIGN)) return F64_QNAN;
        return a;
    }
    if (f64_is_inf(b)) return b;
    if (f64_is_zero(a)) return f64_is_zero(b) ? (a & b) : b;
    if (f64_is_zero(b)) return a;

    u32 sa, sb;
    s32 ea, eb;
    u64 ma, mb;
    f64_unpack(a, &sa, &ea, &ma);
    f64_unpack(b, &sb, &eb, &mb);

    /* Ensure |a| >= |b|. */
    if (ea < eb || (ea == eb && ma < mb)) {
        u32 ts = sa; sa = sb; sb = ts;
        s32 te = ea; ea = eb; eb = te;
        u64 tm = ma; ma = mb; mb = tm;
    }

    s32 diff = ea - eb;
    if (diff > 56) return f64_pack(sa, ea, ma);

    /* Shift left by 3 guard bits for rounding. */
    ma <<= 3;
    mb <<= 3;
    if (diff > 0) {
        u64 lost = (mb << (64 - diff));
        mb >>= diff;
        if (lost != 0) mb |= 1;
    }

    u64 mr;
    if (sa == sb) {
        mr = ma + mb;
    } else {
        mr = ma - mb;
        if (mr == 0) return 0;
    }

    /* Normalize with guard bits (implicit bit at position 55). */
    s32 er = ea;
    while (mr >= (F64_IMPL << 4)) {
        u64 sticky = mr & 1ULL;
        mr = (mr >> 1) | sticky;
        er++;
    }
    while (mr < (F64_IMPL << 3) && er > 1) {
        mr <<= 1;
        er--;
    }

    /* Round to nearest-even on bottom 3 bits. */
    u64 rem = mr & 7ULL;
    mr >>= 3;
    if (rem > 4ULL || (rem == 4ULL && (mr & 1ULL))) {
        mr++;
    }
    return f64_pack(sa, er, mr);
}

u64 __f64_sub(u64 a, u64 b) {
    return __f64_add(a, b ^ F64_SIGN);
}

/* 64x64 -> 128 bit multiply using four 32x32 products. */
static void mul64x64(u64 a, u64 b, u64 *hi, u64 *lo) {
    u64 a0 = (u32)a;
    u64 a1 = a >> 32;
    u64 b0 = (u32)b;
    u64 b1 = b >> 32;

    u64 p00 = a0 * b0;
    u64 p01 = a0 * b1;
    u64 p10 = a1 * b0;
    u64 p11 = a1 * b1;

    u64 mid = (p00 >> 32) + (u32)p01 + (u32)p10;
    *lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    *hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
}

u64 __f64_mul(u64 a, u64 b) {
    u32 sr = (u32)((a ^ b) >> 63);
    if (f64_is_nan(a) || f64_is_nan(b)) return F64_QNAN;
    if (f64_is_inf(a)) {
        return f64_is_zero(b) ? F64_QNAN : ((((u64)sr) << 63) | F64_EXP);
    }
    if (f64_is_inf(b)) {
        return f64_is_zero(a) ? F64_QNAN : ((((u64)sr) << 63) | F64_EXP);
    }
    if (f64_is_zero(a) || f64_is_zero(b)) return ((u64)sr) << 63;

    u32 sa, sb;
    s32 ea, eb;
    u64 ma, mb;
    f64_unpack(a, &sa, &ea, &ma);
    f64_unpack(b, &sb, &eb, &mb);

    /* Normalize subnormals before multiplying. */
    while ((ma & F64_IMPL) == 0) { ma <<= 1; ea--; }
    while ((mb & F64_IMPL) == 0) { mb <<= 1; eb--; }

    u64 hi, lo;
    mul64x64(ma, mb, &hi, &lo);
    /* Product of two 53-bit values has bit 104 or 105 set. */
    s32 er = ea + eb - F64_BIAS;
    u64 mr;
    u64 sticky;
    if (hi & (1ULL << 41)) {
        /* 105: shift right 53 */
        mr = (hi << 11) | (lo >> 53);
        sticky = lo & ((1ULL << 53) - 1ULL);
        er++;
    } else {
        /* 104: shift right 52 */
        mr = (hi << 12) | (lo >> 52);
        sticky = lo & ((1ULL << 52) - 1ULL);
    }
    /* Simple round bit check using top bit of sticky. */
    u64 half = (hi & (1ULL << 41)) ? (1ULL << 52) : (1ULL << 51);
    if ((sticky > half) || (sticky == half && (mr & 1ULL))) {
        mr++;
    }
    return f64_pack(sr, er, mr);
}

u64 __f64_div(u64 a, u64 b) {
    u32 sr = (u32)((a ^ b) >> 63);
    if (f64_is_nan(a) || f64_is_nan(b)) return F64_QNAN;
    if (f64_is_inf(a) && f64_is_inf(b)) return F64_QNAN;
    if (f64_is_zero(a) && f64_is_zero(b)) return F64_QNAN;
    if (f64_is_inf(a) || f64_is_zero(b)) return (((u64)sr) << 63) | F64_EXP;
    if (f64_is_zero(a) || f64_is_inf(b)) return ((u64)sr) << 63;

    u32 sa, sb;
    s32 ea, eb;
    u64 ma, mb;
    f64_unpack(a, &sa, &ea, &ma);
    f64_unpack(b, &sb, &eb, &mb);

    while ((ma & F64_IMPL) == 0) { ma <<= 1; ea--; }
    while ((mb & F64_IMPL) == 0) { mb <<= 1; eb--; }

    s32 er = ea - eb + F64_BIAS;
    if (ma < mb) {
        ma <<= 1;
        er--;
    }

    /* Binary restoring division producing 54 bits (53 mantissa + 1 round). */
    u64 q = 0;
    u64 rem = ma;
    for (int i = 0; i < 54; i++) {
        q <<= 1;
        if (rem >= mb) {
            rem -= mb;
            q |= 1ULL;
        }
        rem <<= 1;
    }
    u64 round_bit = q & 1ULL;
    q >>= 1;
    if (round_bit && (rem != 0 || (q & 1ULL))) {
        q++;
    }
    return f64_pack(sr, er, q);
}

/* Returns -1 if a < b, 0 if a == b, 1 if a > b, 2 if unordered (NaN). */
s32 __f64_cmp(u64 a, u64 b) {
    if (f64_is_nan(a) || f64_is_nan(b)) return 2;
    if (f64_is_zero(a) && f64_is_zero(b)) return 0;
    if (a == b) return 0;
    u32 sa = (u32)(a >> 63);
    u32 sb = (u32)(b >> 63);
    if (sa != sb) return sa ? -1 : 1;
    if (sa == 0) return (a < b) ? -1 : 1;
    return (a > b) ? -1 : 1;
}

u64 __f64_from_u32(u32 x) {
    if (x == 0) return 0;
    s32 exp = F64_BIAS + 52;
    u64 m = (u64)x;
    return f64_pack(0, exp, m);
}

u64 __f64_from_s32(s32 x) {
    if (x == 0) return 0;
    u32 sign = 0;
    u32 mag;
    if (x < 0) {
        sign = 1;
        mag = (u32)(0 - x);
    } else {
        mag = (u32)x;
    }
    u64 r = __f64_from_u32(mag);
    return sign ? (r | F64_SIGN) : r;
}

s32 __f64_to_s32(u64 a) {
    if (f64_is_nan(a) || f64_is_zero(a)) return 0;
    u32 sa;
    s32 ea;
    u64 ma;
    f64_unpack(a, &sa, &ea, &ma);
    s32 e = ea - F64_BIAS;
    if (e < 0) return 0;
    if (e >= 31) return sa ? (s32)0x80000000 : 0x7FFFFFFF;
    s32 shift = 52 - e;
    u32 mag = (u32)(ma >> shift);
    return sa ? (s32)(0 - mag) : (s32)mag;
}

u32 __f64_to_u32(u64 a) {
    if (f64_is_nan(a) || f64_is_zero(a)) return 0;
    u32 sa;
    s32 ea;
    u64 ma;
    f64_unpack(a, &sa, &ea, &ma);
    if (sa) return 0;
    s32 e = ea - F64_BIAS;
    if (e < 0) return 0;
    if (e >= 32) return 0xFFFFFFFFU;
    s32 shift = 52 - e;
    return (u32)(ma >> shift);
}

u64 __f64_from_f32(u32 x) {
    u32 sign = x >> 31;
    u32 exp = (x >> 23) & 0xFFU;
    u32 frac = x & 0x7FFFFFU;
    if (exp == 0xFFU) {
        return frac ? F64_QNAN : ((((u64)sign) << 63) | F64_EXP);
    }
    if (exp == 0) {
        if (frac == 0) return ((u64)sign) << 63;
        s32 e = -126;
        while ((frac & 0x800000U) == 0) { frac <<= 1; e--; }
        frac &= 0x7FFFFFU;
        return (((u64)sign) << 63) | (((u64)(e + F64_BIAS)) << 52) | (((u64)frac) << 29);
    }
    s32 e = (s32)exp - 127 + F64_BIAS;
    return (((u64)sign) << 63) | (((u64)e) << 52) | (((u64)frac) << 29);
}

u32 __f64_to_f32(u64 a) {
    u32 sign = (u32)(a >> 63);
    s32 exp = (s32)((a >> 52) & 0x7FFULL);
    u64 frac = a & F64_FRAC;
    if (exp == 0x7FF) {
        return (sign << 31) | 0x7F800000U | (frac ? 0x00400000U : 0U);
    }
    if (exp == 0) {
        return sign << 31;
    }
    s32 e32 = exp - F64_BIAS + 127;
    if (e32 >= 255) return (sign << 31) | 0x7F800000U;
    if (e32 <= 0) return sign << 31;
    u32 f32 = (u32)(frac >> 29);
    u32 rem = (u32)((frac >> 28) & 1ULL);
    u64 sticky = frac & ((1ULL << 28) - 1ULL);
    if (rem && (sticky || (f32 & 1U))) {
        f32++;
        if (f32 & 0x800000U) {
            f32 = 0;
            e32++;
            if (e32 >= 255) return (sign << 31) | 0x7F800000U;
        }
    }
    return (sign << 31) | (((u32)e32) << 23) | (f32 & 0x7FFFFFU);
}
