package completion

import "base:runtime"
import "core:reflect"
import "core:slice"
import "core:strings"

@(private = "file", rodata)
CONVENTIONS := []string{"odin", "contextless", "c", "cdecl", "system", "stdcall", "std", "fastcall", "fast", "none", "naked", "win64", "sysv", "vectorcall", "preserve/none", "preserve/most", "preserve/all"}

@(private = "file", rodata)
VISIBILITIES := []string{"file", "package"}

@(private = "file", rodata)
LINKAGES := []string{"strong", "weak", "internal", "link_once"}

@(private = "file", rodata)
OPTIMIZATION_MODES := []string{"none", "favor_size"}

@(private = "file", rodata)
TAGS := []string{"build", "feature", "private", "vet", "lazy", "test", "ignore", "analysis", "no-instrumentation", "build-project-name"}

@(private = "file", rodata)
FEATURES := []string {
	"dynamic-literals",
	"global-context",
	"using-stmt",
	"integer-division-by-zero:trap",
	"integer-division-by-zero:zero",
	"integer-division-by-zero:self",
	"integer-division-by-zero:all-bits",
	"force-type-assert",
}

@(private = "file", rodata)
VETS := []string {
	"unused",
	"unused-variables",
	"unused-imports",
	"unused-procedures",
	"shadowing",
	"using-stmt",
	"using-param",
	"style",
	"semicolon",
	"deprecated",
	"cast",
	"tabs",
	"explicit-allocators",
	"when-shadowing",
	"nil-deref",
	"uninitialized",
	"atomic-access",
}

@(private = "file", rodata)
ANALYSES := []string{"escape", "atomic"}

@(private = "file", rodata)
BUILD_EXTRAS := []string{"ignore", "darwin:ios", "linux:android"}

@(private)
offer_texts :: proc(c: ^Completer) {
	last := len(c.lexemes) - 1
	if kind_at(c, last) == .File_Tag {
		offer_file_tag(c)
		return
	}
	if kind_at(c, last) != .String {
		return
	}
	#partial switch kind_at(c, last - 1) {
	case .Proc:
		add_values(c, CONVENTIONS)
	case .Eq:
		if innermost(c).bracket != .Attribute || kind_at(c, last - 2) != .Ident {
			return
		}
		switch text_of(c, c.lexemes[last - 2]) {
		case "private":
			add_values(c, VISIBILITIES)
		case "linkage":
			add_values(c, LINKAGES)
		case "optimization_mode":
			add_values(c, OPTIMIZATION_MODES)
		case "default_calling_convention":
			add_values(c, CONVENTIONS)
		}
	}
}

@(private = "file")
offer_file_tag :: proc(c: ^Completer) {
	start := c.lexemes[len(c.lexemes) - 1].start
	typed := c.text[start + len("#+"):c.start]
	if typed == "" {
		add_values(c, TAGS)
		return
	}
	words := strings.fields(typed, context.temp_allocator)
	given := make([dynamic]string, context.temp_allocator)
	for word in words[1:] {
		append(&given, strings.trim(word, "!,"))
	}
	switch words[0] {
	case "build":
		add_values(c, BUILD_EXTRAS, given[:])
		add_targets(c, reflect.enum_field_names(runtime.Odin_OS_Type), given[:])
		add_targets(c, reflect.enum_field_names(runtime.Odin_Arch_Type), given[:])
	case "feature":
		add_values(c, FEATURES, given[:])
	case "vet":
		add_values(c, VETS, given[:])
	case "private":
		add_values(c, VISIBILITIES if len(given) == 0 else nil)
	case "analysis":
		add_values(c, ANALYSES, given[:])
	}
}

@(private = "file")
add_targets :: proc(c: ^Completer, names, given: []string) {
	for name in names {
		if lower := strings.to_lower(name); lower != "unknown" && !slice.contains(given, lower) {
			offer(c, {label = lower, kind = .Value})
		}
	}
}

@(private = "file")
add_values :: proc(c: ^Completer, values: []string, given: []string = nil) {
	for value, i in values {
		if !slice.contains(given, value) {
			offer(c, {label = value, kind = .Value, order = i32(i)})
		}
	}
}
