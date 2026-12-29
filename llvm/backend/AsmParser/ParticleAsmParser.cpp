//===-- ParticleAsmParser.cpp - Parse Particle assembly to MCInst ---------===//

#include "MCTargetDesc/ParticleMCTargetDesc.h"
#include "TargetInfo/ParticleTargetInfo.h"
#include "llvm/ADT/STLExtras.h"
#include "llvm/ADT/StringSwitch.h"
#include "llvm/MC/MCContext.h"
#include "llvm/MC/MCExpr.h"
#include "llvm/MC/MCInst.h"
#include "llvm/MC/MCParser/AsmLexer.h"
#include "llvm/MC/MCParser/MCParsedAsmOperand.h"
#include "llvm/MC/MCParser/MCTargetAsmParser.h"
#include "llvm/MC/MCStreamer.h"
#include "llvm/MC/MCSubtargetInfo.h"
#include "llvm/MC/TargetRegistry.h"
#include "llvm/Support/Casting.h"

using namespace llvm;

namespace {

class ParticleOperand : public MCParsedAsmOperand {
  enum KindTy {
    Token,
    Register,
    Immediate,
  } Kind;

  SMLoc StartLoc, EndLoc;

  struct TokOp {
    const char *Data;
    unsigned Length;
  };
  struct RegOp {
    MCRegister RegNum;
  };
  struct ImmOp {
    const MCExpr *Val;
  };

  union {
    TokOp Tok;
    RegOp Reg;
    ImmOp Imm;
  };

public:
  ParticleOperand(KindTy K) : Kind(K) {}

  bool isToken() const override { return Kind == Token; }
  bool isReg() const override { return Kind == Register; }
  bool isImm() const override { return Kind == Immediate; }
  bool isMem() const override { return false; }

  SMLoc getStartLoc() const override { return StartLoc; }
  SMLoc getEndLoc() const override { return EndLoc; }

  StringRef getToken() const {
    assert(Kind == Token);
    return StringRef(Tok.Data, Tok.Length);
  }

  MCRegister getReg() const override {
    assert(Kind == Register);
    return Reg.RegNum;
  }

  const MCExpr *getImm() const {
    assert(Kind == Immediate);
    return Imm.Val;
  }

  bool isConstantImm(int64_t &Val) const {
    if (!isImm())
      return false;
    if (const auto *CE = dyn_cast<MCConstantExpr>(getImm())) {
      Val = CE->getValue();
      return true;
    }
    return false;
  }

  bool isUImm4() const {
    int64_t V;
    return isConstantImm(V) && isUInt<4>(V);
  }
  bool isUImm5() const {
    int64_t V;
    return isConstantImm(V) && isUInt<5>(V);
  }
  bool isUImm8() const {
    int64_t V;
    return isConstantImm(V) && isUInt<8>(V);
  }
  bool isUImm16() const {
    int64_t V;
    return isConstantImm(V) && isUInt<16>(V);
  }
  bool isSImm4() const {
    int64_t V;
    return isConstantImm(V) && isInt<4>(V);
  }
  bool isSImm8() const {
    int64_t V;
    return isConstantImm(V) && isInt<8>(V);
  }
  bool isSImm16() const {
    int64_t V;
    return isConstantImm(V) && isInt<16>(V);
  }
  bool isNImm4() const {
    int64_t V;
    return isConstantImm(V) && V >= -15 && V < 0;
  }
  bool isNImm8() const {
    int64_t V;
    return isConstantImm(V) && V >= -255 && V < 0;
  }
  bool isJTBLSize() const {
    int64_t V;
    if (!isConstantImm(V))
      return false;
    return V == 2 || V == 4 || V == 8 || V == 16;
  }
  bool isBrTarget4() const {
    if (!isImm())
      return false;
    int64_t V;
    return !isConstantImm(V) || isUInt<4>(V);
  }
  bool isBrTarget8() const {
    if (!isImm())
      return false;
    int64_t V;
    return !isConstantImm(V) || isUInt<8>(V);
  }
  bool isBrTarget16() const {
    if (!isImm())
      return false;
    int64_t V;
    return !isConstantImm(V) || isInt<16>(V);
  }
  bool isPCRel16() const {
    if (!isImm())
      return false;
    int64_t V;
    return !isConstantImm(V) || isInt<16>(V);
  }

  void addRegOperands(MCInst &Inst, unsigned N) const {
    assert(N == 1);
    Inst.addOperand(MCOperand::createReg(getReg()));
  }

