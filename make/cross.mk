# C cross-compiler toolchain targets (Documentation/road_to_cross_compiling.md).
# Included from the Makefile by one -include line, so this worktree stays
# isolated from ongoing particleman work.

CROSS_BUILD_DIR  := $(BUILD_DIR)/cross
CROSS_TRIPLE     := riscv32-unknown-none-elf
CROSS_MIN_LLVM   := 15

LLPBUILD_DIR     := apps/tools/llpbuild
LLPBUILD_BIN     := $(TOOL_BIN_DIR)/llpbuild$(EXEEXT)
LLPBUILD_SRCS    := $(filter-out %/._%,$(wildcard $(LLPBUILD_DIR)/*.act))

LL2PASM_DIR      := apps/tools/ll2pasm
LL2PASM_BIN      := $(TOOL_BIN_DIR)/ll2pasm$(EXEEXT)
LL2PASM_SRCS     := $(filter-out %/._%,$(wildcard $(LL2PASM_DIR)/*.act))

.PHONY: cross-help llpbuild ll2pasm cross-tools

cross-help:
	@echo "Cross-compiler targets (make/cross.mk):"
	@echo "  make llpbuild    - Build the C cross-compile driver ($(LLPBUILD_BIN)) with llbuild"
	@echo "  make ll2pasm     - Build the LLVM IR to pasm backend ($(LL2PASM_BIN)) with llbuild"
	@echo "  make cross-tools - Build llpbuild and ll2pasm"

llpbuild: $(LLPBUILD_BIN)
	@$(DOT_CLEAN_CMD)

$(LLPBUILD_BIN): $(ACTION_LLVM_BIN) $(LLPBUILD_SRCS) | $(TOOL_BIN_DIR)
	@if [ -z "$(LLPBUILD_SRCS)" ]; then \
		echo "[FAIL] No Action sources found in $(LLPBUILD_DIR)"; exit 1; \
	fi
	@echo "==> Building llpbuild ($(LLPBUILD_BIN))..."
	@$(LLBUILD) $(LLPBUILD_SRCS) -o "$@"

ll2pasm: $(LL2PASM_BIN)
	@$(DOT_CLEAN_CMD)

$(LL2PASM_BIN): $(ACTION_LLVM_BIN) $(LL2PASM_SRCS) | $(TOOL_BIN_DIR)
	@if [ -z "$(LL2PASM_SRCS)" ]; then \
		echo "[FAIL] No Action sources found in $(LL2PASM_DIR)"; exit 1; \
	fi
	@echo "==> Building ll2pasm ($(LL2PASM_BIN))..."
	@$(LLBUILD) $(LL2PASM_SRCS) -o "$@"

cross-tools: llpbuild ll2pasm
