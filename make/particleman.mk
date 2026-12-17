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
# Module tests: each module is assembled at PM_PROGRAM_BASE and at this second base,
# and the packer finds its relocations from the two; then it runs at each address
# in PM_MODULE_AT, called by the module host
PM_MODULE_BASE_B := 0x3A00
PM_MODULE_AT     := 0x2000 0x7A40
PM_HOST_SRC      := $(PM_TEST_DIR)/module_host.asm
PM_LIB_HOST_SRC  := $(PM_TEST_DIR)/library_host.asm
# Import tests: the calc library (a package) and where it is loaded beside a program
PM_CALC_SRC      := $(PM_TEST_DIR)/calc/calc.act
PM_CALC_AT       := 0x6000
# Where the program's heap starts, past calc (PM-620): preloaded into the stub's
# HeapStart word, as the loader will write it
PM_HEAP_START    := 0x7000
PM_HEAP_START_AT = $(shell awk '$$1 == ".define" && $$2 == "PmStubZpHeapStartOffset" { printf "0x%X", $$3 }' lib/particleman/abi/abi.inc)
# Where particleman-bench-asm writes the benchmarks' assembly
PM_BENCH_OUT ?= $(PM_BUILD_DIR)/bench_asm
# The board (PM-699): its file, hdl/particleman/lib/particleman_board.dart,
# gives the design's top level and constraints; StubOS takes the board's
# constants as defines: where its factory data block may be in the SPI flash
# (PM-697). The board file's factoryBlocks and these must agree (the HDL's
# tests check it).
PM_BOARD     ?= panog2c
PM_BOARD_DEFINES_panog2c := -D PmFlashFactoryA=0x6B0000 -D PmFlashFactoryB=0x6C0000
PM_STUBOS_DEFINES = $(PM_BOARD_DEFINES_$(PM_BOARD))

.PHONY: test-particleman-prog-run test-particleman-factory-mac particleman-files-kernel test-particleman-files test-particleman-console test-particleman-load test-particleman-kill test-particleman-run test-particleman-tasks test-particleman-tree particleman-tasks-programs particleman-shell test-particleman-shell particleman-firmware particleman-boot-tree particleman-sim particleman-help particleman-abi test-particleman-abi test-particleman-stub test-particleman-modules test-particleman-libraries test-particleman-imports test-particleman-drivers test-particleman-psim test-particleman-os test-particleman-stubos test-particleman-boot test-particleman-kernel particleman-thinsrv-root test-particleman particleman-bench-asm particleman-programs test-particleman-programs test-particleman-window particleman-pano test-particleman-hdl test-particleman-hdl-unit

particleman-help:
	@echo "ParticleMan targets (make/particleman.mk):"
	@echo "  make particleman-pano       - ParticleMan on the Pano G2 (phase 10, step 1): core 0 and three workers, the kernel test, through the ISE VM"
	@echo "  make test-particleman-hdl   - The kernel test on ParticleMan's hardware (hdl/particleman), in Verilator (skipped without it)"
	@echo "  make test-particleman-hdl-unit - hdl/particleman's dart tests"
	@echo "  make particleman-abi        - Regenerate the ABI constants from $(PM_ABI_DIR)/particleman_abi.json"
	@echo "  make test-particleman-abi   - Check the ABI constants: generator tests, files current, Action and pasm values"
	@echo "  make test-particleman-stub  - Phase 2: the image packer, the worker stub, and programs built with --type program"
	@echo "  make test-particleman-modules - Phase 3: mini programs built with --type module, linked and run at two addresses"
	@echo "  make test-particleman-libraries - Phase 3: libraries built with --type library, called through their dispatcher at two addresses"
	@echo "  make test-particleman-imports - Phase 3: programs that import the calc library dynamic, run by the worker stub"
	@echo "  make test-particleman-drivers - Phase 3: drivers built with --type driver, checked against the driver interface"
	@echo "  make test-particleman-psim  - Phases 4-5: psim's UDP device, console input and NI_RESET; the I/O core's service"
	@echo "  make test-particleman-os    - Phase 5: the test PARTICLE.OS (--type os), packed and booted at PmBootPoint"
	@echo "  make test-particleman-stubos - Phase 5: StubOS's prompt, variables, list and boot, with console input"
	@echo "  make test-particleman-prog-run THINSRV=... - Phase 11: the standard programs at the shell"
	@echo "  make test-particleman-factory-mac - Phase 10: StubOS reads the factory MAC address from the SPI flash"
	@echo "  make test-particleman-boot THINSRV=<path to thinsrv>"
	@echo "                              - Phase 5: StubOS boots the test PARTICLE.OS from a real thinsrv (skipped without THINSRV)"
	@echo "  make particleman-thinsrv-root - The folder apps/particleman/thinsrv/thinsrv.toml serves, with the test PARTICLE.OS"
	@echo "  make test-particleman-kernel - Phase 6: the kernel runs two programs: loading, OS calls, the console, exits"
	@echo "  make test-particleman-files THINSRV=... - Phase 6: the kernel from thinsrv, a program's file calls there"
	@echo "  make test-particleman-console THINSRV=... - Phase 6: the console on thinsrv's window"
	@echo "  make test-particleman-load THINSRV=... - Phase 6: programs loaded from thinsrv, and the throughput test"
	@echo "  make test-particleman-kill THINSRV=... - Phase 6: kill, kill --force, the console keys, fault reports"
	@echo "  make test-particleman-run THINSRV=... - Phase 7: the particleman package and the process calls"
	@echo "  make test-particleman-tasks THINSRV=... - Phase 7: mini programs (modules) loaded into core 0, run as tasks"
	@echo "  make test-particleman-shell THINSRV=... - Phase 7: boot.cfg, and the shell's commands typed at its prompt"
	@echo "  make test-particleman-tree THINSRV=... - Phase 8: the device tree, the current directory, and the file calls"
	@echo "  make particleman-sim THINSRV=... - ParticleMan in psim from thinsrv, booting to the shell; your terminal is the console"
	@echo "  make particleman-programs   - The standard programs, apps/particleman/prog/<name>/ and prog/mod/<name>/ (programs.md)"
	@echo "  make test-particleman-programs - Each standard program builds and its image checks out"
	@echo "  make test-particleman-window THINSRV=... - Phase 8: each process's window (run --window), with a thinsrv that has a terminal"
	@echo "  make particleman-boot-tree  - The boot tree thinsrv serves: PARTICLE.OS, os/, prog/, test/, and boot/files and PM_BOOT_FILES copied over it"
	@echo "                              (the eight tests above are skipped without THINSRV, given on the"
	@echo "                               command line or in local.mk: Documentation/configuration_guide.md)"
	@echo "  make test-particleman       - Run every ParticleMan test"
	@echo "  make particleman-bench-asm  - Write apps/bench's assembly to PM_BENCH_OUT (default $(PM_BENCH_OUT)),"
	@echo "                                to see what a compiler change did to it"
	@echo "  make bench-action           - The Action benchmarks: the same results, and no more cycles, than recorded"
	@echo "                                (working rules, rule 2; BENCH_UPDATE=1 records fewer)"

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
	@echo "==> ParticleMan ABI: pasm's .reserve puts its labels after the image..."
	@$(PBUILD) $(PM_TEST_DIR)/reserve_check.asm -o $(PM_BUILD_DIR)/reserve_check.bin
	@$(PSIM) $(PM_BUILD_DIR)/reserve_check.bin > /dev/null || { echo "[FAIL] .reserve gave a wrong address (see the TRAP 15 in $(PM_BUILD_DIR)/reserve_check.lst)"; exit 1; }
	@echo "[PASS] ParticleMan ABI"
	@$(DOT_CLEAN_CMD)

# Phase 2: each apps/particleman/tests/prog_*.act is built with --type program,
# sealed and checked by the packer, and run by the worker stub in psim; its
# "// expect:" line is what the stub must print. Then the stub alone, with no
# program in memory, must wait for core 0 (phase 6) until the cycle limit.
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
		$(PBUILD) --type program "$$src" -o "$(PM_BUILD_DIR)/$$base.bin" || { echo "[FAIL] build failed for $$src"; failed=1; continue; }; \
		$(PYTHON) $(PM_IMAGE) extract "$(PM_BUILD_DIR)/$$base.bin" --base $(PM_PROGRAM_BASE) -o "$$prg" || { failed=1; continue; }; \
		$(PYTHON) $(PM_IMAGE) seal "$$prg" || { echo "[FAIL] $$prg is not a good image"; failed=1; continue; }; \
		$(PYTHON) $(PM_IMAGE) check "$$prg" > /dev/null || { failed=1; continue; }; \
		out=$$($(PSIM) --no-exit-on-reset --load "$$prg@$(PM_PROGRAM_BASE)" $(PM_STUB_BIN)); code=$$?; \
		echo "$$out"; \
		if [ $$code -ne 0 ]; then echo "[FAIL] psim ended with exit $$code"; failed=1; \
		elif ! echo "$$out" | grep -qF "$$want"; then echo "[FAIL] expected '$$want'"; failed=1; fi; \
	done; \
	echo "----------------------------------------------------------------"; \
	echo "Testing: the stub with no program (expect: it waits for core 0, until the cycle limit, exit 17)"; \
	out=$$($(PSIM) --no-exit-on-reset --max-cycles 100000 $(PM_STUB_BIN)); code=$$?; \
	echo "$$out"; \
	if [ $$code -ne 17 ] || echo "$$out" | grep -qF "Trap"; then \
		echo "[FAIL] expected the stub to wait (exit 17, no trap), got exit $$code"; failed=1; fi; \
	if [ $$failed -ne 0 ]; then echo "[FAIL] ParticleMan stub"; exit 1; fi; \
	echo "[PASS] ParticleMan stub"
	@$(DOT_CLEAN_CMD)

