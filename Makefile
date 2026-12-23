ODIN    ?= odin
VET     := -vet -strict-style -vet-tabs -vet-style -disallow-do
ONLY    ?=
TESTS   := $(VET) -debug -define:ODIN_TEST_FANCY=false $(if $(ONLY),-define:ODIN_TEST_NAMES=$(ONLY))

LIBRARY_TESTS := integration_tests.formatting_the_libraries_changes_no_meaning_and_settles_at_once,integration_tests.no_style_changes_the_meaning_of_the_libraries,integration_tests.formatting_code_that_breaks_off_keeps_every_word,integration_tests.formatting_untidy_code_changes_no_meaning

ifeq ($(shell uname),Darwin)
ASAN_STUB := bin/asan_version.o
ASAN_LINK := -extra-linker-flags:$(CURDIR)/$(ASAN_STUB)
endif

comma := ,
define check_test_names
	@for name in $(subst $(comma), ,$(ONLY)); do \
		grep -rqE "^$${name##*.} ::" tests/$(1) || { echo "tests/$(1) has no test called $$name"; exit 1; }; \
	done
endef

.PHONY: all debug release unit integration e2e test libraries asan tsan bench clean

all: debug test asan tsan bench

test: unit integration e2e

bin:
	mkdir -p bin

debug: | bin
	$(ODIN) build src $(VET) -debug -out:bin/odinls-debug

release: | bin
	$(ODIN) build src $(VET) -o:speed -out:bin/odinls

unit: | bin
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

asan: $(ASAN_STUB) | bin
	$(ODIN) build tests/probes/stale_read $(VET) -debug -sanitize:address $(ASAN_LINK) -out:bin/stale-read
	ASAN_OPTIONS=symbolize=0 bin/stale-read 2>&1 | grep -q "use-after-poison"
	$(ODIN) test tests/unit $(TESTS) -sanitize:address $(ASAN_LINK) -out:bin/unit-asan
	$(ODIN) test tests/integration $(TESTS) -sanitize:address $(ASAN_LINK) -out:bin/integration-asan
	$(ODIN) build src $(VET) -debug -sanitize:address $(ASAN_LINK) -out:bin/odinls-asan
	$(ODIN) build tests/probes/echo_server $(VET) -debug -sanitize:address $(ASAN_LINK) -out:bin/echo-server-asan
	ODINLS_BINARY=bin/odinls-asan ECHO_SERVER_BINARY=bin/echo-server-asan $(ODIN) test tests/e2e $(TESTS) -out:bin/e2e-asan

tsan: export TSAN_OPTIONS := suppressions=$(CURDIR)/tests/tsan_suppressions.txt
tsan: | bin
	ODIN_ROOT=$$($(ODIN) root) $(ODIN) test tests/unit $(TESTS) -sanitize:thread -out:bin/unit-tsan
	ODIN_ROOT=$$($(ODIN) root) $(ODIN) test tests/integration $(TESTS) -sanitize:thread -out:bin/integration-tsan
	$(ODIN) build src $(VET) -debug -sanitize:thread -out:bin/odinls-tsan
	$(ODIN) build tests/probes/echo_server $(VET) -debug -sanitize:thread -out:bin/echo-server-tsan
	ODINLS_BINARY=bin/odinls-tsan ECHO_SERVER_BINARY=bin/echo-server-tsan $(ODIN) test tests/e2e $(TESTS) -out:bin/e2e-tsan

bench: | bin
	$(ODIN) build bench $(VET) -o:speed -out:bin/bench
	bin/bench $(ONLY)

ifdef ASAN_STUB
$(ASAN_STUB): | bin
	echo 'void __asan_version_mismatch_check_v8(void) {}' | clang -x c -c - -o $@
endif

clean:
	rm -rf bin
