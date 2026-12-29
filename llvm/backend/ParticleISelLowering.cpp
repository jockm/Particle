//===-- ParticleISelLowering.cpp - Particle DAG Lowering ------------------===//

#include "ParticleISelLowering.h"
#include "ParticleSubtarget.h"
#include "llvm/CodeGen/CallingConvLower.h"
#include "llvm/CodeGen/MachineFrameInfo.h"
#include "llvm/CodeGen/MachineRegisterInfo.h"
#include "llvm/CodeGen/SelectionDAG.h"

using namespace llvm;

#include "ParticleGenCallingConv.inc"

ParticleTargetLowering::ParticleTargetLowering(const TargetMachine &TM,
                                               const ParticleSubtarget &STI)
    : TargetLowering(TM), STI(STI) {
  addRegisterClass(MVT::i32, &Particle::GPRRegClass);
  computeRegisterProperties(STI.getRegisterInfo());

  setStackPointerRegisterToSaveRestore(Particle::R15);
  setBooleanContents(ZeroOrOneBooleanContent);

  // Operations without native instructions.
  setOperationAction(ISD::BR_CC, MVT::i32, Expand);
  setOperationAction(ISD::SELECT_CC, MVT::i32, Expand);
  setOperationAction(ISD::BR_JT, MVT::Other, Expand);
  setOperationAction(ISD::SIGN_EXTEND_INREG, MVT::i1, Expand);

  if (!STI.hasMul()) {
    setOperationAction(ISD::MUL, MVT::i32, LibCall);
    setOperationAction(ISD::MULHS, MVT::i32, LibCall);
    setOperationAction(ISD::MULHU, MVT::i32, LibCall);
  }
  if (!STI.hasDiv()) {
    setOperationAction(ISD::UDIV, MVT::i32, LibCall);
    setOperationAction(ISD::SDIV, MVT::i32, LibCall);
    setOperationAction(ISD::UREM, MVT::i32, LibCall);
    setOperationAction(ISD::SREM, MVT::i32, LibCall);
  }

  // Custom-lower symbol addresses to ParticleISD::WRAPPER.
  setOperationAction(ISD::GlobalAddress, MVT::i32, Custom);
  setOperationAction(ISD::ExternalSymbol, MVT::i32, Custom);
  setOperationAction(ISD::BlockAddress, MVT::i32, Custom);

  if (STI.hasPointerModes()) {
    for (unsigned i = 0; i < ISD::LAST_INDEXED_MODE; ++i) {
      auto M = static_cast<ISD::MemIndexedMode>(i);
      setIndexedStoreAction(M, MVT::i32, Legal);
      if (STI.hasSubword()) {
        setIndexedStoreAction(M, MVT::i8, Legal);
        setIndexedStoreAction(M, MVT::i16, Legal);
      }
    }
  }
}

const char *ParticleTargetLowering::getTargetNodeName(unsigned Opcode) const {
  switch (static_cast<ParticleISD::NodeType>(Opcode)) {
  case ParticleISD::CALL:
    return "ParticleISD::CALL";
  case ParticleISD::RET_GLUE:
    return "ParticleISD::RET_GLUE";
  case ParticleISD::WRAPPER:
    return "ParticleISD::WRAPPER";
  default:
    return nullptr;
  }
}

SDValue ParticleTargetLowering::LowerOperation(SDValue Op,
                                               SelectionDAG &DAG) const {
  switch (Op.getOpcode()) {
  case ISD::GlobalAddress:
    return lowerGlobalAddress(Op, DAG);
  case ISD::ExternalSymbol:
    return lowerExternalSymbol(Op, DAG);
  case ISD::BlockAddress:
    return lowerBlockAddress(Op, DAG);
  default:
    llvm_unreachable("unhandled Particle custom lowering op");
  }
}

SDValue ParticleTargetLowering::lowerGlobalAddress(SDValue Op,
                                                   SelectionDAG &DAG) const {
  const auto *GA = cast<GlobalAddressSDNode>(Op);
  SDLoc DL(Op);
  EVT PtrVT = Op.getValueType();
  SDValue Target = DAG.getTargetGlobalAddress(GA->getGlobal(), DL, PtrVT,
                                              GA->getOffset());
  return DAG.getNode(ParticleISD::WRAPPER, DL, PtrVT, Target);
}