# Phase 3: position-independent images, tested in psim. $(1) is what --type
# makes (module or library), $(2) the tests' prefix in apps/particleman/tests,
# $(3) the host's source and $(4) the pasm define that gives the host the image's
# address. Each test is built at PM_PROGRAM_BASE and again at PM_MODULE_BASE_B;
# the packer links the two builds (a word that differs holds an address, any
# other difference is an error), and the image runs at each address in
# PM_MODULE_AT, called by the host. The test's "// expect:" line is what psim
# must print (R1 at the host's TRAP 0).
define pm_pic_test
	@mkdir -p $(PM_BUILD_DIR)
	@echo "==> ParticleMan: the $(1) host..."
	@for at in $(PM_MODULE_AT); do \
		$(PBUILD) $(3) -D $(4)=$$at -o "$(PM_BUILD_DIR)/$(1)_host_$$at.bin" || exit 1; \
	done
	@failed=0; \
	for src in $(PM_TEST_DIR)/$(2)*.act; do \
		base=$$(basename "$$src" .act); \
		mod="$(PM_BUILD_DIR)/$$base.mod"; \
		want=$$(sed -n 's|^// expect: ||p' "$$src"); \
		echo "----------------------------------------------------------------"; \
		echo "Testing: $$src (expect: $$want)"; \
		$(PBUILD) --type $(1) "$$src" -o "$(PM_BUILD_DIR)/$$base.a.bin" || { echo "[FAIL] build failed for $$src"; failed=1; continue; }; \
		$(PBUILD) "build/$$base.asm" -D PmModuleBuildBase=$(PM_MODULE_BASE_B) -o "$(PM_BUILD_DIR)/$$base.b.bin" || { echo "[FAIL] second build failed for $$src"; failed=1; continue; }; \
		$(PYTHON) $(PM_IMAGE) link "$(PM_BUILD_DIR)/$$base.a.bin" "$(PM_BUILD_DIR)/$$base.b.bin" \
			--bases $(PM_PROGRAM_BASE) $(PM_MODULE_BASE_B) -o "$$mod" || { echo "[FAIL] $$src did not link"; failed=1; continue; }; \
		$(PYTHON) $(PM_IMAGE) check "$$mod" > /dev/null || { failed=1; continue; }; \
		for at in $(PM_MODULE_AT); do \
			placed="$(PM_BUILD_DIR)/$$base.at_$$at.bin"; \
			$(PYTHON) $(PM_IMAGE) place "$$mod" --at $$at -o "$$placed" > /dev/null || { failed=1; continue; }; \
			out=$$($(PSIM) --load "$$placed@$$at" "$(PM_BUILD_DIR)/$(1)_host_$$at.bin"); code=$$?; \
			echo "At $$at: $$(echo "$$out" | grep -F 'Trap' || echo "$$out" | tail -3)"; \
			if [ $$code -ne 0 ]; then echo "[FAIL] psim ended with exit $$code at $$at"; failed=1; \
			elif ! echo "$$out" | grep -qF "$$want"; then echo "[FAIL] expected '$$want' at $$at"; failed=1; fi; \
		done; \
	done; \
	if [ $$failed -ne 0 ]; then echo "[FAIL] ParticleMan $(1) tests"; exit 1; fi; \
	echo "[PASS] ParticleMan $(1) tests"
	@$(DOT_CLEAN_CMD)
endef

# Mini programs (apps/particleman/tests/mod_*.act), called once by the module host
test-particleman-modules: $(PSIM) $(PASM_BIN) $(ACTION_BIN)
	$(call pm_pic_test,module,mod_,$(PM_HOST_SRC),PmModuleAt)

# Libraries (apps/particleman/tests/lib_*.act), each export called through the
# dispatcher by the library host: on a failure, psim's TRAP 15 shows the check's
# number in R1
test-particleman-libraries: $(PSIM) $(PASM_BIN) $(ACTION_BIN)
	$(call pm_pic_test,library,lib_,$(PM_LIB_HOST_SRC),PmLibraryAt)

# Phase 3: the calc library (a package) is built twice, linked, and placed at
# PM_CALC_AT; each apps/particleman/tests/imp_*.act is built with --type program,
# bound to it (pm_image.py bind, standing in for the loader: it checks the
# version and fills the import slot), and run by the worker stub with the
# library beside it. The program is calc's host too: calc's allocations go to
# the program's allocator (PM-619), whose heap starts at PM_HEAP_START, past
# calc (PM-620). The test's "// expect:" line is what the stub must print.
test-particleman-imports: $(PSIM) $(PASM_BIN) $(ACTION_BIN)
	@mkdir -p $(PM_BUILD_DIR)
	@echo "==> ParticleMan: the calc library..."
	@$(PBUILD) $(PM_STUB_SRC) -o $(PM_STUB_BIN)
	@$(PBUILD) --type library $(PM_CALC_SRC) -o $(PM_BUILD_DIR)/calc.a.bin
	@$(PBUILD) build/calc.asm -D PmModuleBuildBase=$(PM_MODULE_BASE_B) -o $(PM_BUILD_DIR)/calc.b.bin
	@$(PYTHON) $(PM_IMAGE) link $(PM_BUILD_DIR)/calc.a.bin $(PM_BUILD_DIR)/calc.b.bin \
		--bases $(PM_PROGRAM_BASE) $(PM_MODULE_BASE_B) -o $(PM_BUILD_DIR)/calc.mod
	@$(PYTHON) $(PM_IMAGE) place $(PM_BUILD_DIR)/calc.mod --at $(PM_CALC_AT) -o $(PM_BUILD_DIR)/calc.placed.bin
	@$(PYTHON) -c "import struct, sys; open(sys.argv[1], 'wb').write(struct.pack('<I', int(sys.argv[2], 0)))" \
		$(PM_BUILD_DIR)/heap_start.bin $(PM_HEAP_START)
	@failed=0; \
	for src in $(PM_TEST_DIR)/imp_*.act; do \
		base=$$(basename "$$src" .act); \
		prg="$(PM_BUILD_DIR)/$$base.prg"; \
		want=$$(sed -n 's|^// expect: ||p' "$$src"); \
		echo "----------------------------------------------------------------"; \
		echo "Testing: $$src (expect: $$want)"; \
		$(PBUILD) --type program "$$src" -o "$(PM_BUILD_DIR)/$$base.bin" || { echo "[FAIL] build failed for $$src"; failed=1; continue; }; \
		$(PYTHON) $(PM_IMAGE) extract "$(PM_BUILD_DIR)/$$base.bin" --base $(PM_PROGRAM_BASE) -o "$$prg" > /dev/null || { failed=1; continue; }; \
		$(PYTHON) $(PM_IMAGE) seal "$$prg" > /dev/null || { failed=1; continue; }; \
		$(PYTHON) $(PM_IMAGE) bind "$$prg" --library "$(PM_BUILD_DIR)/calc.mod@$(PM_CALC_AT)" -o "$$prg.bound" || { failed=1; continue; }; \
		$(PYTHON) $(PM_IMAGE) bind "$(PM_BUILD_DIR)/calc.placed.bin" --host "$$prg@$(PM_PROGRAM_BASE)" \
			-o "$(PM_BUILD_DIR)/calc.$$base.bin" || { failed=1; continue; }; \
		out=$$($(PSIM) --no-exit-on-reset --load "$$prg.bound@$(PM_PROGRAM_BASE)" \
			--load "$(PM_BUILD_DIR)/calc.$$base.bin@$(PM_CALC_AT)" \
			--load "$(PM_BUILD_DIR)/heap_start.bin@$(PM_HEAP_START_AT)" $(PM_STUB_BIN)); code=$$?; \
		echo "$$out" | grep -F 'exit 0x' || echo "$$out" | tail -3; \
		if [ $$code -ne 0 ]; then echo "[FAIL] psim ended with exit $$code"; failed=1; \
		elif ! echo "$$out" | grep -qF "$$want"; then echo "[FAIL] expected '$$want'"; failed=1; fi; \
	done; \
	if [ $$failed -ne 0 ]; then echo "[FAIL] ParticleMan import tests"; exit 1; fi; \
	echo "[PASS] ParticleMan import tests"
	@$(DOT_CLEAN_CMD)

# Phase 3: the nulldev driver is built with --type driver, which checks it against
# the driver interface (lib/particleman/device/driver), then linked and checked:
# a Driver image whose 14 exports are the driver calls in the PmDrv... order.
test-particleman-drivers: $(PSIM) $(PASM_BIN) $(ACTION_BIN)
	@mkdir -p $(PM_BUILD_DIR)
	@echo "----------------------------------------------------------------"
	@echo "Testing: $(PM_TEST_DIR)/nulldev (expect: a Driver, its 14 calls in order)"
	@$(PBUILD) --type driver $(PM_TEST_DIR)/nulldev/nulldev.act -o $(PM_BUILD_DIR)/nulldev.a.bin
	@$(PBUILD) build/nulldev.asm -D PmModuleBuildBase=$(PM_MODULE_BASE_B) -o $(PM_BUILD_DIR)/nulldev.b.bin
	@$(PYTHON) $(PM_IMAGE) link $(PM_BUILD_DIR)/nulldev.a.bin $(PM_BUILD_DIR)/nulldev.b.bin \
		--bases $(PM_PROGRAM_BASE) $(PM_MODULE_BASE_B) -o $(PM_BUILD_DIR)/nulldev.mod
	@$(PYTHON) $(PM_IMAGE) check $(PM_BUILD_DIR)/nulldev.mod
	@out=$$($(PYTHON) $(PM_IMAGE) dump $(PM_BUILD_DIR)/nulldev.mod); echo "$$out" | grep -E "Kind|exports"; \
	want="exports: 0 describe, 1 open, 2 close, 3 read, 4 write, 5 position, 6 relocate, 7 readEntry, 8 delete, 9 rename, 10 meta, 11 metaOf, 12 setMeta, 13 special"; \
	if ! echo "$$out" | grep -qF "Kind: Driver" || ! echo "$$out" | grep -qF "$$want"; then \
		echo "[FAIL] ParticleMan driver tests"; exit 1; fi; \
	echo "[PASS] ParticleMan driver tests"
	@$(DOT_CLEAN_CMD)

