# ParticleMan's make targets (the ParticleMan line: Documentation/working_rules.md).
# Included from the Makefile by one line, so this line of work never edits the
# Makefile's own targets.

PM_ABI_DIR   := firmware/particleman/abi
PM_ABI_GEN   := $(PM_ABI_DIR)/gen_abi.py
PM_TEST_DIR  := apps/particleman/tests
PM_BUILD_DIR := $(BUILD_DIR)/particleman
PM_IMAGE     := firmware/particleman/image/pm_image.py
PM_STUB_SRC  := firmware/particleman/stub/worker_stub.asm
PM_STUB_BIN  := $(PM_BUILD_DIR)/worker_stub.bin
# Where a program loads, read from the generated include (one source for numbers)
PM_PROGRAM_BASE = $(shell awk '$$1 == ".define" && $$2 == "PmWorkerProgramBase" { print $$3 }' lib/particleman/abi/abi.inc)
# Where particleman-bench-asm writes the benchmarks' assembly
PM_BENCH_OUT ?= $(PM_BUILD_DIR)/bench_asm

.PHONY: particleman-help particleman-abi test-particleman-abi test-particleman-stub test-particleman particleman-bench-asm

particleman-help:
	@echo "ParticleMan targets (make/particleman.mk):"
	@echo "  make particleman-abi        - Regenerate the ABI constants from $(PM_ABI_DIR)/particleman_abi.json"
	@echo "  make test-particleman-abi   - Check the ABI constants: generator tests, files current, Action and pasm values"
	@echo "  make test-particleman-stub  - Phase 2: the image packer, the worker stub, and programs built with --emit program"
	@echo "  make test-particleman       - Run every ParticleMan test"
	@echo "  make particleman-bench-asm  - Write apps/bench's assembly to PM_BENCH_OUT (default $(PM_BENCH_OUT)),"
	@echo "                                to check the compiler's default output is unchanged (working rules, rule 2)"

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

# Phase 2: each apps/particleman/tests/prog_*.act is built with --emit program,
# sealed and checked by the packer, and run by the worker stub in psim; its
# "// expect:" line is what the stub must print. Then the stub alone must say
# "no program" and fail.
test-particleman-stub: $(PSIM) $(PASM_BIN) $(ACTION_BIN)
	@mkdir -p $(PM_BUILD_DIR)
	@echo "==> ParticleMan: the image packer's tests..."
	@$(PYTHON) firmware/particleman/image/test_pm_image.py
	@echo "==> ParticleMan: the worker stub..."
	@$(PBUILD) $(PM_STUB_SRC) -o $(PM_STUB_BIN)
	@failed=0; \
	for src in $(PM_TEST_DIR)/prog_*.act; do \
		base=$$(basename "$$src" .act); \
		prg="$(PM_BUILD_DIR)/$$base.prg"; \
		want=$$(sed -n 's|^// expect: ||p' "$$src"); \
		echo "----------------------------------------------------------------"; \
		echo "Testing: $$src (expect: $$want)"; \
		$(PBUILD) --emit program "$$src" -o "$$prg" || { echo "[FAIL] build failed for $$src"; failed=1; continue; }; \
		$(PYTHON) $(PM_IMAGE) seal "$$prg" || { echo "[FAIL] $$prg is not a good image"; failed=1; continue; }; \
		$(PYTHON) $(PM_IMAGE) check "$$prg" > /dev/null || { failed=1; continue; }; \
		out=$$($(PSIM) --no-exit-on-reset --load "$$prg@$(PM_PROGRAM_BASE)" $(PM_STUB_BIN)); code=$$?; \
		echo "$$out"; \
		if [ $$code -ne 0 ]; then echo "[FAIL] psim ended with exit $$code"; failed=1; \
		elif ! echo "$$out" | grep -qF "$$want"; then echo "[FAIL] expected '$$want'"; failed=1; fi; \
	done; \
	echo "----------------------------------------------------------------"; \
	echo "Testing: the stub with no program (expect: no program, exit 15)"; \
	out=$$($(PSIM) --no-exit-on-reset $(PM_STUB_BIN)); code=$$?; \
	echo "$$out"; \
	if [ $$code -ne 15 ] || ! echo "$$out" | grep -qF "no program"; then \
		echo "[FAIL] expected 'no program' and exit 15, got exit $$code"; failed=1; fi; \
	if [ $$failed -ne 0 ]; then echo "[FAIL] ParticleMan stub"; exit 1; fi; \
	echo "[PASS] ParticleMan stub"
	@$(DOT_CLEAN_CMD)

test-particleman: test-particleman-abi test-particleman-stub

# The assembly the compiler writes for apps/bench, by default (no --emit): run it
# before and after a compiler change and compare the two folders with diff -r.
particleman-bench-asm: $(ACTION_BIN)
	@mkdir -p $(PM_BENCH_OUT)
	@for f in apps/bench/*.act; do \
		$(ACTION_BIN) "$$f" -o "$(PM_BENCH_OUT)/$$(basename "$$f" .act).asm" || exit 1; \
	done
	@echo "Wrote the assembly of $$(ls apps/bench/*.act | wc -l | tr -d ' ') benchmarks to $(PM_BENCH_OUT)"
