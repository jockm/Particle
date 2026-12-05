# ParticleMan's make targets (the ParticleMan line: Documentation/working_rules.md).
# Included from the Makefile by one line, so this line of work never edits the
# Makefile's own targets.

PM_ABI_DIR   := firmware/particleman/abi
PM_ABI_GEN   := $(PM_ABI_DIR)/gen_abi.py
PM_TEST_DIR  := apps/particleman/tests
PM_BUILD_DIR := $(BUILD_DIR)/particleman

.PHONY: particleman-help particleman-abi test-particleman-abi test-particleman

particleman-help:
	@echo "ParticleMan targets (make/particleman.mk):"
	@echo "  make particleman-abi        - Regenerate the ABI constants from $(PM_ABI_DIR)/particleman_abi.json"
	@echo "  make test-particleman-abi   - Check the ABI constants: generator tests, files current, Action and pasm values"
	@echo "  make test-particleman       - Run every ParticleMan test"

# Rewrites lib/particleman/abi/abi.act and abi.inc, the two self-checks in
# apps/particleman/tests, and Documentation/ParticleMan/abi_constants.md.
particleman-abi:
	@$(PYTHON) $(PM_ABI_GEN)

test-particleman-abi: $(PSIM) $(PASM_BIN) $(ACTION_BIN)
	@echo "==> ParticleMan ABI: generator tests..."
	@$(PYTHON) $(PM_ABI_DIR)/test_gen_abi.py
	@echo "==> ParticleMan ABI: generated files are current..."
	@$(PYTHON) $(PM_ABI_GEN) --check
	@mkdir -p $(PM_BUILD_DIR)
	@echo "==> ParticleMan ABI: the pasm include has every value..."
	@$(PBUILD) $(PM_TEST_DIR)/abi_check.asm -o $(PM_BUILD_DIR)/abi_check_asm.bin
	@$(PSIM) $(PM_BUILD_DIR)/abi_check_asm.bin || { echo "[FAIL] abi.inc has a wrong value (see the TRAP 15's address in $(PM_BUILD_DIR)/abi_check_asm.lst)"; exit 1; }
	@echo "==> ParticleMan ABI: the Action package has every value..."
	@$(PBUILD) $(PM_TEST_DIR)/abi_check.act -o $(PM_BUILD_DIR)/abi_check_act.bin
	@$(PSIM) $(PM_BUILD_DIR)/abi_check_act.bin || { echo "[FAIL] abi_check_act.bin failed in psim"; exit 1; }
	@echo "[PASS] ParticleMan ABI"
	@$(DOT_CLEAN_CMD)

test-particleman: test-particleman-abi