# Phase 4: psim's UDP device and console input. echo.json runs core 0 and the
# I/O core; echo_test.py sends a datagram from the host to the device, and core 0
# must send it back through the I/O core. Phase 5: io_service.json runs the I/O
# core's firmware (PM_IO_SRC): core 0 configures it, checks its Status, and
# echoes a datagram. console_echo.bin echoes a line piped
# into psim --console-input; input that ends before the newline ends the run
# with exit 19. reset.json is the ParticleMan layout (core 0, the I/O core, three
# workers): core 0 resets worker 3 through NI_RESET (PM-624), which halts twice,
# once each boot.
PM_PSIM_DIR       := apps/particleman/psim
PM_IO_SRC         := firmware/particleman/io/io_core.asm
PM_IO_NET_SRC     := firmware/particleman/io/io_net.asm
PM_IO_NET_BIN     := $(BUILD_DIR)/particleman/io_net.bin
PM_PSIM_BUILD_DIR := $(PM_BUILD_DIR)/psim
test-particleman-psim: $(PSIM) $(PASM_BIN)
	@mkdir -p $(PM_PSIM_BUILD_DIR)
	@for f in $(PM_PSIM_DIR)/*.asm; do \
		$(PASM_BIN) "$$f" -I . -o $(PM_PSIM_BUILD_DIR)/$$(basename "$${f%.asm}").bin > /dev/null || exit 1; \
	done
	@$(PASM_BIN) $(PM_IO_SRC) --no-long-branches -I . -o $(PM_PSIM_BUILD_DIR)/io_core.bin > /dev/null
	@$(PASM_BIN) $(PM_IO_NET_SRC) --no-long-branches -I . -o $(PM_PSIM_BUILD_DIR)/io_net.bin > /dev/null
	@echo "----------------------------------------------------------------"
	@echo "Testing: $(PM_PSIM_DIR)/echo.json (expect: the datagram back, unchanged)"
	@$(PYTHON) $(PM_PSIM_DIR)/echo_test.py $(PSIM) $(PM_PSIM_DIR)/echo.json $(PM_PSIM_BUILD_DIR)/echo.port || \
		{ echo "[FAIL] ParticleMan psim tests"; exit 1; }
	@echo "----------------------------------------------------------------"
	@echo "Testing: $(PM_PSIM_DIR)/frame.json (expect: the frame device's ARP answer, then the datagram back in frames)"
	@$(PYTHON) $(PM_PSIM_DIR)/echo_test.py $(PSIM) $(PM_PSIM_DIR)/frame.json $(PM_PSIM_BUILD_DIR)/frame.port || \
		{ echo "[FAIL] ParticleMan psim tests: the frame device"; exit 1; }
	@echo "----------------------------------------------------------------"
	@echo "Testing: $(PM_PSIM_DIR)/io_net.json (expect: io_net.asm on frames: the PHY set up, the Status, 3 pings answered, the datagram back)"
	@out=$$($(PYTHON) $(PM_PSIM_DIR)/echo_test.py $(PSIM) $(PM_PSIM_DIR)/io_net.json $(PM_PSIM_BUILD_DIR)/io_net.port --until core0); code=$$?; \
	echo "$$out"; \
	if [ $$code -ne 0 ] || ! echo "$$out" | grep -qF "ping reply from 192.168.1.2, seq 3" || \
		! echo "$$out" | grep -qF "PHY 1, register 9 = 0x0000"; then \
		echo "[FAIL] ParticleMan psim tests: the I/O service on frames"; exit 1; fi
	@echo "----------------------------------------------------------------"
	@echo "Testing: $(PM_PSIM_DIR)/io_service.json (expect: the Status core 0 asked for, then the datagram back)"
	@$(PYTHON) $(PM_PSIM_DIR)/echo_test.py $(PSIM) $(PM_PSIM_DIR)/io_service.json $(PM_PSIM_BUILD_DIR)/io_service.port --until core0 || \
		{ echo "[FAIL] ParticleMan psim tests: the I/O service"; exit 1; }
	@echo "----------------------------------------------------------------"
	@echo "Testing: console input (expect: hello echoed, R1=0x00000006; then input that ends early, exit 19)"
	@out=$$(printf 'hello\n' | $(PSIM) --console-input $(PM_PSIM_BUILD_DIR)/console_echo.bin); code=$$?; \
	echo "$$out" | grep -E "^hello|Trap 0"; \
	if [ $$code -ne 0 ] || ! echo "$$out" | grep -q "^hello" || ! echo "$$out" | grep -qF "R1=0x00000006"; then \
		echo "[FAIL] ParticleMan psim tests: console input"; exit 1; fi
	@out=$$(printf 'hi' | $(PSIM) --console-input $(PM_PSIM_BUILD_DIR)/console_echo.bin); code=$$?; \
	echo "$$out" | grep -F "console input ended"; \
	if [ $$code -ne 19 ]; then echo "[FAIL] ParticleMan psim tests: ended input gave exit $$code, not 19"; exit 1; fi
	@echo "----------------------------------------------------------------"
	@echo "Testing: $(PM_PSIM_DIR)/reset.json (expect: core 0 resets worker 3 through NI_RESET, which boots again)"
	@out=$$($(PSIM) -C $(PM_PSIM_DIR)/reset.json --max-cycles 1000000); code=$$?; \
	echo "$$out" | grep -E "Trap|HALT|completed"; \
	if [ $$code -ne 0 ] || [ $$(echo "$$out" | grep -c "worker3: HALT") -ne 2 ]; then \
		echo "[FAIL] ParticleMan psim tests: reset (exit $$code)"; exit 1; fi
	@echo "----------------------------------------------------------------"
	@echo "Testing: $(PM_PSIM_DIR)/io_tick.json (expect: 3 ticks of 2 ms at 25 MHz, about 150,000 cycles, within 10%)"
	@out=$$($(PSIM) -C $(PM_PSIM_DIR)/io_tick.json --max-cycles 1000000); \
	line=$$(echo "$$out" | grep "core0: Reset Trap 0"); echo "$$line"; \
	cycles=$$(echo "$$line" | sed -n 's/.*Cycles=\([0-9]*\).*/\1/p'); \
	if ! echo "$$line" | grep -qF "R1=0x0000600D" || [ -z "$$cycles" ] || \
		[ $$cycles -lt 135000 ] || [ $$cycles -gt 165000 ]; then \
		echo "[FAIL] ParticleMan psim tests: the I/O core's ticks (cycles: $$cycles)"; exit 1; fi
	@echo "----------------------------------------------------------------"
	@echo "Testing: $(PM_PSIM_DIR)/io_net_tick.json (expect: the same ticks from io_net.asm on frames)"
	@out=$$($(PSIM) -C $(PM_PSIM_DIR)/io_net_tick.json --max-cycles 1000000); \
	line=$$(echo "$$out" | grep "core0: Reset Trap 0"); echo "$$line"; \
	cycles=$$(echo "$$line" | sed -n 's/.*Cycles=\([0-9]*\).*/\1/p'); \
	if ! echo "$$line" | grep -qF "R1=0x0000600D" || [ -z "$$cycles" ] || \
		[ $$cycles -lt 135000 ] || [ $$cycles -gt 165000 ]; then \
		echo "[FAIL] ParticleMan psim tests: io_net.asm's ticks (cycles: $$cycles)"; exit 1; fi
	@echo "[PASS] ParticleMan psim tests"
	@$(DOT_CLEAN_CMD)

# Phase 5: PARTICLE.OS (--type os, PM-626). The test OS is packed by
# pm_image.py and booted by boot_host.asm, a stand-in for StubOS's last step:
# it checks 'PART' at PmBootPoint and jumps to PmBootPoint + 4. The OS sums
# its own image against the packer's FileChecksum and returns 0x600D.
PM_OS_DIR   := apps/particleman/os
PM_BOOT_POINT := 0x2000
PM_TEST_OS  := $(PM_BUILD_DIR)/PARTICLE.OS
test-particleman-os: $(PSIM) $(PASM_BIN) $(ACTION_BIN)
	@mkdir -p $(PM_BUILD_DIR)
	@echo "----------------------------------------------------------------"
	@echo "Testing: $(PM_OS_DIR)/test_os.act (expect: R1=0x0000600D)"
	@$(PBUILD) --type os $(PM_OS_DIR)/test_os.act $(PM_OS_DIR)/ballast.act -o $(PM_BUILD_DIR)/test_os.bin
	@$(PYTHON) $(PM_IMAGE) extract $(PM_BUILD_DIR)/test_os.bin --base $(PM_BOOT_POINT) -o $(PM_TEST_OS)
	@$(PYTHON) $(PM_IMAGE) seal $(PM_TEST_OS)
	@$(PYTHON) $(PM_IMAGE) check $(PM_TEST_OS) > /dev/null
	@$(PASM_BIN) $(PM_OS_DIR)/boot_host.asm -I . -o $(PM_BUILD_DIR)/boot_host.bin > /dev/null
	@out=$$($(PSIM) --load $(PM_TEST_OS)@$(PM_BOOT_POINT) $(PM_BUILD_DIR)/boot_host.bin); code=$$?; \
	echo "$$out" | grep -E "test OS|Trap"; \
	if [ $$code -ne 0 ] || ! echo "$$out" | grep -qF "R1=0x0000600D"; then \
		echo "[FAIL] ParticleMan OS test"; exit 1; fi
	@echo "[PASS] ParticleMan OS test"
	@$(DOT_CLEAN_CMD)

# Phase 5: StubOS (firmware/particleman/stubos). stubos_test.py drives a session
# through psim's console input and boots the test PARTICLE.OS from mem
# (PM-627); a second build, with bootdev=mem (-D StubOsBootdevMem), boots it
# when no key stops the countdown.
PM_STUBOS_SRC := firmware/particleman/stubos/stubos.asm
test-particleman-stubos: test-particleman-os
	@$(PASM_BIN) $(PM_STUBOS_SRC) -I . $(PM_STUBOS_DEFINES) -o $(PM_BUILD_DIR)/stubos.bin > /dev/null
	@$(PASM_BIN) $(PM_STUBOS_SRC) -I . $(PM_STUBOS_DEFINES) -D StubOsBootdevMem -o $(PM_BUILD_DIR)/stubos_bootmem.bin > /dev/null
	@echo "----------------------------------------------------------------"
	@$(PYTHON) apps/particleman/stubos/stubos_test.py $(PSIM) $(PM_BUILD_DIR)/stubos.bin \
		$(PM_BUILD_DIR)/stubos_bootmem.bin $(PM_TEST_OS) || { echo "[FAIL] ParticleMan StubOS tests"; exit 1; }
	@echo "[PASS] ParticleMan StubOS tests"
	@$(DOT_CLEAN_CMD)

# Phase 10, step 2: StubOS reads the factory MAC address from the SPI flash
# (PM-697, PM-698): factory_mac.json, StubOS with psim's spi_flash, and the
# I/O core with its frame device, which shows the MAC address it uses
test-particleman-factory-mac: test-particleman-stubos
	@mkdir -p $(PM_PSIM_BUILD_DIR)
	@$(PASM_BIN) $(PM_IO_NET_SRC) --no-long-branches -I . -o $(PM_PSIM_BUILD_DIR)/io_net.bin > /dev/null
	@echo "----------------------------------------------------------------"
	@$(PYTHON) apps/particleman/stubos/factory_mac_test.py $(PSIM) apps/particleman/stubos/factory_mac.json \
		$(PM_BUILD_DIR)/factory_block.bin || { echo "[FAIL] ParticleMan factory MAC address"; exit 1; }
	@echo "[PASS] ParticleMan factory MAC address"
	@$(DOT_CLEAN_CMD)

# Phase 5: StubOS boots the test PARTICLE.OS from a real thinsrv (PM-625).
# boot_test.py writes thinsrv's configuration (PM-630), starts it, and runs
# boot.json (StubOS on core 0, the I/O core with the UDP device) twice: with ip
# set, and with ip found by a broadcast (PM-629). Without THINSRV it is
# skipped, and passes.
THINSRV ?=
test-particleman-boot: test-particleman-stubos
	@mkdir -p $(PM_PSIM_BUILD_DIR)
	@$(PASM_BIN) $(PM_IO_SRC) --no-long-branches -I . -o $(PM_PSIM_BUILD_DIR)/io_core.bin > /dev/null
	@$(PASM_BIN) $(PM_IO_NET_SRC) --no-long-branches -I . -o $(PM_PSIM_BUILD_DIR)/io_net.bin > /dev/null
	@echo "----------------------------------------------------------------"
	@if [ -z "$(THINSRV)" ]; then \
		echo "[SKIP] ParticleMan boot from thinsrv: give THINSRV=<path to thinsrv> to run it"; \
	else \
		$(PYTHON) apps/particleman/stubos/boot_test.py $(PSIM) apps/particleman/stubos/boot.json \
			$(PM_TEST_OS) $(PM_BUILD_DIR)/thinsrv "$(THINSRV)" || { echo "[FAIL] ParticleMan boot from thinsrv"; exit 1; }; \
		echo "[PASS] ParticleMan boot from thinsrv"; \
		echo "----------------------------------------------------------------"; \
		$(PYTHON) apps/particleman/stubos/boot_test.py $(PSIM) apps/particleman/stubos/boot_frames.json \
			$(PM_TEST_OS) $(PM_BUILD_DIR)/thinsrv_frames "$(THINSRV)" --found 10.0.2.2 || \
			{ echo "[FAIL] ParticleMan boot from thinsrv, in frames"; exit 1; }; \
		echo "[PASS] ParticleMan boot from thinsrv, in frames (io_net.asm, psim's frame device)"; \
	fi
	@$(DOT_CLEAN_CMD)