SDValue ParticleTargetLowering::lowerExternalSymbol(SDValue Op,
                                                    SelectionDAG &DAG) const {
  const auto *ES = cast<ExternalSymbolSDNode>(Op);
  SDLoc DL(Op);
  EVT PtrVT = Op.getValueType();
  SDValue Target = DAG.getTargetExternalSymbol(ES->getSymbol(), PtrVT);
  return DAG.getNode(ParticleISD::WRAPPER, DL, PtrVT, Target);
}

SDValue ParticleTargetLowering::lowerBlockAddress(SDValue Op,
                                                  SelectionDAG &DAG) const {
  const auto *BA = cast<BlockAddressSDNode>(Op);
  SDLoc DL(Op);
  EVT PtrVT = Op.getValueType();
  SDValue Target = DAG.getTargetBlockAddress(BA->getBlockAddress(), PtrVT);
  return DAG.getNode(ParticleISD::WRAPPER, DL, PtrVT, Target);
}

SDValue ParticleTargetLowering::LowerFormalArguments(
    SDValue Chain, CallingConv::ID CallConv, bool isVarArg,
    const SmallVectorImpl<ISD::InputArg> &Ins, const SDLoc &DL,
    SelectionDAG &DAG, SmallVectorImpl<SDValue> &InVals) const {
  MachineFunction &MF = DAG.getMachineFunction();
  MachineFrameInfo &MFI = MF.getFrameInfo();
  MachineRegisterInfo &MRI = MF.getRegInfo();

  SmallVector<CCValAssign, 16> ArgLocs;
  CCState CCInfo(CallConv, isVarArg, MF, ArgLocs, *DAG.getContext());
  CCInfo.AnalyzeFormalArguments(Ins, CC_Particle);

  for (unsigned i = 0, e = ArgLocs.size(); i != e; ++i) {
    CCValAssign &VA = ArgLocs[i];
    if (VA.isRegLoc()) {
      EVT RegVT = VA.getLocVT();
      Register VReg = MRI.createVirtualRegister(&Particle::GPRRegClass);
      MRI.addLiveIn(VA.getLocReg(), VReg);
      InVals.push_back(DAG.getCopyFromReg(Chain, DL, VReg, RegVT));
    } else {
      assert(VA.isMemLoc());
      int FI = MFI.CreateFixedObject(VA.getValVT().getSizeInBits() / 8,
                                     VA.getLocMemOffset(), true);
      SDValue FIN = DAG.getFrameIndex(FI, MVT::i32);
      InVals.push_back(DAG.getLoad(
          VA.getValVT(), DL, Chain, FIN,
          MachinePointerInfo::getFixedStack(MF, FI)));
    }
  }
  return Chain;
}

