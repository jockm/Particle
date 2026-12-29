#!/usr/bin/env bash
# Run every TableGen backend the Particle backend needs.
# Usage: llvm/tools/check_tablegen.sh [path-to-llvm/include] [llvm-tblgen]
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
BACKEND="$HERE/../backend"
OUT="$BACKEND/gen"

INC="${1:-/opt/homebrew/opt/llvm/include}"
TBLGEN="${2:-/opt/homebrew/opt/llvm/bin/llvm-tblgen}"

if [ ! -x "$TBLGEN" ]; then
  echo "error: llvm-tblgen not found or not executable: $TBLGEN" >&2
  exit 1
fi
if [ ! -d "$INC/llvm/Target" ]; then
  echo "error: llvm/Target headers not found under: $INC" >&2
  exit 1
fi

mkdir -p "$OUT"

run() {
  local flag="$1" out="$2"
  printf '%-28s' "$flag"
  "$TBLGEN" "$flag" -I "$INC" -I "$BACKEND" "$BACKEND/Particle.td" -o "$OUT/$out"
  echo "ok -> llvm/backend/gen/$out"
}

run -gen-register-info      ParticleGenRegisterInfo.inc
run -gen-instr-info         ParticleGenInstrInfo.inc
run -gen-emitter            ParticleGenMCCodeEmitter.inc
run -gen-asm-writer         ParticleGenAsmWriter.inc
run -gen-asm-matcher        ParticleGenAsmMatcher.inc
run -gen-disassembler       ParticleGenDisassemblerTables.inc
run -gen-dag-isel           ParticleGenDAGISel.inc
run -gen-callingconv        ParticleGenCallingConv.inc
run -gen-subtarget          ParticleGenSubtargetInfo.inc
run -gen-pseudo-lowering    ParticleGenMCPseudoLowering.inc
