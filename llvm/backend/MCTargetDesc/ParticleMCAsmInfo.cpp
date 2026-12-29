//===-- ParticleMCAsmInfo.cpp - Particle asm properties ------------------===//

#include "ParticleMCAsmInfo.h"
#include "llvm/TargetParser/Triple.h"

using namespace llvm;

ParticleMCAsmInfo::ParticleMCAsmInfo(const Triple &TT) {
  CodePointerSize = 4;
  CalleeSaveStackSlotSize = 4;
  IsLittleEndian = true;

  CommentString = ";";
  MinInstAlignment = 2;

  SupportsDebugInformation = true;
  Data16bitsDirective = "\t.half\t";
  Data32bitsDirective = "\t.word\t";
  Data64bitsDirective = nullptr;
  ZeroDirective = "\t.zero\t";
  UsesELFSectionDirectiveForBSS = true;
}
