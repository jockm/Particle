# C cross-compiler toolchain targets (Documentation/Archived/road_to_cross_compiling.md).
# Included from the Makefile by one -include line, so this worktree stays
# isolated from ongoing particleman work.

CROSS_BUILD_DIR  := $(BUILD_DIR)/cross
CROSS_TRIPLE     := riscv32-unknown-none-elf
CROSS_MIN_LLVM   := 15
CROSS_CLANG      ?= $(or $(CLANG),clang)
CROSS_TESTS      := ret42:42 arith:0 control:0 mem:0 structs:0
CROSS_OPTS       := -O0 -O2

LLPBUILD_DIR     := apps/tools/llpbuild
LLPBUILD_BIN     := $(TOOL_BIN_DIR)/llpbuild$(EXEEXT)
LLPBUILD_SRCS    := $(filter-out %/._%,$(wildcard $(LLPBUILD_DIR)/*.act))

LL2PASM_DIR      := apps/tools/ll2pasm
LL2PASM_BIN      := $(TOOL_BIN_DIR)/ll2pasm$(EXEEXT)
LL2PASM_SRCS     := $(filter-out %/._%,$(wildcard $(LL2PASM_DIR)/*.act))

.PHONY: cross-help llpbuild ll2pasm cross-tools test-cross test-cross-pm test-cross-libc test-cross-i64 test-cross-f32 test-cross-printf test-cross-pic test-cross-lib test-cross-heap test-cross-basic

cross-help:
	@echo "Cross-compiler targets (make/cross.mk):"
	@echo "  make llpbuild          - Build the C cross-compile driver ($(LLPBUILD_BIN)) with llbuild"
	@echo "  make ll2pasm           - Build the LLVM IR to pasm backend ($(LL2PASM_BIN)) with llbuild"
	@echo "  make cross-tools       - Build llpbuild and ll2pasm"
	@echo "  make test-cross        - Compile and run Phase 1 bare-metal C tests in psim (-O0, -O2)"
	@echo "  make test-cross-pm     - Build and run Phase 2 ParticleMan C program (.prg) in worker_stub"
	@echo "  make test-cross-libc   - Test Phase 3 minimal libc (string/stdlib/CRC32) in psim"
	@echo "  make test-cross-i64    - Test Phase 3 i64 arithmetic/comparisons/shifts/div/mod in psim"
	@echo "  make test-cross-f32    - Test Phase 4 f32 soft and hard float in psim"
	@echo "  make test-cross-printf - Test ParticleMan stdio formatting (pm_vfmt/pm_print_fmt) in worker_stub"
	@echo "  make test-cross-pic    - Test Phase 6 PIC module linked and run at 0x2000 and 0x7A40"
	@echo "  make test-cross-lib    - Test Phase 6 PIC library/driver dispatch tables at 0x2000 and 0x7A40"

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
	for opt in $(CROSS_OPTS); do \
		tag=$$(echo "$$opt" | tr -d '-'); \
		for entry in $(CROSS_TESTS); do \
			name=$${entry%%:*}; want=$${entry##*:}; \
			src="tests/cross/$$name.c"; \
			ll="$(CROSS_BUILD_DIR)/$${name}_$${tag}.ll"; \
			asm="$(CROSS_BUILD_DIR)/$${name}_$${tag}.asm"; \
			bin="$(CROSS_BUILD_DIR)/$${name}_$${tag}.bin"; \
			$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding $$opt -S -emit-llvm "$$src" -o "$$ll" || { echo "[FAIL] clang $$name $$opt"; failed=1; continue; }; \
			$(LL2PASM_BIN) "$$ll" -o "$$asm" --type bare || { echo "[FAIL] ll2pasm $$name $$opt"; failed=1; continue; }; \
			$(PASM_BIN) "$$asm" -I . -o "$$bin" || { echo "[FAIL] pasm $$name $$opt"; failed=1; continue; }; \
			out=$$($(PSIM) "$$bin" --max-cycles 1000000 2>&1); rc=$$?; \
			r1=$$(echo "$$out" | sed -nE 's/.*R1=(0x[0-9a-fA-F]+|-?[0-9]+).*/\1/p' | tail -1); \
			got=$$((r1)); \
			if [ $$rc -eq 0 ] && [ "$$got" -eq "$$want" ]; then \
				echo "  [PASS] $$name $$opt (R1=$$got)"; \
			else \
				echo "  [FAIL] $$name $$opt (rc=$$rc, R1=$$r1, want=$$want)"; \
				echo "$$out" | tail -10; \
				failed=1; \
			fi; \
		done; \
	done; \
	if [ $$failed -ne 0 ]; then exit 1; fi; \
	echo "==> [PASS] All Phase 1 cross-compile tests passed."
	@$(DOT_CLEAN_CMD)

test-cross-pm: llpbuild ll2pasm pasm psim
	@mkdir -p $(CROSS_BUILD_DIR) $(PM_BUILD_DIR)
	@$(LLPBUILD_BIN) -v --type program tests/cross/pm_hello.c -o $(CROSS_BUILD_DIR)/pm_hello.prg
	@$(PASM_BIN) $(PM_STUB_SRC) -I . -o $(PM_STUB_BIN)
	@out=$$($(PSIM) --no-exit-on-reset --load "$(CROSS_BUILD_DIR)/pm_hello.prg@$(PM_PROGRAM_BASE)" $(PM_STUB_BIN) 2>&1); rc=$$?; \
	echo "$$out"; \
	if [ $$rc -ne 0 ]; then \
		echo "[FAIL] pm_hello.prg exited with rc=$$rc"; exit 1; \
	fi
	@echo "==> [PASS] Phase 2 ParticleMan C program built, sealed, and ran in worker_stub."
	@$(DOT_CLEAN_CMD)

test-cross-libc: llpbuild ll2pasm pasm psim
	@mkdir -p $(CROSS_BUILD_DIR)
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -O1 -I lib/c/include -S -emit-llvm tests/cross/libc_test.c -o $(CROSS_BUILD_DIR)/libc_test.ll
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -I lib/c/include -S -emit-llvm lib/c/libc.c -o $(CROSS_BUILD_DIR)/libc.ll
	@cat $(CROSS_BUILD_DIR)/libc_test.ll $(CROSS_BUILD_DIR)/libc.ll > $(CROSS_BUILD_DIR)/libc_combined.ll
	@$(LL2PASM_BIN) $(CROSS_BUILD_DIR)/libc_combined.ll -o $(CROSS_BUILD_DIR)/libc_test.asm --type bare
	@$(PASM_BIN) $(CROSS_BUILD_DIR)/libc_test.asm -I . -o $(CROSS_BUILD_DIR)/libc_test.bin
	@out=$$($(PSIM) $(CROSS_BUILD_DIR)/libc_test.bin --max-cycles 2000000 2>&1); rc=$$?; \
	r1=$$(echo "$$out" | sed -nE 's/.*R1=(0x[0-9a-fA-F]+|-?[0-9]+).*/\1/p' | tail -1); \
	got=$$((r1)); \
	if [ $$rc -eq 0 ] && [ "$$got" -eq 0 ]; then \
		echo "  [PASS] libc_test (R1=0, CRC32=0xCBF43926 OK)"; \
	else \
		echo "  [FAIL] libc_test (rc=$$rc, R1=$$r1)"; echo "$$out" | tail -10; exit 1; \
	fi
	@echo "==> [PASS] Phase 3 minimal libc test passed."
	@$(DOT_CLEAN_CMD)

test-cross-i64: ll2pasm pasm psim
	@mkdir -p $(CROSS_BUILD_DIR)
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -O0 -S -emit-llvm tests/cross/i64_test.c -o $(CROSS_BUILD_DIR)/i64_test.ll
	@$(LL2PASM_BIN) $(CROSS_BUILD_DIR)/i64_test.ll -o $(CROSS_BUILD_DIR)/i64_test.asm --type bare
	@$(PASM_BIN) $(CROSS_BUILD_DIR)/i64_test.asm -I . -o $(CROSS_BUILD_DIR)/i64_test.bin
	@out=$$($(PSIM) $(CROSS_BUILD_DIR)/i64_test.bin --max-cycles 1000000 2>&1); rc=$$?; \
	r1=$$(echo "$$out" | sed -nE 's/.*R1=(0x[0-9a-fA-F]+|-?[0-9]+).*/\1/p' | tail -1); \
	got=$$((r1)); \
	if [ $$rc -eq 0 ] && [ "$$got" -eq 0 ]; then \
		echo "  [PASS] i64_test (R1=0)"; \
	else \
		echo "  [FAIL] i64_test (rc=$$rc, R1=$$r1)"; echo "$$out" | tail -10; exit 1; \
	fi
	@echo "==> [PASS] Phase 3 i64 test passed."
	@$(DOT_CLEAN_CMD)

test-cross-f32: ll2pasm pasm psim
	@mkdir -p $(CROSS_BUILD_DIR)
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -O0 -S -emit-llvm tests/cross/f32_test.c -o $(CROSS_BUILD_DIR)/f32_test.ll
	@for mode in soft hard; do \
		asm="$(CROSS_BUILD_DIR)/f32_$${mode}.asm"; \
		bin="$(CROSS_BUILD_DIR)/f32_$${mode}.bin"; \
		pflags=""; \
		if [ "$$mode" = "hard" ]; then pflags="--fpu32"; fi; \
		$(LL2PASM_BIN) $(CROSS_BUILD_DIR)/f32_test.ll -o "$$asm" --type bare --float $$mode || exit 1; \
		$(PASM_BIN) "$$asm" -I . -I lib -o "$$bin" || exit 1; \
		out=$$($(PSIM) $$pflags "$$bin" --max-cycles 1000000 2>&1); rc=$$?; \
		r1=$$(echo "$$out" | sed -nE 's/.*R1=(0x[0-9a-fA-F]+|-?[0-9]+).*/\1/p' | tail -1); \
		got=$$((r1)); \
		if [ $$rc -eq 0 ] && [ "$$got" -eq 0 ]; then \
			echo "  [PASS] f32_test --float $$mode (R1=0)"; \
		else \
			echo "  [FAIL] f32_test --float $$mode (rc=$$rc, R1=$$r1)"; echo "$$out" | tail -10; exit 1; \
		fi; \
	done
	@echo "==> [PASS] Phase 4 f32 tests (soft and hard) passed."
	@$(DOT_CLEAN_CMD)

test-cross-printf: ll2pasm pasm psim
	@mkdir -p $(CROSS_BUILD_DIR) $(PM_BUILD_DIR)
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -O1 -I lib/c -I lib/c/include -S -emit-llvm tests/cross/printf_test.c -o $(CROSS_BUILD_DIR)/printf_test.ll
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -I lib/c -I lib/c/include -S -emit-llvm lib/c/stdio_pm.c -o $(CROSS_BUILD_DIR)/stdio_pm.ll
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -I lib/c -I lib/c/include -S -emit-llvm lib/c/libc.c -o $(CROSS_BUILD_DIR)/libc_pm.ll
	@sed 's/@\.str/@.pt_str/g' $(CROSS_BUILD_DIR)/printf_test.ll > $(CROSS_BUILD_DIR)/printf_combined.ll
	@sed 's/@\.str/@.sp_str/g' $(CROSS_BUILD_DIR)/stdio_pm.ll >> $(CROSS_BUILD_DIR)/printf_combined.ll
	@sed 's/@\.str/@.lc_str/g' $(CROSS_BUILD_DIR)/libc_pm.ll >> $(CROSS_BUILD_DIR)/printf_combined.ll
	@$(LL2PASM_BIN) $(CROSS_BUILD_DIR)/printf_combined.ll -o $(CROSS_BUILD_DIR)/printf_test.asm --type program
	@$(PASM_BIN) $(CROSS_BUILD_DIR)/printf_test.asm -I . -o $(CROSS_BUILD_DIR)/printf_test.raw.bin
	@"$(PYTHON)" $(PM_IMAGE) extract $(CROSS_BUILD_DIR)/printf_test.raw.bin --base $(PM_PROGRAM_BASE) -o $(CROSS_BUILD_DIR)/printf_test.prg
	@"$(PYTHON)" $(PM_IMAGE) seal $(CROSS_BUILD_DIR)/printf_test.prg
	@"$(PYTHON)" $(PM_IMAGE) check $(CROSS_BUILD_DIR)/printf_test.prg
	@$(PASM_BIN) $(PM_STUB_SRC) -I . -o $(PM_STUB_BIN)
	@out=$$($(PSIM) --no-exit-on-reset --load "$(CROSS_BUILD_DIR)/printf_test.prg@$(PM_PROGRAM_BASE)" $(PM_STUB_BIN) 2>&1); rc=$$?; \
	if [ $$rc -ne 0 ] || ! echo "$$out" | grep -q "exit 0x00000000"; then \
		echo "  [FAIL] printf_test (rc=$$rc)"; echo "$$out" | tail -10; exit 1; \
	fi
	@echo "==> [PASS] ParticleMan stdio formatting test passed (exit 0)."
	@$(DOT_CLEAN_CMD)

test-cross-pic: ll2pasm pasm psim
	@mkdir -p $(CROSS_BUILD_DIR)
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -O0 -S -emit-llvm tests/cross/mod_test.c -o $(CROSS_BUILD_DIR)/mod_test.ll
	@$(LL2PASM_BIN) $(CROSS_BUILD_DIR)/mod_test.ll -o $(CROSS_BUILD_DIR)/mod_test.asm --type module
	@$(PASM_BIN) $(CROSS_BUILD_DIR)/mod_test.asm -I . -D PM_MOD_BASE=$(PM_PROGRAM_BASE) -o $(CROSS_BUILD_DIR)/mod_test.a.bin
	@$(PASM_BIN) $(CROSS_BUILD_DIR)/mod_test.asm -I . -D PM_MOD_BASE=$(PM_MODULE_BASE_B) -o $(CROSS_BUILD_DIR)/mod_test.b.bin
	@"$(PYTHON)" $(PM_IMAGE) link $(CROSS_BUILD_DIR)/mod_test.a.bin $(CROSS_BUILD_DIR)/mod_test.b.bin --bases $(PM_PROGRAM_BASE) $(PM_MODULE_BASE_B) -o $(CROSS_BUILD_DIR)/mod_test.mod
	@"$(PYTHON)" $(PM_IMAGE) check $(CROSS_BUILD_DIR)/mod_test.mod
	@for addr in $(PM_MODULE_AT); do \
		placed="$(CROSS_BUILD_DIR)/mod_test_$$addr.bin"; \
		host="$(CROSS_BUILD_DIR)/mod_host_$$addr.bin"; \
		$(PYTHON) $(PM_IMAGE) place $(CROSS_BUILD_DIR)/mod_test.mod --at $$addr -o "$$placed" || exit 1; \
		$(PASM_BIN) $(PM_HOST_SRC) -I . -D PmModuleAt=$$addr -o "$$host" || exit 1; \
		out=$$($(PSIM) --load "$$placed@$$addr" "$$host" --max-cycles 100000 2>&1); rc=$$?; \
		r1=$$(echo "$$out" | sed -nE 's/.*R1=(0x[0-9a-fA-F]+|-?[0-9]+).*/\1/p' | tail -1); \
		got=$$((r1)); \
		if [ $$rc -eq 0 ] && [ "$$got" -eq 42 ]; then \
			echo "  [PASS] mod_test @ $$addr (R1=$$got)"; \
		else \
			echo "  [FAIL] mod_test @ $$addr (rc=$$rc, R1=$$r1)"; echo "$$out" | tail -10; exit 1; \
		fi; \
	done
	@echo "==> [PASS] Phase 6 PIC module test passed at both addresses."
	@$(DOT_CLEAN_CMD)

test-cross-lib: ll2pasm pasm psim
	@mkdir -p $(CROSS_BUILD_DIR)
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -O0 -S -emit-llvm tests/cross/lib_test.c -o $(CROSS_BUILD_DIR)/lib_test.ll
	@for kind in library driver; do \
		asm="$(CROSS_BUILD_DIR)/lib_test_$${kind}.asm"; \
		ba="$(CROSS_BUILD_DIR)/lib_test_$${kind}.a.bin"; \
		bb="$(CROSS_BUILD_DIR)/lib_test_$${kind}.b.bin"; \
		mod="$(CROSS_BUILD_DIR)/lib_test_$${kind}.mod"; \
		$(LL2PASM_BIN) $(CROSS_BUILD_DIR)/lib_test.ll -o "$$asm" --type $$kind || exit 1; \
		$(PASM_BIN) "$$asm" -I . -D PM_MOD_BASE=$(PM_PROGRAM_BASE) -o "$$ba" || exit 1; \
		$(PASM_BIN) "$$asm" -I . -D PM_MOD_BASE=$(PM_MODULE_BASE_B) -o "$$bb" || exit 1; \
		$(PYTHON) $(PM_IMAGE) link "$$ba" "$$bb" --bases $(PM_PROGRAM_BASE) $(PM_MODULE_BASE_B) -o "$$mod" || exit 1; \
		$(PYTHON) $(PM_IMAGE) check "$$mod" || exit 1; \
	done
	@for addr in $(PM_MODULE_AT); do \
		placed="$(CROSS_BUILD_DIR)/lib_test_$$addr.bin"; \
		host="$(CROSS_BUILD_DIR)/lib_host_$$addr.bin"; \
		$(PYTHON) $(PM_IMAGE) place $(CROSS_BUILD_DIR)/lib_test_library.mod --at $$addr -o "$$placed" || exit 1; \
		$(PASM_BIN) tests/cross/lib_host.asm -I . -D PmLibraryAt=$$addr -o "$$host" || exit 1; \
		out=$$($(PSIM) --load "$$placed@$$addr" "$$host" --max-cycles 100000 2>&1); rc=$$?; \
		r1=$$(echo "$$out" | sed -nE 's/.*R1=(0x[0-9a-fA-F]+|-?[0-9]+).*/\1/p' | tail -1); \
		got=$$((r1)); \
		if [ $$rc -eq 0 ] && [ "$$got" -eq 24589 ]; then \
			echo "  [PASS] lib_test @ $$addr (R1=0x600D)"; \
		else \
			echo "  [FAIL] lib_test @ $$addr (rc=$$rc, R1=$$r1)"; echo "$$out" | tail -10; exit 1; \
		fi; \
	done
	@echo "==> [PASS] Phase 6 PIC library/driver dispatch table test passed."
	@$(DOT_CLEAN_CMD)

test-cross-heap: ll2pasm pasm psim
	@mkdir -p $(CROSS_BUILD_DIR)
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -O1 -I lib/c/include -S -emit-llvm tests/cross/heap_table_test.c -o $(CROSS_BUILD_DIR)/heap_table_test.ll
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -I lib/c/include -S -emit-llvm lib/c/libc.c -o $(CROSS_BUILD_DIR)/libc_heap.ll
	@sed 's/@\.str/@.ht_str/g' $(CROSS_BUILD_DIR)/heap_table_test.ll > $(CROSS_BUILD_DIR)/heap_combined.ll
	@sed 's/@\.str/@.lh_str/g' $(CROSS_BUILD_DIR)/libc_heap.ll >> $(CROSS_BUILD_DIR)/heap_combined.ll
	@$(LL2PASM_BIN) $(CROSS_BUILD_DIR)/heap_combined.ll -o $(CROSS_BUILD_DIR)/heap_table_test.asm --type bare
	@$(PASM_BIN) $(CROSS_BUILD_DIR)/heap_table_test.asm -I . -o $(CROSS_BUILD_DIR)/heap_table_test.bin
	@out=$$($(PSIM) $(CROSS_BUILD_DIR)/heap_table_test.bin --max-cycles 2000000 2>&1); rc=$$?; \
	r1=$$(echo "$$out" | sed -nE 's/.*R1=(0x[0-9a-fA-F]+|-?[0-9]+).*/\1/p' | tail -1); \
	got=$$((r1)); \
	if [ $$rc -eq 0 ] && [ "$$got" -eq 0 ]; then \
		echo "  [PASS] heap_table_test (R1=0)"; \
	else \
		echo "  [FAIL] heap_table_test (rc=$$rc, R1=$$r1)"; echo "$$out" | tail -10; exit 1; \
	fi
	@echo "==> [PASS] Heap free-list, ctype.h, and global ptr table test passed."
	@$(DOT_CLEAN_CMD)

test-cross-basic: ll2pasm pasm psim
	@mkdir -p $(CROSS_BUILD_DIR) $(PM_BUILD_DIR)
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fsigned-char -fno-builtin -O1 -DMB_DISABLE_LOAD_FILE -Dmb_mem_tag_t="unsigned int" -I third_party/my_basic/core -I lib/c -I lib/c/include -S -emit-llvm third_party/my_basic/core/my_basic.c -o $(CROSS_BUILD_DIR)/my_basic.ll
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fsigned-char -O1 -Dmb_mem_tag_t="unsigned int" -I third_party/my_basic/core -I lib/c -I lib/c/include -S -emit-llvm apps/particleman/prog/basic/main.c -o $(CROSS_BUILD_DIR)/basic_main.ll
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -DPARTICLE_PM_HEAP -I lib/c -I lib/c/include -S -emit-llvm lib/c/libc.c -o $(CROSS_BUILD_DIR)/basic_libc.ll
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -I lib/c -I lib/c/include -S -emit-llvm lib/c/libm_f32.c -o $(CROSS_BUILD_DIR)/basic_libm.ll
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -I lib/c -I lib/c/include -S -emit-llvm lib/c/stdio_pm.c -o $(CROSS_BUILD_DIR)/basic_stdio.ll
	@sed 's/@\.str/@.bm_str/g; s/@__const\./@.bm_c_/g' $(CROSS_BUILD_DIR)/basic_main.ll > $(CROSS_BUILD_DIR)/basic_combined.ll
	@sed -e 's/@\.str/@.mb_str/g; s/@__const\./@.mb_c_/g' -e '/load /s/, align [24]/, align 1/g' -e '/store /s/, align [24]/, align 1/g' $(CROSS_BUILD_DIR)/my_basic.ll >> $(CROSS_BUILD_DIR)/basic_combined.ll
	@sed 's/@\.str/@.bl_str/g; s/@__const\./@.bl_c_/g' $(CROSS_BUILD_DIR)/basic_libc.ll >> $(CROSS_BUILD_DIR)/basic_combined.ll
	@sed 's/@\.str/@.bf_str/g; s/@__const\./@.bf_c_/g' $(CROSS_BUILD_DIR)/basic_libm.ll >> $(CROSS_BUILD_DIR)/basic_combined.ll
	@sed 's/@\.str/@.bs_str/g; s/@__const\./@.bs_c_/g' $(CROSS_BUILD_DIR)/basic_stdio.ll >> $(CROSS_BUILD_DIR)/basic_combined.ll
	@$(LL2PASM_BIN) $(CROSS_BUILD_DIR)/basic_combined.ll -o $(CROSS_BUILD_DIR)/basic.asm --type program
	@$(PASM_BIN) $(CROSS_BUILD_DIR)/basic.asm -I . -I lib -o $(CROSS_BUILD_DIR)/basic.raw.bin
	@"$(PYTHON)" $(PM_IMAGE) extract $(CROSS_BUILD_DIR)/basic.raw.bin --base $(PM_PROGRAM_BASE) -o $(CROSS_BUILD_DIR)/basic.prg
	@"$(PYTHON)" $(PM_IMAGE) seal $(CROSS_BUILD_DIR)/basic.prg
	@"$(PYTHON)" $(PM_IMAGE) check $(CROSS_BUILD_DIR)/basic.prg
	@out=$$($(PSIM) --no-exit-on-reset --mem-size 8388608 --load $(CROSS_BUILD_DIR)/basic.prg@$(PM_PROGRAM_BASE) $(PM_STUB_BIN) --max-cycles 20000000 2>&1); rc=$$?; \
	if [ $$rc -eq 0 ] && echo "$$out" | grep -q "exit 0x00000000"; then \
		echo "  [PASS] basic.prg ran SUM=55 program (exit 0x00000000)"; \
	else \
		echo "  [FAIL] basic.prg run (rc=$$rc)"; echo "$$out" | tail -10; exit 1; \
	fi
	@echo "==> [PASS] MY-BASIC (basic.prg) compiled, ran SUM=55, and passed!"
	@$(DOT_CLEAN_CMD)

test-cross-f64: ll2pasm pasm psim
	@mkdir -p $(CROSS_BUILD_DIR)
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -S -emit-llvm tests/cross/f64_test.c -o $(CROSS_BUILD_DIR)/f64_test.ll
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -S -emit-llvm lib/c/f64_soft.c -o $(CROSS_BUILD_DIR)/f64_soft.ll
	@cat $(CROSS_BUILD_DIR)/f64_test.ll $(CROSS_BUILD_DIR)/f64_soft.ll > $(CROSS_BUILD_DIR)/f64_combined.ll
	@$(LL2PASM_BIN) $(CROSS_BUILD_DIR)/f64_combined.ll -o $(CROSS_BUILD_DIR)/f64_test.asm --type bare --f64
	@$(PASM_BIN) $(CROSS_BUILD_DIR)/f64_test.asm -I . -o $(CROSS_BUILD_DIR)/f64_test.bin
	@out=$$($(PSIM) $(CROSS_BUILD_DIR)/f64_test.bin --max-cycles 2000000 2>&1); rc=$$?; \
	r1=$$(echo "$$out" | sed -nE 's/.*R1=(0x[0-9a-fA-F]+|-?[0-9]+).*/\1/p' | tail -1); \
	got=$$((r1)); \
	if [ $$rc -eq 0 ] && [ "$$got" -eq 0 ]; then \
		echo "  [PASS] f64_test (R1=0)"; \
	else \
		echo "  [FAIL] f64_test (rc=$$rc, R1=$$r1)"; echo "$$out" | tail -10; exit 1; \
	fi
	@echo "==> [PASS] IEEE-754 f64 soft-float test passed."
	@$(DOT_CLEAN_CMD)

AWK_GEN_DIR := $(CROSS_BUILD_DIR)/awk_gen
AWK_SRCS    := third_party/awk/b.c third_party/awk/lex.c third_party/awk/lib.c \
               third_party/awk/math.c third_party/awk/parse.c third_party/awk/run.c \
               third_party/awk/tran.c

test-cross-awk: ll2pasm pasm psim
	@mkdir -p $(AWK_GEN_DIR) $(PM_BUILD_DIR)
	@bison -d -o $(AWK_GEN_DIR)/awkgram.tab.c third_party/awk/awkgram.y 2>/dev/null
	@cc -O2 -I $(AWK_GEN_DIR) third_party/awk/maketab.c -o $(AWK_GEN_DIR)/maketab
	@$(AWK_GEN_DIR)/maketab $(AWK_GEN_DIR)/awkgram.tab.h > $(AWK_GEN_DIR)/proctab.c
	@for f in $(AWK_GEN_DIR)/awkgram.tab.c $(AWK_GEN_DIR)/proctab.c $(AWK_SRCS); do \
		b=$$(basename "$$f" .c); \
		$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -I $(AWK_GEN_DIR) -I third_party/awk -I lib/c -I lib/c/include -S -emit-llvm "$$f" -o "$(AWK_GEN_DIR)/$${b}.ll" || exit 1; \
	done
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -Dmain=awk_main -I $(AWK_GEN_DIR) -I third_party/awk -I lib/c -I lib/c/include -S -emit-llvm third_party/awk/main.c -o $(AWK_GEN_DIR)/awk_main.ll
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -I lib/c -I lib/c/include -S -emit-llvm apps/particleman/prog/awk/main.c -o $(AWK_GEN_DIR)/wrap_main.ll
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -DPARTICLE_PM_HEAP -I lib/c -I lib/c/include -S -emit-llvm lib/c/libc.c -o $(AWK_GEN_DIR)/rt_libc.ll
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -I lib/c -I lib/c/include -S -emit-llvm lib/c/libc_awk.c -o $(AWK_GEN_DIR)/rt_libc_awk.ll
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -I lib/c -I lib/c/include -S -emit-llvm lib/c/f64_soft.c -o $(AWK_GEN_DIR)/rt_f64.ll
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -I lib/c -I lib/c/include -S -emit-llvm lib/c/libm_f32.c -o $(AWK_GEN_DIR)/rt_libm.ll
	@$(CROSS_CLANG) --target=$(CROSS_TRIPLE) -ffreestanding -fno-builtin -O1 -I lib/c -I lib/c/include -S -emit-llvm lib/c/stdio_pm.c -o $(AWK_GEN_DIR)/rt_stdio.ll
	@rm -f $(AWK_GEN_DIR)/main.ll
	@"$(PYTHON)" -c 'import glob; out = []; [out.append(open(p).read().replace("@.str", f"@.ak{i}_str").replace("@__const.", f"@.ak{i}_c_")) for i, p in enumerate(sorted(glob.glob("$(AWK_GEN_DIR)/*.ll")))]; open("$(CROSS_BUILD_DIR)/awk_combined.ll", "w").write("\n".join(out))'
	@$(LL2PASM_BIN) $(CROSS_BUILD_DIR)/awk_combined.ll -o $(CROSS_BUILD_DIR)/awk.asm --type program --f64
	@$(PASM_BIN) $(CROSS_BUILD_DIR)/awk.asm -I . -I lib -o $(CROSS_BUILD_DIR)/awk.raw.bin
	@"$(PYTHON)" $(PM_IMAGE) extract $(CROSS_BUILD_DIR)/awk.raw.bin --base $(PM_PROGRAM_BASE) -o $(CROSS_BUILD_DIR)/awk.prg
	@"$(PYTHON)" $(PM_IMAGE) seal $(CROSS_BUILD_DIR)/awk.prg
	@"$(PYTHON)" $(PM_IMAGE) check $(CROSS_BUILD_DIR)/awk.prg
	@out=$$($(PSIM) --no-exit-on-reset --mem-size 8388608 --load $(CROSS_BUILD_DIR)/awk.prg@$(PM_PROGRAM_BASE) $(PM_STUB_BIN) --max-cycles 20000000 2>&1); rc=$$?; \
	if [ $$rc -eq 0 ] && echo "$$out" | grep -q "exit 0x00000037"; then \
		echo "  [PASS] awk.prg ran SUM=55 script (exit 0x00000037 = 55)"; \
	else \
		echo "  [FAIL] awk.prg run (rc=$$rc)"; echo "$$out" | tail -10; exit 1; \
	fi
	@echo "==> [PASS] onetrueawk (awk.prg) compiled with --f64, ran SUM=55, and passed!"
	@$(DOT_CLEAN_CMD)
