# Particle `compiler-rt` Support

Minimal freestanding runtime routines required by LLVM-generated code on
Particle cores.

Included now:
- `memops.c`: `memcpy`, `memset`, `memmove`

Planned follow-ups:
- 64-bit integer arithmetic (`__muldi3`, `__divdi3`, `__udivdi3`, `__moddi3`,
  `__umoddi3`, shifts) - align register-pair convention with Action AT 3.5 when
  it lands.
- 32-bit soft mul/div for cores built without `mul` (`CAPS0` bit 0) or `div`
  (`CAPS0` bit 1).
- Soft-float `f32`/`f64` routines from LLVM's `compiler-rt/lib/builtins/`.