# For running StubOS by hand against thinsrv (apps/particleman/thinsrv/thinsrv.toml)
particleman-thinsrv-root: test-particleman-os
	@mkdir -p $(PM_BUILD_DIR)/thinsrv_root
	@cp $(PM_TEST_OS) $(PM_BUILD_DIR)/thinsrv_root/PARTICLE.OS
	@echo "Wrote $(PM_BUILD_DIR)/thinsrv_root/PARTICLE.OS"

# Phase 6: the kernel (firmware/particleman/kernel). It is built with its test
# programs compiled in (pm_image.py embed: BootProgram, BootBackground). StubOS
# (bootdev mem) boots it on core 0 of kernel.json; it starts prog_bg on worker
# 3, then prog_hello on worker 2, which has the console. kernel_test.py checks
# the console's lines in order, types a line when asked, and checks that the
# background program's line is muted. Step 1: loading, OS calls, exits. Step
# 2: console write and read, arguments, the environment.
PM_KERNEL_DIR       := firmware/particleman/kernel
PM_KERNEL_TEST_DIR  := apps/particleman/kernel
PM_KERNEL_BUILD_DIR := $(PM_BUILD_DIR)/kernel
# The background program's lines come in any order with prog_hello's
PM_KERNEL_LINES     := "ParticleMan Kernel" "worker 3: started" "worker 2: started" \
	"hello from worker 2" "args: prog_hello one two" "bootdev=mem" \
	"abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyz" \
	"type a line" "read: typed by hand" "worker 2: exit 0x0000002A" "every program has ended"
PM_KERNEL_ANYWHERE  := --present "worker 3: OS call 0x00000077, not known" --present "worker 3: exit 0x00000007"
test-particleman-kernel: test-particleman-stub test-particleman-stubos
	@mkdir -p $(PM_KERNEL_BUILD_DIR)
	@echo "----------------------------------------------------------------"
	@echo "Testing: the kernel runs prog_bg on worker 3 and prog_hello on worker 2 (expect: the console lines, in order)"
	@$(PBUILD) --type program $(PM_KERNEL_TEST_DIR)/prog_hello.act $(PM_KERNEL_TEST_DIR)/pmcalls.asm \
		-o $(PM_KERNEL_BUILD_DIR)/prog_hello.bin > /dev/null
	@$(PBUILD) --type program $(PM_KERNEL_TEST_DIR)/prog_bg.act $(PM_KERNEL_TEST_DIR)/pmcalls.asm \
		$(PM_KERNEL_TEST_DIR)/oscall.asm -o $(PM_KERNEL_BUILD_DIR)/prog_bg.bin > /dev/null
	@for p in prog_hello prog_bg; do \
		$(PYTHON) $(PM_IMAGE) extract $(PM_KERNEL_BUILD_DIR)/$$p.bin --base $(PM_PROGRAM_BASE) \
			-o $(PM_KERNEL_BUILD_DIR)/$$p.prg > /dev/null || exit 1; \
		$(PYTHON) $(PM_IMAGE) seal $(PM_KERNEL_BUILD_DIR)/$$p.prg > /dev/null || exit 1; \
	done
	@$(PYTHON) $(PM_IMAGE) embed $(PM_KERNEL_BUILD_DIR)/prog_hello.prg --name BootProgram \
		-o $(PM_KERNEL_BUILD_DIR)/boot_program.act
	@$(PYTHON) $(PM_IMAGE) embed $(PM_KERNEL_BUILD_DIR)/prog_bg.prg --name BootBackground \
		-o $(PM_KERNEL_BUILD_DIR)/boot_background.act
	@$(PBUILD) --type os $(PM_KERNEL_DIR)/kernel.act $(PM_KERNEL_DIR)/kernel_hw.asm \
		$(PM_KERNEL_BUILD_DIR)/boot_program.act $(PM_KERNEL_BUILD_DIR)/boot_background.act \
		-o $(PM_KERNEL_BUILD_DIR)/kernel.bin > /dev/null
	@$(PYTHON) $(PM_IMAGE) extract $(PM_KERNEL_BUILD_DIR)/kernel.bin --base $(PM_BOOT_POINT) \
		-o $(PM_KERNEL_BUILD_DIR)/KERNEL.OS > /dev/null
	@$(PYTHON) $(PM_IMAGE) seal $(PM_KERNEL_BUILD_DIR)/KERNEL.OS
	@cat $(PM_BUILD_DIR)/stubos_bootmem.bin $(PM_KERNEL_BUILD_DIR)/KERNEL.OS > $(PM_KERNEL_BUILD_DIR)/core0.bin
	@$(PYTHON) $(PM_KERNEL_TEST_DIR)/kernel_test.py $(PSIM) $(PM_KERNEL_TEST_DIR)/kernel.json \
		--input-after "type a line" 'typed by hand\n' --absent "background line" \
		$(PM_KERNEL_ANYWHERE) $(PM_KERNEL_LINES) || { echo "[FAIL] ParticleMan kernel tests"; exit 1; }
	@echo "[PASS] ParticleMan kernel tests"
	@$(DOT_CLEAN_CMD)

# Phase 6, step 3: the kernel with ThinServer. A kernel built with prog_files
# as its foreground program (and prog_bg behind it) is PARTICLE.OS in a
# thinsrv root, with hello.txt beside it; StubOS boots it from thinsrv on core
# 0 of kernel_thinsrv.json (the I/O core and three workers with it), and the
# program reads, writes and lists files through the kernel's ThinServer
# driver. files_test.py writes thinsrv's configuration, starts it, and checks
# the console's lines. Without THINSRV it is skipped, and passes.
PM_FILES_BUILD_DIR := $(PM_BUILD_DIR)/kernel_files
PM_FILES_LINES := "Booting PARTICLE.OS from thinsrv" "ParticleMan Kernel" "thinsrv: session open" \
	"worker 2: started" "hello from thinsrv" "read 5019 bytes, the pattern right" "at 6: from" \
	"meta: 5019 bytes" "out.txt: written by prog_files" "entries: 3" "missing.txt: not found" \
	"worker 2: exit 0x0000003A" "every program has ended"
PM_FILES_ANYWHERE := --present "entry: hello.txt" --present "entry: out.txt" --present "entry: PARTICLE.OS" \
	--present "worker 3: exit 0x00000007"

# The kernel with prog_files, for the files test
particleman-files-kernel: test-particleman-kernel
	@mkdir -p $(PM_FILES_BUILD_DIR) $(PM_PSIM_BUILD_DIR)
	@$(PASM_BIN) $(PM_IO_SRC) --no-long-branches -I . -o $(PM_PSIM_BUILD_DIR)/io_core.bin > /dev/null
	@$(PBUILD) --type program $(PM_KERNEL_TEST_DIR)/prog_files.act $(PM_KERNEL_TEST_DIR)/pmcalls.asm \
		-o $(PM_FILES_BUILD_DIR)/prog_files.bin > /dev/null
	@$(PYTHON) $(PM_IMAGE) extract $(PM_FILES_BUILD_DIR)/prog_files.bin --base $(PM_PROGRAM_BASE) \
		-o $(PM_FILES_BUILD_DIR)/prog_files.prg > /dev/null
	@$(PYTHON) $(PM_IMAGE) seal $(PM_FILES_BUILD_DIR)/prog_files.prg > /dev/null
	@$(PYTHON) $(PM_IMAGE) embed $(PM_FILES_BUILD_DIR)/prog_files.prg --name BootProgram \
		-o $(PM_FILES_BUILD_DIR)/boot_program.act
	@$(PBUILD) --type os $(PM_KERNEL_DIR)/kernel.act $(PM_KERNEL_DIR)/kernel_hw.asm \
		$(PM_FILES_BUILD_DIR)/boot_program.act $(PM_KERNEL_BUILD_DIR)/boot_background.act \
		-o $(PM_FILES_BUILD_DIR)/kernel.bin > /dev/null
	@$(PYTHON) $(PM_IMAGE) extract $(PM_FILES_BUILD_DIR)/kernel.bin --base $(PM_BOOT_POINT) \
		-o $(PM_FILES_BUILD_DIR)/PARTICLE.OS > /dev/null
	@$(PYTHON) $(PM_IMAGE) seal $(PM_FILES_BUILD_DIR)/PARTICLE.OS

test-particleman-files: particleman-files-kernel
	@echo "----------------------------------------------------------------"
	@echo "Testing: the kernel from thinsrv; prog_files reads, writes and lists files there (expect: the console lines)"
	@$(PYTHON) $(PM_KERNEL_TEST_DIR)/files_test.py $(PSIM) $(PM_KERNEL_TEST_DIR)/kernel_thinsrv.json \
		$(PM_FILES_BUILD_DIR)/PARTICLE.OS $(PM_FILES_BUILD_DIR)/thinsrv "$(THINSRV)" \
		$(PM_FILES_ANYWHERE) $(PM_FILES_LINES) || { echo "[FAIL] ParticleMan kernel with thinsrv"; exit 1; }
	@if [ -n "$(THINSRV)" ]; then echo "[PASS] ParticleMan kernel with thinsrv"; \
	else echo "[SKIP] ParticleMan kernel with thinsrv: give THINSRV=<path to thinsrv> to run it"; fi
	@$(DOT_CLEAN_CMD)

# Phase 6, step 3b: the console on ThinServer (PM-635). StubOS boots the
# kernel of test-particleman-kernel (prog_hello in front, prog_bg behind)
# from thinsrv with console=thinsrv; console_test.py relays between psim and
# thinsrv, keeps what the kernel shows in thinsrv's console window, and types
# the line prog_hello asks for there. Without THINSRV it is skipped, and passes.
test-particleman-console: test-particleman-kernel
	@mkdir -p $(PM_PSIM_BUILD_DIR)
	@$(PASM_BIN) $(PM_IO_SRC) --no-long-branches -I . -o $(PM_PSIM_BUILD_DIR)/io_core.bin > /dev/null
	@echo "----------------------------------------------------------------"
	@echo "Testing: the kernel's console on thinsrv (expect: the program's lines in its console window, a line typed there)"
	@$(PYTHON) $(PM_KERNEL_TEST_DIR)/console_test.py $(PSIM) $(PM_KERNEL_TEST_DIR)/kernel_thinsrv.json \
		$(PM_KERNEL_BUILD_DIR)/KERNEL.OS $(PM_KERNEL_BUILD_DIR)/thinsrv "$(THINSRV)" \
		|| { echo "[FAIL] ParticleMan console on thinsrv"; exit 1; }
	@if [ -n "$(THINSRV)" ]; then echo "[PASS] ParticleMan console on thinsrv"; \
	else echo "[SKIP] ParticleMan console on thinsrv: give THINSRV=<path to thinsrv> to run it"; fi
	@$(DOT_CLEAN_CMD)

# Phase 6, step 3c: programs from ThinServer, and the throughput test
# (kernel.md 6.6; contracts.md, "Throughput targets"). prog_load is built
# twice, with 32 KiB of pad (prog_big) and with one word (prog_small);
# load_test.py boots the kernel of test-particleman-kernel from thinsrv with
# run=prog_big big, then run=prog_small small, checks each program's lines
# (its arguments, its pad's sum), and checks what loading the pad cost from
# psim's --core-stats. Without THINSRV it is skipped, and passes.
PM_LOAD_BUILD_DIR := $(PM_BUILD_DIR)/kernel_load

