ODIN    ?= odin
VET     := -vet -strict-style -vet-tabs -vet-style -disallow-do
ONLY    ?=
TESTS   := $(VET) -define:ODIN_TEST_FANCY=false $(if $(ONLY),-define:ODIN_TEST_NAMES=$(ONLY))

.PHONY: unit clean

bin:
	mkdir -p bin

unit: | bin
	$(ODIN) test tests/unit $(TESTS) -debug -out:bin/unit

clean:
	rm -rf bin
