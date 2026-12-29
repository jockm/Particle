# Particle LLVM backend targets (included from Makefile)

PARTICLE_LLVM_BIN ?=
PLBUILD           := $(PYTHON) ./plbuild

tablegen-check:
	@"$(PYTHON)" llvm/tools/diff_opcodes.py
	@bash llvm/tools/check_tablegen.sh

llvm-particle-tests:
	@if [ -z "$(PARTICLE_LLVM_BIN)" ]; then \
		echo "Skipping llvm-particle-tests: set PARTICLE_LLVM_BIN to your Particle LLVM build/bin dir"; \
		exit 0; \
	fi
	@"$(PARTICLE_LLVM_BIN)/llvm-mc" -triple=particle-none-elf -show-encoding llvm/test/mc/basic.s > /dev/null
	@"$(PARTICLE_LLVM_BIN)/llvm-mc" -triple=particle-none-elf -show-encoding llvm/test/mc/two_word.s > /dev/null
	@"$(PARTICLE_LLVM_BIN)/llc" -mtriple=particle-none-elf llvm/test/codegen/alu.ll -o /dev/null
	@"$(PARTICLE_LLVM_BIN)/llc" -mtriple=particle-none-elf llvm/test/codegen/control_flow.ll -o /dev/null
	@echo "llvm-particle-tests: ok"

test-llvm-bare: $(PSIM)
	@if [ -z "$(PARTICLE_LLVM_BIN)" ]; then \
		echo "Skipping test-llvm-bare: set PARTICLE_LLVM_BIN to your Particle LLVM build/bin dir"; \
		exit 0; \
	fi
	@$(PLBUILD) --toolchain "$(PARTICLE_LLVM_BIN)" --type bare llvm/test/bare/hello_bare.c --sim
	@$(PLBUILD) --toolchain "$(PARTICLE_LLVM_BIN)" --type bare llvm/test/bare/fib_bare.c --sim
	@$(PLBUILD) --toolchain "$(PARTICLE_LLVM_BIN)" --type bare llvm/test/bare/irq_bare.c --sim

test-llvm-particleman:
	@if [ -z "$(PARTICLE_LLVM_BIN)" ]; then \
		echo "Skipping test-llvm-particleman: set PARTICLE_LLVM_BIN to your Particle LLVM build/bin dir"; \
		exit 0; \
	fi
	@$(PLBUILD) --toolchain "$(PARTICLE_LLVM_BIN)" --type program --libc particleman llvm/test/particleman/hello_pm.c
	@$(PLBUILD) --toolchain "$(PARTICLE_LLVM_BIN)" --type program --libc particleman llvm/test/particleman/file_pm.c
	@$(PLBUILD) --toolchain "$(PARTICLE_LLVM_BIN)" --type program --libc particleman llvm/test/particleman/sleep_pm.c

test-llvm-posix:
	@echo "test-llvm-posix: wired in Phase 6"

.PHONY: tablegen-check llvm-particle-tests test-llvm-bare test-llvm-particleman test-llvm-posix