  void addImmOperands(MCInst &Inst, unsigned N) const {
    assert(N == 1);
    if (const auto *CE = dyn_cast<MCConstantExpr>(getImm())) {
      Inst.addOperand(MCOperand::createImm(CE->getValue()));
      return;
    }
    Inst.addOperand(MCOperand::createExpr(getImm()));
  }

  void addExprOperands(MCInst &Inst, unsigned N) const {
    addImmOperands(Inst, N);
  }

  void print(raw_ostream &OS, const MCAsmInfo &MAI) const override {
    switch (Kind) {
    case Token:
      OS << "Tok(" << getToken() << ")";
      return;
    case Register:
      OS << "Reg(" << getReg() << ")";
      return;
    case Immediate:
      OS << "Imm(";
      MAI.printExpr(OS, *getImm());
      OS << ")";
      return;
    }
  }

  static std::unique_ptr<ParticleOperand> createToken(StringRef Str, SMLoc S) {
    auto Op = std::make_unique<ParticleOperand>(Token);
    Op->Tok.Data = Str.data();
    Op->Tok.Length = Str.size();
    Op->StartLoc = S;
    Op->EndLoc = S;
    return Op;
  }

  static std::unique_ptr<ParticleOperand>
  createReg(MCRegister RegNo, SMLoc S, SMLoc E) {
    auto Op = std::make_unique<ParticleOperand>(Register);
    Op->Reg.RegNum = RegNo;
    Op->StartLoc = S;
    Op->EndLoc = E;
    return Op;
  }

  static std::unique_ptr<ParticleOperand>
  createImm(const MCExpr *Val, SMLoc S, SMLoc E) {
    auto Op = std::make_unique<ParticleOperand>(Immediate);
    Op->Imm.Val = Val;
    Op->StartLoc = S;
    Op->EndLoc = E;
    return Op;
  }
};

class ParticleAsmParser : public MCTargetAsmParser {
  MCAsmParser &Parser;

#define GET_ASSEMBLER_HEADER
#include "ParticleGenAsmMatcher.inc"

  bool parseRegister(MCRegister &Reg, SMLoc &StartLoc, SMLoc &EndLoc) override;
  ParseStatus tryParseRegister(MCRegister &Reg, SMLoc &StartLoc,
                               SMLoc &EndLoc) override;

  bool parseOperand(OperandVector &Operands);
  bool parseMemoryOperand(OperandVector &Operands);

  bool parseInstruction(ParseInstructionInfo &Info, StringRef Name,
                        SMLoc NameLoc, OperandVector &Operands) override;

  bool matchAndEmitInstruction(SMLoc IDLoc, unsigned &Opcode,
                               OperandVector &Operands, MCStreamer &Out,
                               uint64_t &ErrorInfo,
                               bool MatchingInlineAsm) override;

public:
  ParticleAsmParser(const MCSubtargetInfo &STI, MCAsmParser &P,
                    const MCInstrInfo &MII, const MCTargetOptions &Options)
      : MCTargetAsmParser(Options, STI, MII), Parser(P) {
    setAvailableFeatures(ComputeAvailableFeatures(STI.getFeatureBits()));
  }
};

} // end anonymous namespace

#define GET_REGISTER_MATCHER
#define GET_MATCHER_IMPLEMENTATION
#include "ParticleGenAsmMatcher.inc"

bool ParticleAsmParser::parseRegister(MCRegister &Reg, SMLoc &StartLoc,
                                      SMLoc &EndLoc) {
  ParseStatus Res = tryParseRegister(Reg, StartLoc, EndLoc);
  if (Res.isSuccess())
    return false;
  return Error(StartLoc, "invalid register name");
}

ParseStatus ParticleAsmParser::tryParseRegister(MCRegister &Reg,
                                                SMLoc &StartLoc,
                                                SMLoc &EndLoc) {
  const AsmToken &Tok = Parser.getTok();
  StartLoc = Tok.getLoc();
  EndLoc = Tok.getEndLoc();
  if (Tok.isNot(AsmToken::Identifier))
    return ParseStatus::NoMatch;

  StringRef Name = Tok.getIdentifier();
  Reg = MatchRegisterName(Name.lower());
  if (!Reg)
    Reg = MatchRegisterAltName(Name.lower());
  if (!Reg)
    return ParseStatus::NoMatch;

  Parser.Lex();
  return ParseStatus::Success;
}