SDValue ParticleTargetLowering::LowerCall(
    TargetLowering::CallLoweringInfo &CLI,
    SmallVectorImpl<SDValue> &InVals) const {
  SelectionDAG &DAG = CLI.DAG;
  SDLoc &DL = CLI.DL;
  SmallVectorImpl<ISD::OutputArg> &Outs = CLI.Outs;
  SmallVectorImpl<SDValue> &OutVals = CLI.OutVals;
  SmallVectorImpl<ISD::InputArg> &Ins = CLI.Ins;
  SDValue Chain = CLI.Chain;
  SDValue Callee = CLI.Callee;
  CallingConv::ID CallConv = CLI.CallConv;
  bool IsVarArg = CLI.IsVarArg;

  CLI.IsTailCall = false;

  SmallVector<CCValAssign, 16> ArgLocs;
  CCState CCInfo(CallConv, IsVarArg, DAG.getMachineFunction(), ArgLocs,
                 *DAG.getContext());
  CCInfo.AnalyzeCallOperands(Outs, CC_Particle);

  unsigned NumBytes = CCInfo.getStackSize();
  Chain = DAG.getCALLSEQ_START(Chain, NumBytes, 0, DL);

  SmallVector<std::pair<unsigned, SDValue>, 8> RegsToPass;
  SmallVector<SDValue, 8> MemOpChains;
  SDValue StackPtr;

  for (unsigned i = 0, e = ArgLocs.size(); i != e; ++i) {
    CCValAssign &VA = ArgLocs[i];
    SDValue Arg = OutVals[i];
    if (VA.isRegLoc()) {
      RegsToPass.emplace_back(VA.getLocReg(), Arg);
    } else {
      assert(VA.isMemLoc());
      if (!StackPtr.getNode())
        StackPtr = DAG.getCopyFromReg(Chain, DL, Particle::R15, MVT::i32);
      SDValue PtrOff = DAG.getNode(
          ISD::ADD, DL, MVT::i32, StackPtr,
          DAG.getConstant(VA.getLocMemOffset(), DL, MVT::i32));
      MemOpChains.push_back(DAG.getStore(Chain, DL, Arg, PtrOff,
                                         MachinePointerInfo::getStack(
                                             DAG.getMachineFunction(),
                                             VA.getLocMemOffset())));
    }
  }

  if (!MemOpChains.empty())
    Chain = DAG.getNode(ISD::TokenFactor, DL, MVT::Other, MemOpChains);

  SDValue Glue;
  for (auto &Reg : RegsToPass) {
    Chain = DAG.getCopyToReg(Chain, DL, Reg.first, Reg.second, Glue);
    Glue = Chain.getValue(1);
  }

  if (auto *G = dyn_cast<GlobalAddressSDNode>(Callee))
    Callee = DAG.getTargetGlobalAddress(G->getGlobal(), DL, MVT::i32);
  else if (auto *S = dyn_cast<ExternalSymbolSDNode>(Callee))
    Callee = DAG.getTargetExternalSymbol(S->getSymbol(), MVT::i32);

  SmallVector<SDValue, 8> Ops;
  Ops.push_back(Chain);
  Ops.push_back(Callee);
  for (auto &Reg : RegsToPass)
    Ops.push_back(DAG.getRegister(Reg.first, Reg.second.getValueType()));

  const TargetRegisterInfo *TRI = STI.getRegisterInfo();
  const uint32_t *Mask = TRI->getCallPreservedMask(DAG.getMachineFunction(),
                                                   CallConv);
  Ops.push_back(DAG.getRegisterMask(Mask));
  if (Glue.getNode())
    Ops.push_back(Glue);

  SDVTList NodeTys = DAG.getVTList(MVT::Other, MVT::Glue);
  Chain = DAG.getNode(ParticleISD::CALL, DL, NodeTys, Ops);
  Glue = Chain.getValue(1);

  Chain = DAG.getCALLSEQ_END(Chain, NumBytes, 0, Glue, DL);
  Glue = Chain.getValue(1);

  SmallVector<CCValAssign, 16> RVLocs;
  CCState RVInfo(CallConv, IsVarArg, DAG.getMachineFunction(), RVLocs,
                 *DAG.getContext());
  RVInfo.AnalyzeCallResult(Ins, RetCC_Particle);

  for (unsigned i = 0, e = RVLocs.size(); i != e; ++i) {
    SDValue Val = DAG.getCopyFromReg(Chain, DL, RVLocs[i].getLocReg(),
                                     RVLocs[i].getValVT(), Glue);
    Chain = Val.getValue(1);
    Glue = Val.getValue(2);
    InVals.push_back(Val.getValue(0));
  }
  return Chain;
}

SDValue ParticleTargetLowering::LowerReturn(
    SDValue Chain, CallingConv::ID CallConv, bool isVarArg,
    const SmallVectorImpl<ISD::OutputArg> &Outs,
    const SmallVectorImpl<SDValue> &OutVals, const SDLoc &DL,
    SelectionDAG &DAG) const {
  SmallVector<CCValAssign, 16> RVLocs;
  CCState CCInfo(CallConv, isVarArg, DAG.getMachineFunction(), RVLocs,
                 *DAG.getContext());
  CCInfo.AnalyzeReturn(Outs, RetCC_Particle);

  SDValue Glue;
  SmallVector<SDValue, 4> RetOps(1, Chain);
  for (unsigned i = 0, e = RVLocs.size(); i != e; ++i) {
    CCValAssign &VA = RVLocs[i];
    assert(VA.isRegLoc() && "return value must fit in R1-R4");
    Chain = DAG.getCopyToReg(Chain, DL, VA.getLocReg(), OutVals[i], Glue);
    Glue = Chain.getValue(1);
    RetOps.push_back(DAG.getRegister(VA.getLocReg(), VA.getLocVT()));
  }

  RetOps[0] = Chain;
  if (Glue.getNode())
    RetOps.push_back(Glue);
  return DAG.getNode(ParticleISD::RET_GLUE, DL, MVT::Other, RetOps);
}
