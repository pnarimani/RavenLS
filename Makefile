ODIN    ?= odin
VET     := -vet -strict-style -vet-tabs -vet-style -disallow-do
PART    ?=
ONLY    ?= $(if $(PART),$(shell tests/part.sh integration $(PART)))
TESTS   := $(VET) -debug -define:ODIN_TEST_FANCY=false $(if $(ONLY),-define:ODIN_TEST_NAMES=$(ONLY))

LIBRARY_TESTS := integration_tests.formatting_the_libraries_changes_no_meaning_and_settles_at_once,integration_tests.every_style_keeps_the_meaning_of_the_libraries_and_settles_at_once,integration_tests.every_shape_of_a_library_file_survives_formatting,integration_tests.formatting_code_that_breaks_off_keeps_every_word,integration_tests.formatting_untidy_code_changes_no_meaning

ifeq ($(shell uname),Darwin)
ASAN_STUB := bin/asan_version.o
ASAN_LINK := -extra-linker-flags:$(CURDIR)/$(ASAN_STUB)
SYMBOLIZER := $(lastword $(shell command -v llvm-symbolizer) $(wildcard /usr/local/opt/llvm*/bin/llvm-symbolizer /opt/homebrew/opt/llvm*/bin/llvm-symbolizer))
endif

ifeq ($(shell uname),Darwin)
RELEASE_TARGET := -minimum-os-version:11.0.0
endif

PLATFORM  := $(shell editors/platform.sh 2>/dev/null)
PLATFORMS ?= $(PLATFORM)
SERVERS   := $(if $(PREBUILT),,host-server)

comma := ,
define check_test_names
	$(if $(PART),,@for name in $(subst $(comma), ,$(ONLY)); do \
		grep -rqE "^[[:space:]]*$${name##*.} ::" tests/$(1) || { echo "tests/$(1) has no test called $$name"; exit 1; }; \
	done)
endef

.PHONY: all debug release host-server package-test spall bench-spall trace-report check-references unit integration e2e test libraries asan asan-probe asan-unit asan-integration asan-e2e tsan tsan-unit tsan-integration tsan-e2e bench bench-test semantics editors canned-server nvim-test vscode-test vsix jetbrains-test jetbrains-zip clean

all: debug test asan tsan bench

test: unit integration e2e bench-test

bin:
	mkdir -p bin

debug: | bin
	$(ODIN) build src $(VET) -debug -out:bin/ravenls-debug

release: | bin
	$(ODIN) build src $(VET) -o:speed $(RELEASE_TARGET) -out:bin/ravenls

spall: | bin
	$(ODIN) build src $(VET) -o:speed -define:SPALL=true -out:bin/ravenls-spall

bench-spall: | bin
	$(ODIN) build bench $(VET) -o:speed -define:SPALL=true -out:bin/bench-spall

trace-report: | bin
	$(ODIN) build tools/trace_report $(VET) -o:speed -out:bin/trace-report

check-references:
	@! grep -rnE 'syntax\.retain\(' src/features src/refactor src/request src/usages || { echo "code that answers a request takes no references: use request.keep or request.adopt"; exit 1; }

unit: check-references | bin
	$(call check_test_names,unit)
	$(ODIN) test tests/unit $(TESTS) -out:bin/unit

integration: | bin
	$(call check_test_names,integration)
	$(ODIN) test tests/integration $(TESTS) -out:bin/integration

libraries: | bin
	$(ODIN) test tests/integration $(VET) -o:speed -define:ODIN_TEST_FANCY=false -define:LIBRARY_STEP=1 -define:ODIN_TEST_NAMES=$(LIBRARY_TESTS) -out:bin/libraries

e2e: release
	$(call check_test_names,e2e)
	$(ODIN) build tests/probes/echo_server $(VET) -o:speed -out:bin/echo-server
	$(ODIN) test tests/e2e $(TESTS) -out:bin/e2e

asan: asan-unit asan-integration asan-e2e

asan-probe: $(ASAN_STUB) | bin
	$(ODIN) build tests/probes/stale_read $(VET) -debug -sanitize:address $(ASAN_LINK) -out:bin/stale-read
	ASAN_OPTIONS=symbolize=0 bin/stale-read 2>&1 | grep -q "use-after-poison"

asan-unit: asan-probe
	$(ODIN) test tests/unit $(TESTS) -sanitize:address $(ASAN_LINK) -out:bin/unit-asan

asan-integration: asan-probe
	$(ODIN) test tests/integration $(TESTS) -sanitize:address $(ASAN_LINK) -out:bin/integration-asan

asan-e2e: asan-probe
	$(ODIN) build src $(VET) -debug -sanitize:address $(ASAN_LINK) -out:bin/ravenls-asan
	$(ODIN) build tests/probes/echo_server $(VET) -debug -sanitize:address $(ASAN_LINK) -out:bin/echo-server-asan
	RAVENLS_BINARY=bin/ravenls-asan ECHO_SERVER_BINARY=bin/echo-server-asan $(ODIN) test tests/e2e $(TESTS) -out:bin/e2e-asan

