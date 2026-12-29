//===-- ParticleISelDAGToDAG.cpp - A DAG to DAG Inst Selector -------------===//

#include "Particle.h"
#include "ParticleTargetMachine.h"
#include "llvm/CodeGen/SelectionDAGISel.h"

using namespace llvm;

namespace {

class ParticleDAGToDAGISel : public SelectionDAGISel {
public:
  explicit ParticleDAGToDAGISel(ParticleTargetMachine &TM,
                                CodeGenOptLevel OptLevel)
      : SelectionDAGISel(TM, OptLevel) {}

  void Select(SDNode *Node) override;

#include "ParticleGenDAGISel.inc"
};

class ParticleDAGToDAGISelLegacy : public SelectionDAGISelLegacy {
public:
  static char ID;
  explicit ParticleDAGToDAGISelLegacy(ParticleTargetMachine &TM,
                                      CodeGenOptLevel OptLevel)
      : SelectionDAGISelLegacy(
            ID, std::make_unique<ParticleDAGToDAGISel>(TM, OptLevel)) {}
};

} // end anonymous namespace

char ParticleDAGToDAGISelLegacy::ID = 0;

void ParticleDAGToDAGISel::Select(SDNode *Node) {
  if (Node->isMachineOpcode()) {
    Node->setNodeId(-1);
    return;
  }
  SelectCode(Node);
}

FunctionPass *llvm::createParticleISelDag(ParticleTargetMachine &TM,
                                          CodeGenOptLevel OptLevel) {
  return new ParticleDAGToDAGISelLegacy(TM, OptLevel);
}