test-particleman-load: test-particleman-kernel
	@mkdir -p $(PM_LOAD_BUILD_DIR) $(PM_PSIM_BUILD_DIR)
	@$(PASM_BIN) $(PM_IO_SRC) --no-long-branches -I . -o $(PM_PSIM_BUILD_DIR)/io_core.bin \
		--symbols $(PM_LOAD_BUILD_DIR)/io_core.sym > /dev/null
	@$(PBUILD) --type program $(PM_KERNEL_TEST_DIR)/prog_read.act $(PM_KERNEL_TEST_DIR)/pmcalls.asm \
		$(PM_KERNEL_TEST_DIR)/read_marks.asm -o $(PM_LOAD_BUILD_DIR)/prog_read.bin \
		--symbols $(PM_LOAD_BUILD_DIR)/prog_read.sym > /dev/null
	@$(PYTHON) $(PM_IMAGE) extract $(PM_LOAD_BUILD_DIR)/prog_read.bin --base $(PM_PROGRAM_BASE) \
		-o $(PM_LOAD_BUILD_DIR)/prog_read.prg > /dev/null
	@$(PYTHON) $(PM_IMAGE) seal $(PM_LOAD_BUILD_DIR)/prog_read.prg > /dev/null
	@for p in big:8192 small:1; do \
		name=$${p%%:*}; words=$${p##*:}; \
		$(PYTHON) $(PM_KERNEL_TEST_DIR)/load_pad.py $$words $(PM_LOAD_BUILD_DIR)/pad_$$name.asm || exit 1; \
		$(PBUILD) --type program $(PM_KERNEL_TEST_DIR)/prog_load.act $(PM_KERNEL_TEST_DIR)/pmcalls.asm \
			$(PM_LOAD_BUILD_DIR)/pad_$$name.asm -o $(PM_LOAD_BUILD_DIR)/prog_$$name.bin > /dev/null || exit 1; \
		$(PYTHON) $(PM_IMAGE) extract $(PM_LOAD_BUILD_DIR)/prog_$$name.bin --base $(PM_PROGRAM_BASE) \
			-o $(PM_LOAD_BUILD_DIR)/prog_$$name.prg > /dev/null || exit 1; \
		$(PYTHON) $(PM_IMAGE) seal $(PM_LOAD_BUILD_DIR)/prog_$$name.prg > /dev/null || exit 1; \
	done
	@echo "----------------------------------------------------------------"
	@echo "Testing: the kernel loads programs from thinsrv, and a program reads 256 KiB (expect: each program's lines, then the throughput tables)"
	@$(PYTHON) $(PM_KERNEL_TEST_DIR)/load_test.py $(PSIM) $(PM_KERNEL_TEST_DIR)/kernel_thinsrv.json \
		$(PM_KERNEL_BUILD_DIR)/KERNEL.OS $(PM_LOAD_BUILD_DIR)/prog_big.prg $(PM_LOAD_BUILD_DIR)/prog_small.prg \
		$(PM_LOAD_BUILD_DIR)/prog_read.prg $(PM_LOAD_BUILD_DIR)/prog_read.sym $(PM_LOAD_BUILD_DIR)/io_core.sym \
		$(PM_LOAD_BUILD_DIR)/thinsrv "$(THINSRV)" || { echo "[FAIL] ParticleMan loading from thinsrv"; exit 1; }
	@if [ -n "$(THINSRV)" ]; then echo "[PASS] ParticleMan loading from thinsrv"; \
	else echo "[SKIP] ParticleMan loading from thinsrv: give THINSRV=<path to thinsrv> to run it"; fi
	@$(DOT_CLEAN_CMD)

# Phase 6, step 4: kill, kill --force, the console keys and fault reports
# (PM-640 to PM-643). kill_test.py boots the kernel of test-particleman-kernel
# from thinsrv once for each case of prog_kill, types Ctrl-C or Ctrl-\ when
# its line comes, and checks the lines that follow. Without THINSRV it is
# skipped, and passes.
PM_KILL_BUILD_DIR := $(PM_BUILD_DIR)/kernel_kill

$(PM_KILL_BUILD_DIR)/prog_kill.prg: $(ACTION_BIN) $(PASM_BIN)
	@mkdir -p $(PM_KILL_BUILD_DIR)
	@$(PBUILD) --type program $(PM_KERNEL_TEST_DIR)/prog_kill.act $(PM_KERNEL_TEST_DIR)/pmcalls.asm \
		$(PM_KERNEL_TEST_DIR)/prog_kill.asm -o $(PM_KILL_BUILD_DIR)/prog_kill.bin \
		--symbols $(PM_KILL_BUILD_DIR)/prog_kill.sym > /dev/null
	@$(PYTHON) $(PM_IMAGE) extract $(PM_KILL_BUILD_DIR)/prog_kill.bin --base $(PM_PROGRAM_BASE) \
		-o $(PM_KILL_BUILD_DIR)/prog_kill.prg > /dev/null
	@$(PYTHON) $(PM_IMAGE) seal $(PM_KILL_BUILD_DIR)/prog_kill.prg > /dev/null

test-particleman-kill: test-particleman-kernel $(PM_KILL_BUILD_DIR)/prog_kill.prg
	@mkdir -p $(PM_PSIM_BUILD_DIR)
	@$(PASM_BIN) $(PM_IO_SRC) --no-long-branches -I . -o $(PM_PSIM_BUILD_DIR)/io_core.bin > /dev/null
	@echo "----------------------------------------------------------------"
	@echo "Testing: kill, kill --force, the console keys and fault reports (expect: each case's lines)"
	@$(PYTHON) $(PM_KERNEL_TEST_DIR)/kill_test.py $(PSIM) $(PM_KERNEL_TEST_DIR)/kernel_thinsrv.json \
		$(PM_KERNEL_BUILD_DIR)/KERNEL.OS $(PM_KILL_BUILD_DIR)/prog_kill.prg $(PM_KILL_BUILD_DIR)/prog_kill.sym \
		$(PM_KILL_BUILD_DIR)/thinsrv "$(THINSRV)" || { echo "[FAIL] ParticleMan kill and faults"; exit 1; }
	@if [ -n "$(THINSRV)" ]; then echo "[PASS] ParticleMan kill and faults"; \
	else echo "[SKIP] ParticleMan kill and faults: give THINSRV=<path to thinsrv> to run it"; fi
	@$(DOT_CLEAN_CMD)

# Phase 7, step 1: the particleman package (osCall, PM-647) and the process
# calls. prog_run and prog_child use only the package; run_test.py boots the
# kernel of test-particleman-kernel from thinsrv with run="prog_run x".
# Without THINSRV it is skipped, and passes.
PM_RUN_BUILD_DIR := $(PM_BUILD_DIR)/kernel_run

test-particleman-run: test-particleman-kernel
	@mkdir -p $(PM_RUN_BUILD_DIR) $(PM_PSIM_BUILD_DIR)
	@$(PASM_BIN) $(PM_IO_SRC) --no-long-branches -I . -o $(PM_PSIM_BUILD_DIR)/io_core.bin > /dev/null
	@for p in prog_run prog_child; do \
		$(PBUILD) --type program $(PM_KERNEL_TEST_DIR)/$$p.act -o $(PM_RUN_BUILD_DIR)/$$p.bin > /dev/null || exit 1; \
		$(PYTHON) $(PM_IMAGE) extract $(PM_RUN_BUILD_DIR)/$$p.bin --base $(PM_PROGRAM_BASE) \
			-o $(PM_RUN_BUILD_DIR)/$$p.prg > /dev/null || exit 1; \
		$(PYTHON) $(PM_IMAGE) seal $(PM_RUN_BUILD_DIR)/$$p.prg > /dev/null || exit 1; \
	done
	@echo "----------------------------------------------------------------"
	@echo "Testing: the particleman package and the process calls (expect: prog_run's lines)"
	@$(PYTHON) $(PM_KERNEL_TEST_DIR)/run_test.py $(PSIM) $(PM_KERNEL_TEST_DIR)/kernel_thinsrv.json \
		$(PM_KERNEL_BUILD_DIR)/KERNEL.OS $(PM_RUN_BUILD_DIR)/prog_run.prg $(PM_RUN_BUILD_DIR)/prog_child.prg \
		$(PM_RUN_BUILD_DIR)/thinsrv "$(THINSRV)" || { echo "[FAIL] ParticleMan processes"; exit 1; }
	@if [ -n "$(THINSRV)" ]; then echo "[PASS] ParticleMan processes"; \
	else echo "[SKIP] ParticleMan processes: give THINSRV=<path to thinsrv> to run it"; fi
	@$(DOT_CLEAN_CMD)

# Phase 8, step 1: the device tree and the file calls added in it.
# tree_test.py boots the kernel of test-particleman-kernel from thinsrv with
# run="prog_tree". Without THINSRV it is skipped, and passes.
PM_TREE_TEST_DIR := $(PM_BUILD_DIR)/kernel_tree

test-particleman-tree: test-particleman-kernel particleman-firmware
	@mkdir -p $(PM_TREE_TEST_DIR)
	@$(PBUILD) --type program $(PM_KERNEL_TEST_DIR)/prog_tree.act -o $(PM_TREE_TEST_DIR)/prog_tree.bin > /dev/null
	@$(PYTHON) $(PM_IMAGE) extract $(PM_TREE_TEST_DIR)/prog_tree.bin --base $(PM_PROGRAM_BASE) \
		-o $(PM_TREE_TEST_DIR)/prog_tree.prg > /dev/null
	@$(PYTHON) $(PM_IMAGE) seal $(PM_TREE_TEST_DIR)/prog_tree.prg > /dev/null
	@echo "----------------------------------------------------------------"
	@echo "Testing: the device tree and the file calls (expect: prog_tree's lines)"
	@$(PYTHON) $(PM_KERNEL_TEST_DIR)/tree_test.py $(PSIM) $(PM_KERNEL_TEST_DIR)/kernel_thinsrv.json \
		$(PM_KERNEL_BUILD_DIR)/KERNEL.OS $(PM_TREE_TEST_DIR)/prog_tree.prg $(PM_TREE_TEST_DIR)/thinsrv \
		"$(THINSRV)" || { echo "[FAIL] ParticleMan device tree"; exit 1; }
	@if [ -n "$(THINSRV)" ]; then echo "[PASS] ParticleMan device tree"; \
	else echo "[SKIP] ParticleMan device tree: give THINSRV=<path to thinsrv> to run it"; fi
	@$(DOT_CLEAN_CMD)

# Phase 7, step 2: mini programs in core 0. mod_task and mod_child are built
# as modules (twice, at two bases, and linked: relocations), and prog_child
# as a program; tasks_test.py boots the kernel of test-particleman-kernel
# from thinsrv with run="prog/mod/mod_task.mod x": the kernel loads it into
# core 0 and runs it as a task. Without THINSRV it is skipped, and passes.
PM_TASKS_BUILD_DIR := $(PM_BUILD_DIR)/kernel_tasks

particleman-tasks-programs: $(ACTION_BIN) $(PASM_BIN)
	@mkdir -p $(PM_TASKS_BUILD_DIR) $(PM_PSIM_BUILD_DIR)
	@$(PASM_BIN) $(PM_IO_SRC) --no-long-branches -I . -o $(PM_PSIM_BUILD_DIR)/io_core.bin > /dev/null
	@for m in mod_task mod_child; do \
		$(PBUILD) --type module $(PM_KERNEL_TEST_DIR)/$$m.act -o $(PM_TASKS_BUILD_DIR)/$$m.a.bin > /dev/null || exit 1; \
		$(PBUILD) build/$$m.asm -D PmModuleBuildBase=$(PM_MODULE_BASE_B) \
			-o $(PM_TASKS_BUILD_DIR)/$$m.b.bin > /dev/null || exit 1; \
		$(PYTHON) $(PM_IMAGE) link $(PM_TASKS_BUILD_DIR)/$$m.a.bin $(PM_TASKS_BUILD_DIR)/$$m.b.bin \
			--bases $(PM_PROGRAM_BASE) $(PM_MODULE_BASE_B) -o $(PM_TASKS_BUILD_DIR)/$$m.mod > /dev/null || exit 1; \
	done
	@$(PBUILD) --type program $(PM_KERNEL_TEST_DIR)/prog_child.act -o $(PM_TASKS_BUILD_DIR)/prog_child.bin > /dev/null
	@$(PYTHON) $(PM_IMAGE) extract $(PM_TASKS_BUILD_DIR)/prog_child.bin --base $(PM_PROGRAM_BASE) \
		-o $(PM_TASKS_BUILD_DIR)/prog_child.prg > /dev/null
	@$(PYTHON) $(PM_IMAGE) seal $(PM_TASKS_BUILD_DIR)/prog_child.prg > /dev/null

test-particleman-tasks: test-particleman-kernel particleman-tasks-programs
	@echo "----------------------------------------------------------------"
	@echo "Testing: mini programs as tasks in core 0 (expect: mod_task's lines)"
	@$(PYTHON) $(PM_KERNEL_TEST_DIR)/tasks_test.py $(PSIM) $(PM_KERNEL_TEST_DIR)/kernel_thinsrv.json \
		$(PM_KERNEL_BUILD_DIR)/KERNEL.OS $(PM_TASKS_BUILD_DIR)/mod_task.mod $(PM_TASKS_BUILD_DIR)/mod_child.mod \
		$(PM_TASKS_BUILD_DIR)/prog_child.prg $(PM_TASKS_BUILD_DIR)/thinsrv "$(THINSRV)" \
		|| { echo "[FAIL] ParticleMan tasks"; exit 1; }
	@if [ -n "$(THINSRV)" ]; then echo "[PASS] ParticleMan tasks"; \
	else echo "[SKIP] ParticleMan tasks: give THINSRV=<path to thinsrv> to run it"; fi
	@$(DOT_CLEAN_CMD)

# Phase 7, step 3: the shell. The kernel is built without compiled-in
# programs, so with run empty it reads os/boot.cfg and starts os/shell.mod
# (firmware/particleman/shell). shell_test.py types commands at its prompt.
# Without THINSRV it is skipped.
PM_SHELL_DIR       := firmware/particleman/shell
PM_RAM_DIR         := firmware/particleman/drivers/ram
PM_SHELL_TEST_DIR  := apps/particleman/shell
PM_SHELL_BUILD_DIR := $(PM_BUILD_DIR)/shell

particleman-shell: $(ACTION_BIN) $(PASM_BIN)
	@mkdir -p $(PM_SHELL_BUILD_DIR)
	@$(PBUILD) --type os $(PM_KERNEL_DIR)/kernel.act $(PM_KERNEL_DIR)/kernel_hw.asm \
		$(PM_KERNEL_DIR)/no_boot_programs.act -o $(PM_SHELL_BUILD_DIR)/kernel.bin > /dev/null
	@$(PYTHON) $(PM_IMAGE) extract $(PM_SHELL_BUILD_DIR)/kernel.bin --base $(PM_BOOT_POINT) \
		-o $(PM_SHELL_BUILD_DIR)/PARTICLE.OS > /dev/null
	@$(PYTHON) $(PM_IMAGE) seal $(PM_SHELL_BUILD_DIR)/PARTICLE.OS > /dev/null
	@$(PBUILD) --type module $(PM_SHELL_DIR)/shell.act -o $(PM_SHELL_BUILD_DIR)/shell.a.bin > /dev/null
	@$(PBUILD) build/shell.asm -D PmModuleBuildBase=$(PM_MODULE_BASE_B) \
		-o $(PM_SHELL_BUILD_DIR)/shell.b.bin > /dev/null
	@$(PYTHON) $(PM_IMAGE) link $(PM_SHELL_BUILD_DIR)/shell.a.bin $(PM_SHELL_BUILD_DIR)/shell.b.bin \
		--bases $(PM_PROGRAM_BASE) $(PM_MODULE_BASE_B) -o $(PM_SHELL_BUILD_DIR)/shell.mod > /dev/null
	@$(PBUILD) --type driver $(PM_RAM_DIR)/ram.act -o $(PM_SHELL_BUILD_DIR)/ram.a.bin > /dev/null
	@$(PBUILD) build/ram.asm -D PmModuleBuildBase=$(PM_MODULE_BASE_B) \
		-o $(PM_SHELL_BUILD_DIR)/ram.b.bin > /dev/null
	@$(PYTHON) $(PM_IMAGE) link $(PM_SHELL_BUILD_DIR)/ram.a.bin $(PM_SHELL_BUILD_DIR)/ram.b.bin \
		--bases $(PM_PROGRAM_BASE) $(PM_MODULE_BASE_B) -o $(PM_SHELL_BUILD_DIR)/ram.mod > /dev/null
	@$(PBUILD) --type program $(PM_SHELL_TEST_DIR)/prog_cat.act -o $(PM_SHELL_BUILD_DIR)/prog_cat.bin > /dev/null
	@$(PYTHON) $(PM_IMAGE) extract $(PM_SHELL_BUILD_DIR)/prog_cat.bin --base $(PM_PROGRAM_BASE) \
		-o $(PM_SHELL_BUILD_DIR)/prog_cat.prg > /dev/null
	@$(PYTHON) $(PM_IMAGE) seal $(PM_SHELL_BUILD_DIR)/prog_cat.prg > /dev/null
	@for p in "" talker; do \
		n=prog_spawn$${p:+.$$p}; \
		$(PBUILD) --type program $${p:+--process $$p} $(PM_SHELL_TEST_DIR)/prog_spawn.act \
			-o $(PM_SHELL_BUILD_DIR)/$$n.bin > /dev/null || exit 1; \
		$(PYTHON) $(PM_IMAGE) extract $(PM_SHELL_BUILD_DIR)/$$n.bin --base $(PM_PROGRAM_BASE) \
			-o $(PM_SHELL_BUILD_DIR)/$$n.prg > /dev/null || exit 1; \
		$(PYTHON) $(PM_IMAGE) seal $(PM_SHELL_BUILD_DIR)/$$n.prg > /dev/null || exit 1; \
	done

test-particleman-shell: particleman-firmware particleman-shell particleman-tasks-programs particleman-programs
	@echo "----------------------------------------------------------------"
	@echo "Testing: the kernel boots to the shell from boot.cfg (expect: each command's lines)"
	@$(PYTHON) $(PM_SHELL_TEST_DIR)/shell_test.py $(PSIM) $(PM_KERNEL_TEST_DIR)/kernel_thinsrv.json \
		$(PM_SHELL_BUILD_DIR)/PARTICLE.OS $(PM_SHELL_BUILD_DIR)/shell.mod $(PM_SHELL_TEST_DIR)/boot.cfg $(PM_SHELL_TEST_DIR)/boot.do \
		$(PM_TASKS_BUILD_DIR)/prog_child.prg $(PM_TASKS_BUILD_DIR)/mod_child.mod \
		$(PM_SHELL_BUILD_DIR)/thinsrv "$(THINSRV)" $(PM_SHELL_BUILD_DIR)/ram.mod $(PM_SHELL_BUILD_DIR)/prog_cat.prg \
		$(PM_PROG_BUILD)/hello.prg $(PM_PROG_BUILD)/mod/greet.mod \
		$(PM_PROG_BUILD)/sum.prg $(PM_PROG_BUILD)/lib/numbers.mod \
		$(PM_PROG_BUILD)/farm.prg $(PM_PROG_BUILD)/farm.squarer.prg \
		$(PM_SHELL_BUILD_DIR)/prog_spawn.prg $(PM_SHELL_BUILD_DIR)/prog_spawn.talker.prg \
		|| { echo "[FAIL] ParticleMan shell"; exit 1; }
	@if [ -n "$(THINSRV)" ]; then echo "[PASS] ParticleMan shell"; \
	else echo "[SKIP] ParticleMan shell: give THINSRV=<path to thinsrv> to run it"; fi
	@$(DOT_CLEAN_CMD)

# Phase 7, step 4: the boot tree, what ThinServer serves as /boot:
# PARTICLE.OS (the kernel without compiled-in programs), os/boot.cfg,
# os/boot.do and os/shell.mod, and programs to try in prog/ (prog_kill,
# prog_child, and mini programs in prog/mod/).
PM_TREE_DIR := $(PM_BUILD_DIR)/boot_tree

# What psim runs besides PARTICLE.OS, built without the tests: the worker
# stub, StubOS and the I/O core's firmware
particleman-firmware: $(PSIM) $(PASM_BIN) $(ACTION_BIN)
	@mkdir -p $(PM_BUILD_DIR) $(PM_PSIM_BUILD_DIR)
	@$(PBUILD) $(PM_STUB_SRC) -o $(PM_STUB_BIN) > /dev/null
	@$(PASM_BIN) $(PM_STUBOS_SRC) -I . $(PM_STUBOS_DEFINES) -o $(PM_BUILD_DIR)/stubos.bin > /dev/null
	@$(PASM_BIN) $(PM_IO_SRC) --no-long-branches -I . -o $(PM_PSIM_BUILD_DIR)/io_core.bin > /dev/null
	@$(PASM_BIN) $(PM_IO_NET_SRC) --no-long-branches -I . -o $(PM_IO_NET_BIN) > /dev/null

# The standard programs (programs.md; PM-661): each folder in
# apps/particleman/prog is a program, built with --type program into
# <name>.prg, and each folder in apps/particleman/prog/mod a mini program,
# built with --type module into <name>.mod. A folder holds <name>.act and any
# other .act files it needs; adding a folder is all it takes.
#
# The standard libraries (phase 9, step 1; PM-672): each folder in
# apps/particleman/lib is a library made of a package, built first with
# --type library into <name>.mod, for /boot/lib; building it keeps its
# <name>.exports and <name>.interface.act beside it, which the programs that
# import it are built against.
PM_PROG_SRC   := apps/particleman/prog
PM_LIB_SRC    := apps/particleman/lib
PM_PROG_BUILD := $(PM_BUILD_DIR)/prog

particleman-programs: $(ACTION_BIN) $(PASM_BIN)
	@rm -rf $(PM_PROG_BUILD)
	@mkdir -p $(PM_PROG_BUILD)/mod $(PM_PROG_BUILD)/lib
	@for d in $(PM_LIB_SRC)/*/; do \
		[ -d "$$d" ] || continue; n=$$(basename "$$d"); \
		if [ ! -f "$$d$$n.act" ]; then echo "[FAIL] $$d: a library's folder needs $$n.act"; exit 1; fi; \
		$(PBUILD) --type library "$$d$$n.act" -o $(PM_PROG_BUILD)/lib/$$n.a.bin > /dev/null \
			|| { echo "[FAIL] library $$n doesn't build"; exit 1; }; \
		$(PBUILD) build/$$n.asm -D PmModuleBuildBase=$(PM_MODULE_BASE_B) \
			-o $(PM_PROG_BUILD)/lib/$$n.b.bin > /dev/null || exit 1; \
		$(PYTHON) $(PM_IMAGE) link $(PM_PROG_BUILD)/lib/$$n.a.bin $(PM_PROG_BUILD)/lib/$$n.b.bin \
			--bases $(PM_PROGRAM_BASE) $(PM_MODULE_BASE_B) -o $(PM_PROG_BUILD)/lib/$$n.mod > /dev/null || exit 1; \
		rm -f $(PM_PROG_BUILD)/lib/$$n.a.bin $(PM_PROG_BUILD)/lib/$$n.b.bin; \
	done
	@for d in $(PM_PROG_SRC)/*/; do \
		[ -d "$$d" ] || continue; n=$$(basename "$$d"); [ "$$n" = mod ] && continue; \
		if [ ! -f "$$d$$n.act" ]; then echo "[FAIL] $$d: a program's folder needs $$n.act"; exit 1; fi; \
		$(PBUILD) --type program "$$d$$n.act" $$(ls "$$d"*.act | grep -v "/$$n.act$$" | grep -v "/\._") \
			-o $(PM_PROG_BUILD)/$$n.bin > /dev/null || { echo "[FAIL] program $$n doesn't build"; exit 1; }; \
		$(PYTHON) $(PM_IMAGE) extract $(PM_PROG_BUILD)/$$n.bin --base $(PM_PROGRAM_BASE) \
			-o $(PM_PROG_BUILD)/$$n.prg > /dev/null || exit 1; \
		$(PYTHON) $(PM_IMAGE) seal $(PM_PROG_BUILD)/$$n.prg > /dev/null || exit 1; \
		rm -f $(PM_PROG_BUILD)/$$n.bin; \
		for p in $$(sed -nE 's/^[[:space:]]*process[[:space:]]+([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*\(.*/\1/p' $$(ls "$$d"*.act | grep -v "/\._")); do \
			$(PBUILD) --type program --process $$p "$$d$$n.act" $$(ls "$$d"*.act | grep -v "/$$n.act$$" | grep -v "/\._") \
				-o $(PM_PROG_BUILD)/$$n.$$p.bin > /dev/null || { echo "[FAIL] program $$n, process $$p, doesn't build"; exit 1; }; \
			$(PYTHON) $(PM_IMAGE) extract $(PM_PROG_BUILD)/$$n.$$p.bin --base $(PM_PROGRAM_BASE) \
				-o $(PM_PROG_BUILD)/$$n.$$p.prg > /dev/null || exit 1; \
			$(PYTHON) $(PM_IMAGE) seal $(PM_PROG_BUILD)/$$n.$$p.prg > /dev/null || exit 1; \
			rm -f $(PM_PROG_BUILD)/$$n.$$p.bin; \
		done; \
	done
	@for d in $(PM_PROG_SRC)/mod/*/; do \
		[ -d "$$d" ] || continue; n=$$(basename "$$d"); \
		if [ ! -f "$$d$$n.act" ]; then echo "[FAIL] $$d: a mini program's folder needs $$n.act"; exit 1; fi; \
		$(PBUILD) --type module "$$d$$n.act" $$(ls "$$d"*.act | grep -v "/$$n.act$$" | grep -v "/\._") \
			-o $(PM_PROG_BUILD)/mod/$$n.a.bin > /dev/null || { echo "[FAIL] mini program $$n doesn't build"; exit 1; }; \
		$(PBUILD) build/$$n.asm -D PmModuleBuildBase=$(PM_MODULE_BASE_B) \
			-o $(PM_PROG_BUILD)/mod/$$n.b.bin > /dev/null || exit 1; \
		$(PYTHON) $(PM_IMAGE) link $(PM_PROG_BUILD)/mod/$$n.a.bin $(PM_PROG_BUILD)/mod/$$n.b.bin \
			--bases $(PM_PROGRAM_BASE) $(PM_MODULE_BASE_B) -o $(PM_PROG_BUILD)/mod/$$n.mod > /dev/null || exit 1; \
		rm -f $(PM_PROG_BUILD)/mod/$$n.a.bin $(PM_PROG_BUILD)/mod/$$n.b.bin; \
	done

# Phase 8, step 4: each process's window (PM-663 to 666). window_test.py
# boots the boot tree to the shell through a relay that plays the person at
# the windows. Skipped without THINSRV, or with a thinsrv that has no
# terminal (THINS_CAP_CONSOLE).
test-particleman-window: particleman-firmware particleman-boot-tree
	@echo "----------------------------------------------------------------"
	@echo "Testing: each process's window on thinsrv (expect: each window's lines)"
	@$(PYTHON) $(PM_SHELL_TEST_DIR)/window_test.py $(PSIM) $(PM_KERNEL_TEST_DIR)/kernel_thinsrv.json \
		$(PM_TREE_DIR) $(PM_BUILD_DIR)/window "$(THINSRV)" \
		|| { echo "[FAIL] ParticleMan windows"; exit 1; }
	@$(DOT_CLEAN_CMD)

# Every standard program builds, and its image checks out
test-particleman-programs: particleman-programs
	@echo "----------------------------------------------------------------"
	@echo "Testing: the standard programs (expect: each one's image checks out)"
	@for f in $(PM_PROG_BUILD)/*.prg $(PM_PROG_BUILD)/mod/*.mod $(PM_PROG_BUILD)/lib/*.mod; do \
		[ -f "$$f" ] || continue; \
		$(PYTHON) $(PM_IMAGE) check "$$f" > /dev/null || { echo "[FAIL] $$f"; exit 1; }; \
		echo "  $$f"; \
	done
	@echo "[PASS] ParticleMan standard programs"

# Phase 11: the standard programs at the shell, the boot tree served by a
# real thinsrv with text files for them (apps/particleman/shell/programs_test.py):
# each command, what it prints, and how it ends. Without THINSRV it is
# skipped, and passes.
test-particleman-prog-run: particleman-firmware particleman-boot-tree
	@echo "----------------------------------------------------------------"
	@echo "Testing: the standard programs at the shell (expect: each command's lines)"
	@$(PYTHON) $(PM_SHELL_TEST_DIR)/programs_test.py $(PSIM) $(PM_KERNEL_TEST_DIR)/kernel_thinsrv.json \
		$(PM_TREE_DIR) $(PM_BUILD_DIR)/prog_run "$(THINSRV)" || { echo "[FAIL] ParticleMan standard programs at the shell"; exit 1; }
	@if [ -n "$(THINSRV)" ]; then echo "[PASS] ParticleMan standard programs at the shell"; \
	else echo "[SKIP] ParticleMan standard programs at the shell: give THINSRV=<path to thinsrv> to run it"; fi
	@$(DOT_CLEAN_CMD)

# The boot tree: the OS in os/, the standard programs in prog/ and prog/mod/,
# and the test programs in test/ (PM-662), to run by path in the sim. Then
# firmware/particleman/boot/files (checked in: files that ship) and
# PM_BOOT_FILES (a folder of your own, set in local.mk) are copied over it
# as they are, folders and all; a file there replaces one of the same path
# (programs.md, "Adding files to the boot tree").
PM_BOOT_SHIPPED := firmware/particleman/boot/files
# The manual's pages (PM-703): runoff sources, copied to /boot/doc for man
PM_DOC_SRC := apps/particleman/doc
particleman-boot-tree: particleman-shell particleman-tasks-programs particleman-programs $(PM_KILL_BUILD_DIR)/prog_kill.prg
	@rm -rf $(PM_TREE_DIR)
	@mkdir -p $(PM_TREE_DIR)/os $(PM_TREE_DIR)/prog/mod $(PM_TREE_DIR)/test
	@cp $(PM_SHELL_BUILD_DIR)/PARTICLE.OS $(PM_TREE_DIR)/PARTICLE.OS
	@cp $(PM_SHELL_BUILD_DIR)/shell.mod $(PM_SHELL_BUILD_DIR)/ram.mod $(PM_TREE_DIR)/os/
	@cp firmware/particleman/boot/boot.cfg firmware/particleman/boot/boot.do $(PM_TREE_DIR)/os/
	@for f in $(PM_PROG_BUILD)/*.prg; do [ -f "$$f" ] && cp "$$f" $(PM_TREE_DIR)/prog/; done; true
	@for f in $(PM_PROG_BUILD)/mod/*.mod; do [ -f "$$f" ] && cp "$$f" $(PM_TREE_DIR)/prog/mod/; done; true
	@mkdir -p $(PM_TREE_DIR)/lib
	@for f in $(PM_PROG_BUILD)/lib/*.mod; do [ -f "$$f" ] && cp "$$f" $(PM_TREE_DIR)/lib/; done; true
	@mkdir -p $(PM_TREE_DIR)/doc
	@for f in $(PM_DOC_SRC)/*.rof; do case "$$f" in */._*) ;; *) [ -f "$$f" ] && cp "$$f" $(PM_TREE_DIR)/doc/;; esac; done; true
	@cp $(PM_KILL_BUILD_DIR)/prog_kill.prg $(PM_TASKS_BUILD_DIR)/prog_child.prg $(PM_SHELL_BUILD_DIR)/prog_cat.prg $(PM_TREE_DIR)/test/
	@cp $(PM_SHELL_BUILD_DIR)/prog_spawn.prg $(PM_SHELL_BUILD_DIR)/prog_spawn.talker.prg $(PM_TREE_DIR)/test/
	@cp $(PM_TASKS_BUILD_DIR)/mod_task.mod $(PM_TASKS_BUILD_DIR)/mod_child.mod $(PM_TREE_DIR)/test/
	@cp -R $(PM_BOOT_SHIPPED)/. $(PM_TREE_DIR)/
	@if [ -n "$(PM_BOOT_FILES)" ]; then \
		if [ ! -d "$(PM_BOOT_FILES)" ]; then echo "PM_BOOT_FILES: $(PM_BOOT_FILES) isn't a folder"; exit 1; fi; \
		cp -R "$(PM_BOOT_FILES)/." $(PM_TREE_DIR)/; \
		echo "Your files: $(PM_BOOT_FILES), copied into the boot tree"; \
	fi
	@echo "The boot tree: $(PM_TREE_DIR)"

