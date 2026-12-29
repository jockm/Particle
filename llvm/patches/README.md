# LLVM 23.1.5 Registration Changes

To compile the C++ MC layer in `llvm/backend/`, symlink or copy it to
`llvm/lib/Target/Particle/` inside an LLVM 23.1.5 source checkout and make
these minimal registrations:

## 1. `llvm/include/llvm/TargetParser/Triple.h`

Add `particle` to `enum ArchType` (alphabetically):

```cpp
particle,       // Particle 32-bit RISC
```

And handle `Triple::particle` in `llvm/lib/TargetParser/Triple.cpp`:

- `getArchTypeName`: `case particle: return "particle";`
- `getArchTypePrefix`: `case particle: return "particle";`
- `parseArch`: `.Case("particle", Triple::particle)`
- `getArchPointerBitWidth`: `case Triple::particle: return 32;`
- `isLittleEndian`: `case Triple::particle: return true;`

## 2. `llvm/include/llvm/BinaryFormat/ELF.h`

Choose a temporary experimental machine number (until assigned):

```cpp
EM_PARTICLE = 0x5054, // "PT" (experimental, private use)
```

Define Particle ELF32 relocations in `llvm/include/llvm/BinaryFormat/ELFRelocs/Particle.def`:

```cpp
#ifndef ELF_RELOC
#error "ELF_RELOC must be defined"
#endif

ELF_RELOC(R_PARTICLE_NONE,      0)
ELF_RELOC(R_PARTICLE_32,        1)
ELF_RELOC(R_PARTICLE_BR_FWD4,   2)
ELF_RELOC(R_PARTICLE_BR_BACK4,  3)
ELF_RELOC(R_PARTICLE_BR_FWD8,   4)
ELF_RELOC(R_PARTICLE_BR_BACK8,  5)
ELF_RELOC(R_PARTICLE_BR_16,     6)
ELF_RELOC(R_PARTICLE_PCREL_16,  7)
ELF_RELOC(R_PARTICLE_ABS_B0,    8)
ELF_RELOC(R_PARTICLE_ABS_B1,    9)
ELF_RELOC(R_PARTICLE_ABS_B2,   10)
ELF_RELOC(R_PARTICLE_ABS_B3,   11)
```

And include it in `ELF.h` with `enum { #include "ELFRelocs/Particle.def" };`.

## 3. Configure & build `llvm-mc` / `llvm-objdump`

Homebrew LLVM (`/opt/homebrew/opt/llvm`) ships headers and binaries, not a
CMake build tree. From a local LLVM 23.1.5 source checkout:

```sh
ln -s /Volumes/Sidcar/Projects/StuffLabs/Particle-TableGen/llvm/backend llvm/lib/Target/Particle
cmake -S llvm -B build-particle -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DLLVM_TARGETS_TO_BUILD="" \
  -DLLVM_EXPERIMENTAL_TARGETS_TO_BUILD="Particle" \
  -DLLVM_ENABLE_ASSERTIONS=ON
ninja -C build-particle llvm-mc llvm-objdump llvm-readobj
```

## 4. Run Phase 2 MC round-trip tests

```sh
build-particle/bin/llvm-mc -triple=particle-none-elf -show-encoding llvm/test/mc/basic.s
build-particle/bin/llvm-mc -triple=particle-none-elf -show-encoding llvm/test/mc/two_word.s
```

## 5. `clang` integration (Phase 3)

- `clang/lib/Basic/Targets/Particle.h` + `Particle.cpp`:
  - Data layout: `"e-m:e-p:32:32-i32:32-n32-S32"`
  - Predefined macros: `__particle__` (always), `__particleman__` (when OS is
    `particleman`)
  - Pointer / `int` / `long`: 32-bit; `long long`: 64-bit; `double`: 64-bit
    (soft-float via `compiler-rt`)
  - Register names: `r0`-`r15`, aliases `zero`, `lr`, `sp`
- `clang/lib/Driver/ToolChains/`: add bare-metal / ParticleMan toolchain
  wiring (`-mcpu`, `-nostdlib`, linker script selection).

## 6. `lld` ELF target integration (Phase 3)

- Add `lld/ELF/Arch/Particle.cpp` and register `EM_PARTICLE` in `Target.cpp`:
  - `R_PARTICLE_32`: write 32-bit `val`
  - `R_PARTICLE_BR_FWD4` / `BACK4`: 4-bit halfword displacement
  - `R_PARTICLE_BR_FWD8` / `BACK8`: 8-bit halfword displacement
  - `R_PARTICLE_BR_16`: 16-bit signed halfword displacement (relative to branch PC)
  - `R_PARTICLE_PCREL_16`: 16-bit signed byte displacement (relative to `LEA` PC)
  - `R_PARTICLE_ABS_B0..B3`: byte-select absolute address patches for
    `LDI8` + `PUSH8`

## 7. Run Phase 3 CodeGen tests

```sh
build-particle/bin/llc -mtriple=particle-none-elf llvm/test/codegen/alu.ll -o -
build-particle/bin/llc -mtriple=particle-none-elf llvm/test/codegen/control_flow.ll -o -
```
