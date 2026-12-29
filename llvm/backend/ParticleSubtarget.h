//===-- ParticleSubtarget.h - Define Subtarget for Particle ----*- C++ -*-===//

#ifndef LLVM_LIB_TARGET_PARTICLE_PARTICLESUBTARGET_H
#define LLVM_LIB_TARGET_PARTICLE_PARTICLESUBTARGET_H

#include "ParticleFrameLowering.h"
#include "ParticleISelLowering.h"
#include "ParticleInstrInfo.h"
#include "ParticleRegisterInfo.h"
#include "llvm/CodeGen/SelectionDAGTargetInfo.h"
#include "llvm/CodeGen/TargetSubtargetInfo.h"

#define GET_SUBTARGETINFO_HEADER
#include "ParticleGenSubtargetInfo.inc"

namespace llvm {
class StringRef;
class TargetMachine;

class ParticleSubtarget : public ParticleGenSubtargetInfo {
  bool HasMul = false;
  bool HasDiv = false;
  bool HasPointerModes = false;
  bool HasSubword = false;
  bool HasShadowBank = false;
  bool HasLongBranches = false;
  bool HasImmBextr = false;
  bool HasWaitHalt = false;
  bool HasMboxReceive = false;
  bool HasLoadOverlap = false;
  bool HasWideFetch = false;

  ParticleRegisterInfo RegInfo;
  ParticleInstrInfo InstrInfo;
  ParticleFrameLowering FrameLowering;
  ParticleTargetLowering TLInfo;
  SelectionDAGTargetInfo TSInfo;

public:
  ParticleSubtarget(const Triple &TT, StringRef CPU, StringRef FS,
                    const TargetMachine &TM);

  void ParseSubtargetFeatures(StringRef CPU, StringRef TuneCPU, StringRef FS);

  bool hasMul() const { return HasMul; }
  bool hasDiv() const { return HasDiv; }
  bool hasPointerModes() const { return HasPointerModes; }
  bool hasSubword() const { return HasSubword; }
  bool hasShadowBank() const { return HasShadowBank; }
  bool hasLongBranches() const { return HasLongBranches; }
  bool hasImmBextr() const { return HasImmBextr; }
  bool hasWaitHalt() const { return HasWaitHalt; }
  bool hasMboxReceive() const { return HasMboxReceive; }
  bool hasLoadOverlap() const { return HasLoadOverlap; }
  bool hasWideFetch() const { return HasWideFetch; }

  const ParticleRegisterInfo *getRegisterInfo() const override {
    return &RegInfo;
  }
  const ParticleInstrInfo *getInstrInfo() const override { return &InstrInfo; }
  const ParticleFrameLowering *getFrameLowering() const override {
    return &FrameLowering;
  }
  const ParticleTargetLowering *getTargetLowering() const override {
    return &TLInfo;
  }
  const SelectionDAGTargetInfo *getSelectionDAGInfo() const override {
    return &TSInfo;
  }
};

} // namespace llvm

#endif // LLVM_LIB_TARGET_PARTICLE_PARTICLESUBTARGET_H