tsan: tsan-unit tsan-integration tsan-e2e

tsan-unit tsan-integration tsan-e2e: export TSAN_OPTIONS := suppressions=$(CURDIR)/tests/tsan_suppressions.txt$(addprefix :external_symbolizer_path=,$(SYMBOLIZER))

tsan-unit: | bin
	ODIN_ROOT=$$($(ODIN) root) $(ODIN) test tests/unit $(TESTS) -sanitize:thread -out:bin/unit-tsan

tsan-integration: | bin
	ODIN_ROOT=$$($(ODIN) root) $(ODIN) test tests/integration $(TESTS) -sanitize:thread -out:bin/integration-tsan

tsan-e2e: | bin
	$(ODIN) build src $(VET) -debug -sanitize:thread -out:bin/ravenls-tsan
	$(ODIN) build tests/probes/echo_server $(VET) -debug -sanitize:thread -out:bin/echo-server-tsan
	RAVENLS_BINARY=bin/ravenls-tsan ECHO_SERVER_BINARY=bin/echo-server-tsan $(ODIN) test tests/e2e $(TESTS) -out:bin/e2e-tsan

bench-test: | bin
	$(ODIN) test bench $(VET) -debug -define:ODIN_TEST_FANCY=false -define:ODIN_TEST_THREADS=1 -out:bin/bench-test

bench: | bin
	$(ODIN) build bench $(VET) -o:speed -out:bin/bench
	bin/bench '$(ONLY)'

editors: nvim-test vscode-test vsix jetbrains-test jetbrains-zip package-test

package-test: vsix jetbrains-zip
	editors/tests/package_test.sh

host-server: release
	mkdir -p bin/servers/$(PLATFORM)
	cp bin/ravenls bin/servers/$(PLATFORM)/ravenls

canned-server: | bin
	$(ODIN) build editors/tests/canned_server $(VET) -out:bin/canned-server

nvim-test: release canned-server
	editors/tests/run_test.sh $(CURDIR)/bin/canned-server
	editors/tests/run.sh nvim bin/canned-server canned
	editors/tests/run.sh nvim bin/ravenls

ifneq ($(shell command -v npm),)
VSCODE := editors/vscode
VSCODE_PACKAGES := $(VSCODE)/node_modules/.package-lock.json

$(VSCODE_PACKAGES): $(VSCODE)/package-lock.json
	npm ci --prefix $(VSCODE) --ignore-scripts --no-audit --no-fund
	touch $@

vscode-test: host-server canned-server $(VSCODE_PACKAGES)
	mkdir -p $(VSCODE)/server && cp bin/ravenls $(VSCODE)/server/ravenls
	cd $(VSCODE) && npm run check && npm run unit && npm run build && npm run build-tests
	editors/tests/copy_test.sh
	editors/tests/run.sh vscode bin/canned-server canned
	editors/tests/run.sh vscode bin/canned-server untrusted
	editors/tests/run.sh vscode bin/ravenls

vsix: $(VSCODE_PACKAGES) $(SERVERS) | bin
	cp LICENSE $(VSCODE)/LICENSE
	for platform in $(PLATFORMS); do \
		rm -rf $(VSCODE)/server && \
		mkdir -p $(VSCODE)/server && \
		cp bin/servers/$$platform/ravenls $(VSCODE)/server/ravenls && \
		chmod +x $(VSCODE)/server/ravenls && \
		(cd $(VSCODE) && npm run package -- --target $$platform --out $(CURDIR)/bin/ravenls-$$platform.vsix) || exit 1; \
	done
	rm -rf $(VSCODE)/server
else
vscode-test vsix:
	@echo "SKIPPED: npm is not installed, so the VS Code extension was neither built nor tested"
endif

jetbrains-test: host-server canned-server
	editors/jetbrains/make.sh test

jetbrains-zip: $(SERVERS) | bin
	editors/jetbrains/make.sh zip

LIBRARIES = $(shell cd "$$($(ODIN) root)" && find base/sanitizer core vendor -name '*.odin' ! -path '*/tests/*' | sed 's|/[^/]*$$||;s|/|:|' | sort -u)
PACKAGES ?= $(LIBRARIES)

semantics: | bin
	$(ODIN) build tests/probes/compare_semantics $(VET) -o:speed -out:bin/compare-semantics
	bin/compare-semantics $(if $(TARGET),-target:$(TARGET)) $(PACKAGES)

ifdef ASAN_STUB
$(ASAN_STUB): | bin
	echo 'void __asan_version_mismatch_check_v8(void) {}' | clang -x c -c - -o $@
endif

clean:
	rm -rf bin