# ParticleMan in psim, booting to the shell, by hand: thinsrv serves the
# boot tree; sim.py types StubOS's commands, then passes your keys to the
# console as they are pressed (Ctrl-C and Ctrl-\ to the kernel, Ctrl-] stops
# psim). STUBOS="set console=thinsrv" adds commands typed before the boot.
particleman-sim: particleman-firmware particleman-boot-tree
	@if [ -z "$(THINSRV)" ]; then echo "Give THINSRV=<path to thinsrv>, or set it in local.mk"; exit 1; fi
	@PM_PSIM_ARGS="$(PM_PSIM_ARGS)" $(PYTHON) $(PM_SHELL_TEST_DIR)/sim.py $(PSIM) $(PM_KERNEL_TEST_DIR)/kernel_thinsrv.json \
		$(PM_TREE_DIR) $(PM_BUILD_DIR)/sim_thinsrv "$(THINSRV)" $(if $(STUBOS),"$(STUBOS)")

test-particleman: test-particleman-abi test-particleman-stub test-particleman-modules test-particleman-libraries test-particleman-imports test-particleman-drivers test-particleman-psim test-particleman-os test-particleman-stubos test-particleman-factory-mac test-particleman-boot test-particleman-kernel test-particleman-files test-particleman-console test-particleman-load test-particleman-kill test-particleman-run test-particleman-tasks test-particleman-tree test-particleman-shell test-particleman-programs test-particleman-prog-run test-particleman-window

