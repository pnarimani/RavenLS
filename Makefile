ODIN    ?= odin
VET     := -vet -strict-style -vet-tabs -vet-style -disallow-do
ONLY    ?=
TESTS   := $(VET) -debug -define:ODIN_TEST_FANCY=false $(if $(ONLY),-define:ODIN_TEST_NAMES=$(ONLY))

ifeq ($(shell uname),Darwin)
ASAN_STUB := bin/asan_version.o
ASAN_LINK := -extra-linker-flags:$(CURDIR)/$(ASAN_STUB)
endif

.PHONY: all debug release unit integration e2e test asan tsan bench clean

all: debug test asan tsan bench

test: unit integration e2e

bin:
	mkdir -p bin

debug: | bin
	$(ODIN) build src $(VET) -debug -out:bin/odinls-debug

release: | bin
	$(ODIN) build src $(VET) -o:speed -out:bin/odinls

unit: | bin
	$(ODIN) test tests/unit $(TESTS) -out:bin/unit

integration: | bin
	$(ODIN) test tests/integration $(TESTS) -out:bin/integration

e2e: release
	$(ODIN) test tests/e2e $(TESTS) -out:bin/e2e

asan: $(ASAN_STUB) | bin
	$(ODIN) build tests/probes/stale_read $(VET) -debug -sanitize:address $(ASAN_LINK) -out:bin/stale-read
	bin/stale-read 2>&1 | grep -q "use-after-poison"
	$(ODIN) test tests/unit $(TESTS) -sanitize:address $(ASAN_LINK) -out:bin/unit-asan
	$(ODIN) test tests/integration $(TESTS) -sanitize:address $(ASAN_LINK) -out:bin/integration-asan
	$(ODIN) build src $(VET) -debug -sanitize:address $(ASAN_LINK) -out:bin/odinls-asan
	ODINLS_BINARY=bin/odinls-asan $(ODIN) test tests/e2e $(TESTS) -out:bin/e2e-asan

tsan: | bin
	ODIN_ROOT=$$($(ODIN) root) $(ODIN) test tests/unit $(TESTS) -sanitize:thread -out:bin/unit-tsan

bench: | bin
	$(ODIN) build bench $(VET) -o:speed -out:bin/bench
	bin/bench $(ONLY)

ifdef ASAN_STUB
$(ASAN_STUB): | bin
	echo 'void __asan_version_mismatch_check_v8(void) {}' | clang -x c -c - -o $@
endif

clean:
	rm -rf bin
