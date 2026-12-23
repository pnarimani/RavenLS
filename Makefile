ODIN    ?= odin
VET     := -vet -strict-style -vet-tabs -vet-style -disallow-do
ONLY    ?=
TESTS   := $(VET) -define:ODIN_TEST_FANCY=false $(if $(ONLY),-define:ODIN_TEST_NAMES=$(ONLY))

.PHONY: debug release e2e unit integration clean

bin:
	mkdir -p bin

debug: | bin
	$(ODIN) build src $(VET) -debug -out:bin/odinls-debug

release: | bin
	$(ODIN) build src $(VET) -o:speed -out:bin/odinls

unit: | bin
	$(ODIN) test tests/unit $(TESTS) -debug -out:bin/unit

integration: | bin
	$(ODIN) test tests/integration $(TESTS) -debug -out:bin/integration

e2e: release
	$(ODIN) test tests/e2e $(TESTS) -debug -out:bin/e2e

clean:
	rm -rf bin