# The assembly the compiler writes for apps/bench, by default (no --type): run it
# before and after a compiler change and compare the two folders with diff -r,
# to see what changed (since OPT-1 a report, not a gate: bench-action is).
particleman-bench-asm: $(ACTION_BIN)
	@mkdir -p $(PM_BENCH_OUT)
	@for f in apps/bench/*.act; do \
		$(ACTION_BIN) "$$f" -o "$(PM_BENCH_OUT)/$$(basename "$$f" .act).asm" || exit 1; \
	done
	@echo "Wrote the assembly of $$(ls apps/bench/*.act | wc -l | tr -d ' ') benchmarks to $(PM_BENCH_OUT)"

# Road to fast Action (step 0; OPT-1): the Action benchmarks in psim, their
# results (R1) as recorded in apps/bench/action_bench.json and their cycles no
# more than recorded; the hand-written ceilings (apps/bench/hand) beside them.
# BENCH_UPDATE=1 records this run's cycles, after a step that made them fewer.
bench-action: $(ACTION_BIN) $(PASM_BIN) $(PSIM)
	@$(PYTHON) apps/bench/bench_action.py $(PBUILD) $(PASM_BIN) $(PSIM) $(if $(filter 1,$(BENCH_UPDATE)),--update)

# ---------------------------------------------------------------------------
# Phase 10: ParticleMan's system on chip (hdl/particleman; boards.md). Step 1
# (PM-690): core 0 and three workers on the ring, on block RAM, running the
# kernel test (test-particleman-kernel's core0.bin: StubOS booting the kernel
# with prog_hello and prog_bg built in). No change to hdl/particle (working
# rules, rule 6).
# ---------------------------------------------------------------------------
PM_HDL_DIR      := hdl/particleman
PM_PANO_BLD     := $(PANO_BLD)/particleman
PM_PANO_FILES    = $(foreach c,0 2 3 4,$(foreach b,0 1,$(PM_PANO_BLD)/core$(c)_mem_bank$(b).hex))
# The I/O core's, when the design has it (PM_PANO_IO, the PHY out of reset)
PM_PANO_IO_FILES = $(if $(filter reset,$(PM_PANO_PHY))$(filter 0,$(PM_PANO_IO)),,$(foreach b,0 1,$(PM_PANO_BLD)/core1_mem_bank$(b).hex))
PM_HDL_SIM_DIR  := $(PM_BUILD_DIR)/hdl_sim
VERILATOR       ?= verilator

# The Pano G2's bitstream, built in the ISE VM like parcore-pano (panog2.md);
# make pano-prog loads it, make pano-term shows the console. PM_PANO_TRACE=1:
# the kernel prints its bring-up traces (BoardTrace)
PM_PANO_TRACE ?= 0
PM_PANO_CORE0 := $(if $(filter 0,$(PM_PANO_TRACE)),$(PM_KERNEL_BUILD_DIR)/core0.bin,$(PM_PANO_BLD)/trace/core0.bin)
# The board is PM_BOARD (above). PM_PANO_PHY=reset keeps the PHY in reset,
# the system on the clock pin's 25 MHz (step 1); otherwise the PHY leaves
# reset and a PLL makes the system's clock from its 125 MHz.
PM_PANO_PHY  ?= out
# PM_PANO_IO=0 builds without the I/O core and the MAC (step 2's first part)
PM_PANO_IO   ?= 1
PM_PANO_NAME := particleman_$(PM_BOARD)
# The ISE build of a ParticleMan design: as the main Makefile's pano_build,
# with the board's constraints (particleman_board.ucf, written beside the
# design: its pins, and its clock constrained 1.25 times faster for margin,
# PM-693). $(1) the design, $(2) where its .v and .ucf are, $(3) the top
# module, $(4) other files the build needs.
define pm_pano_build
	@mkdir -p $(PANO_BLD)
	@$(PANO_SSH) "mkdir -p $(PANO_DIR)/$(1)"
	@scp -q $(2)/$(1).v $(2)/particleman_board.ucf $(PANO_SRC)/ise_build.sh $(4) $(PANO_HOST):$(PANO_DIR)/$(1)/
	@echo "==> Building $(1) for $(PANO_PART) in $(PANO_HOST):$(PANO_DIR)/$(1) (particleman_board.ucf)"
	@$(PANO_SSH) "cd $(PANO_DIR)/$(1) && $(PANO_ENV) PANO_GENERICS='' PANO_TOP_MODULE='$(3)' bash ise_build.sh $(1) $(PANO_PART) particleman_board.ucf $(1).v"
	@scp -q $(foreach f,.bit .syr _map.mrp .par .twr,$(PANO_HOST):$(PANO_DIR)/$(1)/$(1)$(f)) $(PANO_BLD)/
	@echo "$(PANO_BLD)/$(1).bit" > $(PANO_LAST)
	@echo "==> Bitstream: $(PANO_BLD)/$(1).bit (reports beside it); make pano-prog loads it"
endef

particleman-pano: test-particleman-kernel particleman-firmware
	@command -v $(SV2V) > /dev/null || { echo "[FAIL] $(SV2V) not found: install it (macOS: brew install sv2v), or give SV2V=..."; exit 1; }
	@mkdir -p $(PM_PANO_BLD)
	@if [ "$(PM_PANO_TRACE)" != 0 ]; then \
		mkdir -p $(PM_PANO_BLD)/trace && \
		$(PBUILD) --type os -D BoardTrace=1 $(PM_KERNEL_DIR)/kernel.act $(PM_KERNEL_DIR)/kernel_hw.asm \
			$(PM_KERNEL_BUILD_DIR)/boot_program.act $(PM_KERNEL_BUILD_DIR)/boot_background.act \
			-o $(PM_PANO_BLD)/trace/kernel.bin > /dev/null && \
		$(PYTHON) $(PM_IMAGE) extract $(PM_PANO_BLD)/trace/kernel.bin --base $(PM_BOOT_POINT) \
			-o $(PM_PANO_BLD)/trace/KERNEL.OS > /dev/null && \
		$(PYTHON) $(PM_IMAGE) seal $(PM_PANO_BLD)/trace/KERNEL.OS > /dev/null && \
		cat $(PM_BUILD_DIR)/stubos_bootmem.bin $(PM_PANO_BLD)/trace/KERNEL.OS > $(PM_PANO_BLD)/trace/core0.bin && \
		echo "==> The kernel with its bring-up traces (PM_PANO_TRACE=1)" || exit 1; \
	fi
	@cd $(PM_HDL_DIR) && $(DART) run bin/generate_particleman_panog2.dart \
		--core0 ../../$(PM_PANO_CORE0) --worker ../../$(PM_STUB_BIN) \
		--out ../../$(PM_PANO_BLD) --clock-hz $(PANO_CLOCK_HZ) --baud $(PANO_BAUD) \
		--board $(PM_BOARD) $(if $(filter reset,$(PM_PANO_PHY)),--phy-reset,$(if $(filter 0,$(PM_PANO_IO)),,--io ../../$(PM_IO_NET_BIN))) \
		$(if $(filter 0,$(PM_PANO_TRACE)),,--debug-counters)
	@echo "==> sv2v: $(PM_PANO_BLD)/particleman_core.v"
	@$(SV2V) $(PM_PANO_BLD)/particleman_core.sv > $(PM_PANO_BLD)/particleman_core.v
	@cat $(PM_PANO_BLD)/particleman_board.v $(PM_PANO_BLD)/particleman_core.v > $(PM_PANO_BLD)/$(PM_PANO_NAME).v
	@# The VM's shared folder can keep the last build's xst and _ngo busy
	@# ("Text file busy"), so the last build's folder is moved aside first
	@$(PANO_SSH) "cd $(PANO_DIR) 2> /dev/null && if [ -d $(PM_PANO_NAME) ]; then mv $(PM_PANO_NAME) stale_$(PM_PANO_NAME)_$$(date +%s); fi; true"
	$(call pm_pano_build,$(PM_PANO_NAME),$(PM_PANO_BLD),particleman_board,$(PM_PANO_FILES) $(PM_PANO_IO_FILES))
	@echo "    ParticleMan, the kernel test, at $(PANO_CLOCK_HZ) Hz; console at $(PANO_BAUD) baud"

# The kernel test on the hardware: the same design at 1 MHz (StubOS's
# countdown short, as in psim's kernel.json), its console at 100,000 baud,
# in Verilator with sim/tb_particleman.cpp. Skipped without Verilator.
PM_HDL_LINES := "StubOS for ParticleMan" "Booting PARTICLE.OS from mem" "ParticleMan Kernel" \
	"hello from worker 2" "args: prog_hello one two" "worker 3: exit 0x00000007" \
	"type a line" "read: typed by hand" "worker 2: exit 0x0000002A" "every program has ended"
test-particleman-hdl: test-particleman-kernel particleman-firmware
	@echo "----------------------------------------------------------------"
	@echo "Testing: the kernel test on ParticleMan's hardware, in Verilator (expect: the console lines)"
	@if ! command -v $(VERILATOR) > /dev/null; then \
		echo "[SKIP] ParticleMan hardware: no $(VERILATOR) (it is in OSS CAD Suite; or give VERILATOR=...)"; exit 0; fi; \
	mkdir -p $(PM_HDL_SIM_DIR) && \
	(cd $(PM_HDL_DIR) && $(DART) run bin/generate_particleman_panog2.dart --sim \
		--core0 ../../$(PM_KERNEL_BUILD_DIR)/core0.bin --worker ../../$(PM_STUB_BIN) --io ../../$(PM_IO_NET_BIN) \
		--out ../../$(PM_HDL_SIM_DIR) --clock-hz 1000000 --baud 100000) && \
	(cd $(PM_HDL_SIM_DIR) && $(VERILATOR) --cc --exe --build -j 4 -O3 -Wno-fatal --top-module particleman_top \
		particleman_core.sv $(CURDIR)/$(PM_HDL_DIR)/sim/tb_particleman.cpp -o tb > verilator.log 2>&1) \
		|| { echo "[FAIL] Verilator didn't build it: $(PM_HDL_SIM_DIR)/verilator.log"; exit 1; }; \
	(cd $(PM_HDL_SIM_DIR) && ./obj_dir/tb --divisor 10 --cycles 40000000 --until "every program has ended" \
		--input-after "type a line" --input 'typed by hand\n') | tee $(PM_HDL_SIM_DIR)/console.txt; \
	for l in $(PM_HDL_LINES); do \
		grep -qF "$$l" $(PM_HDL_SIM_DIR)/console.txt || { echo "[FAIL] ParticleMan hardware: no \"$$l\""; exit 1; }; \
	done; \
	echo "[PASS] ParticleMan hardware"

# hdl/particleman's own tests (dart test)
test-particleman-hdl-unit:
	@cd $(PM_HDL_DIR) && $(DART) test