bool ParticleAsmParser::parseMemoryOperand(OperandVector &Operands) {
  SMLoc S = Parser.getTok().getLoc();
  Operands.push_back(ParticleOperand::createToken("(", S));
  Parser.Lex(); // consume '('

  if (Parser.getTok().is(AsmToken::PlusPlus)) {
    Operands.push_back(ParticleOperand::createToken("++", Parser.getTok().getLoc()));
    Parser.Lex();
  } else if (Parser.getTok().is(AsmToken::MinusMinus)) {
    Operands.push_back(ParticleOperand::createToken("--", Parser.getTok().getLoc()));
    Parser.Lex();
  }

  MCRegister Reg;
  SMLoc RS, RE;
  if (parseRegister(Reg, RS, RE))
    return true;
  Operands.push_back(ParticleOperand::createReg(Reg, RS, RE));

  if (Parser.getTok().is(AsmToken::PlusPlus)) {
    Operands.push_back(ParticleOperand::createToken("++", Parser.getTok().getLoc()));
    Parser.Lex();
  } else if (Parser.getTok().is(AsmToken::MinusMinus)) {
    Operands.push_back(ParticleOperand::createToken("--", Parser.getTok().getLoc()));
    Parser.Lex();
  }

  if (Parser.getTok().isNot(AsmToken::RParen))
    return Error(Parser.getTok().getLoc(), "expected ')'");
  Operands.push_back(ParticleOperand::createToken(")", Parser.getTok().getLoc()));
  Parser.Lex();
  return false;
}

bool ParticleAsmParser::parseOperand(OperandVector &Operands) {
  if (Parser.getTok().is(AsmToken::LParen))
    return parseMemoryOperand(Operands);

  MCRegister Reg;
  SMLoc RS, RE;
  if (tryParseRegister(Reg, RS, RE).isSuccess()) {
    Operands.push_back(ParticleOperand::createReg(Reg, RS, RE));
    return false;
  }

  const MCExpr *Expr = nullptr;
  SMLoc S = Parser.getTok().getLoc();
  if (Parser.parseExpression(Expr))
    return true;
  SMLoc E = Parser.getTok().getLoc();
  Operands.push_back(ParticleOperand::createImm(Expr, S, E));
  return false;
}

bool ParticleAsmParser::parseInstruction(ParseInstructionInfo &Info,
                                         StringRef Name, SMLoc NameLoc,
                                         OperandVector &Operands) {
  Operands.push_back(ParticleOperand::createToken(Name, NameLoc));
  if (Parser.getTok().is(AsmToken::EndOfStatement))
    return false;

  if (parseOperand(Operands))
    return true;

  while (Parser.getTok().is(AsmToken::Comma)) {
    Parser.Lex();
    if (parseOperand(Operands))
      return true;
  }

  if (Parser.getTok().isNot(AsmToken::EndOfStatement))
    return Error(Parser.getTok().getLoc(), "unexpected token in instruction");
  return false;
}

bool ParticleAsmParser::matchAndEmitInstruction(SMLoc IDLoc, unsigned &Opcode,
                                                OperandVector &Operands,
                                                MCStreamer &Out,
                                                uint64_t &ErrorInfo,
                                                bool MatchingInlineAsm) {
  MCInst Inst;
  switch (MatchInstructionImpl(Operands, Inst, ErrorInfo, MatchingInlineAsm)) {
  case Match_Success:
    Inst.setLoc(IDLoc);
    // Normalize JTBL byte-size immediate (2, 4, 8, 16) -> code (0, 1, 2, 3).
    if (Inst.getOpcode() == Particle::JTBL && Inst.getNumOperands() >= 2 &&
        Inst.getOperand(1).isImm()) {
      int64_t Sz = Inst.getOperand(1).getImm();
      if (Sz == 2)
        Inst.getOperand(1).setImm(0);
      else if (Sz == 4)
        Inst.getOperand(1).setImm(1);
      else if (Sz == 8)
        Inst.getOperand(1).setImm(2);
      else if (Sz == 16)
        Inst.getOperand(1).setImm(3);
    }
    Out.emitInstruction(Inst, getSTI());
    return false;
  case Match_MissingFeature:
    return Error(IDLoc, "instruction requires a CPUINFO CAPS0 feature not enabled");
  case Match_MnemonicFail:
    return Error(IDLoc, "unrecognized instruction mnemonic");
  case Match_InvalidOperand: {
    SMLoc ErrorLoc = IDLoc;
    if (ErrorInfo != ~0ULL) {
      if (ErrorInfo >= Operands.size())
        return Error(IDLoc, "too few operands for instruction");
      ErrorLoc = Operands[ErrorInfo]->getStartLoc();
    }
    return Error(ErrorLoc, "invalid operand for instruction");
  }
  default:
    return Error(IDLoc, "failed to match instruction");
  }
}

extern "C" LLVM_EXTERNAL_VISIBILITY void LLVMInitializeParticleAsmParser() {
  RegisterMCAsmParser<ParticleAsmParser> X(getTheParticleTarget());
}
