ODIN    ?= odin
VET     := -vet -strict-style -vet-tabs -vet-style -disallow-do
ONLY    ?=
TESTS   := $(VET) -define:ODIN_TEST_FANCY=false $(if $(ONLY),-define:ODIN_TEST_NAMES=$(ONLY))

.PHONY: unit integration clean

bin:
	mkdir -p bin

unit: | bin
	$(ODIN) test tests/unit $(TESTS) -debug -out:bin/unit

integration: | bin
	$(ODIN) test tests/integration $(TESTS) -debug -out:bin/integration

clean:
	rm -rf bin
