# C cross-compiler toolchain targets (Documentation/road_to_cross_compiling.md).
# Included from the Makefile by one -include line, so this worktree stays
# isolated from ongoing particleman work.

CROSS_BUILD_DIR  := $(BUILD_DIR)/cross
CROSS_TRIPLE     := riscv32-unknown-none-elf
CROSS_MIN_LLVM   := 15
CROSS_CLANG      ?= $(or $(CLANG),clang)
CROSS_TESTS      := ret42:42 arith:0 control:0 mem:0

LLPBUILD_DIR     := apps/tools/llpbuild
LLPBUILD_BIN     := $(TOOL_BIN_DIR)/llpbuild$(EXEEXT)
LLPBUILD_SRCS    := $(filter-out %/._%,$(wildcard $(LLPBUILD_DIR)/*.act))

LL2PASM_DIR      := apps/tools/ll2pasm
LL2PASM_BIN      := $(TOOL_BIN_DIR)/ll2pasm$(EXEEXT)
LL2PASM_SRCS     := $(filter-out %/._%,$(wildcard $(LL2PASM_DIR)/*.act))

.PHONY: cross-help llpbuild ll2pasm cross-tools test-cross

cross-help:
	@echo "Cross-compiler targets (make/cross.mk):"
	@echo "  make llpbuild    - Build the C cross-compile driver ($(LLPBUILD_BIN)) with llbuild"
	@echo "  make ll2pasm     - Build the LLVM IR to pasm backend ($(LL2PASM_BIN)) with llbuild"
	@echo "  make cross-tools - Build llpbuild and ll2pasm"
	@echo "  make test-cross  - Compile and run Phase 1 C tests in psim"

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

test-cross: ll2pasm pasm psim
	@mkdir -p $(CROSS_BUILD_DIR)
	@failed=0; \
	for entry in $(CROSS_TESTS); do \
		name=$${entry%%:*}; want=$${entry##*:}; \
		src="tests/cross/$$name.c"; \
		ll="$(CROSS_BUILD_DIR)/$$name.ll"; \
		asm="$(CROSS_BUILD_DIR)/$$name.asm"; \
		bin="$(CROSS_BUILD_DIR)/$$name.bin"; \
		$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -O0 -S -emit-llvm "$$src" -o "$$ll" || { echo "[FAIL] clang $$name"; failed=1; continue; }; \
		$(LL2PASM_BIN) "$$ll" -o "$$asm" --type bare || { echo "[FAIL] ll2pasm $$name"; failed=1; continue; }; \
		$(PASM_BIN) "$$asm" -I . -o "$$bin" || { echo "[FAIL] pasm $$name"; failed=1; continue; }; \
		out=$$($(PSIM) "$$bin" --max-cycles 1000000 2>&1); rc=$$?; \
		r1=$$(echo "$$out" | sed -n 's/.*R1[[:space:]]*=[[:space:]]*\(0x[0-9a-fA-F]*\|[0-9-]*\).*/\1/p' | tail -1); \
		got=$$((r1)); \
		if [ $$rc -eq 0 ] && [ "$$got" -eq "$$want" ]; then \
			echo "  [PASS] $$name (R1=$$got)"; \
		else \
			echo "  [FAIL] $$name (rc=$$rc, R1=$$r1, want=$$want)"; \
			echo "$$out" | tail -10; \
			failed=1; \
		fi; \
	done; \
	if [ $$failed -ne 0 ]; then exit 1; fi; \
	echo "==> [PASS] All Phase 1 cross-compile tests passed."
	@$(DOT_CLEAN_CMD)
