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
