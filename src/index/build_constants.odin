package index

import "../workspace"
import "core:reflect"
import "core:slice"
import "core:strconv"
import "core:strings"

@(private = "file")
Switch :: struct {
	name: string,
	flag: string,
}

@(private = "file")
SWITCHES :: []Switch {
	{"ODIN_BEDROCK", "-bedrock"},
	{"ODIN_DEBUG", "-debug"},
	{"ODIN_DEFAULT_TO_NIL_ALLOCATOR", "-default-to-nil-allocator"},
	{"ODIN_DEFAULT_TO_PANIC_ALLOCATOR", "-default-to-panic-allocator"},
	{"ODIN_DISABLE_ASSERT", "-disable-assert"},
	{"ODIN_FOREIGN_ERROR_PROCEDURES", "-foreign-error-procedures"},
	{"ODIN_NO_BOUNDS_CHECK", "-no-bounds-check"},
	{"ODIN_NO_CRT", "-no-crt"},
	{"ODIN_NO_RTTI", "-no-rtti"},
	{"ODIN_NO_TYPE_ASSERT", "-no-type-assert"},
	{"ODIN_TEST", ""},
}

@(private)
is_opt_in_flag :: proc(name: string) -> bool {
	switch name {
	case "ODIN_DEBUG", "ODIN_TEST", "ODIN_SANITIZER_FLAGS", "ODIN_OPTIMIZATION_MODE", "ODIN_BUILD_MODE", "ODIN_BUILD_PROJECT_NAME":
		return true
	}
	return false
}

@(private)
is_compiler_constant :: proc(name: string) -> bool {
	return strings.has_prefix(name, "__ODIN_")
}

have_same_constants :: proc(a, b: ^workspace.Settings) -> bool {
	if a.target != b.target || !slice.equal(a.defines, b.defines) || subtarget_of(a) != subtarget_of(b) {
		return false
	}
	for option in SWITCHES {
		if slice.contains(a.check_flags, option.flag) != slice.contains(b.check_flags, option.flag) {
			return false
		}
	}
	return true
}

@(private)
value_of_build_constant :: proc(settings: ^workspace.Settings, name: string) -> Value {
	target := settings.target
	is_wasm := target.arch == .wasm32 || target.arch == .wasm64p32
	switch name {
	case "true":
		return true
	case "false":
		return false
	case "ODIN_OS":
		return Enumerator(reflect.enum_string(target.os))
	case "ODIN_ARCH":
		return Enumerator(reflect.enum_string(target.arch))
	case "ODIN_OS_STRING":
		return strings.to_lower(reflect.enum_string(target.os), context.temp_allocator)
	case "ODIN_ARCH_STRING":
		return reflect.enum_string(target.arch)
	case "ODIN_ENDIAN":
		return Enumerator("Little")
	case "ODIN_ENDIAN_STRING":
		return string("little")
	case "ODIN_VENDOR":
		return string("odin")
	case "ODIN_OPTIMIZATION_MODE":
		return Enumerator("Minimal")
	case "ODIN_BUILD_MODE":
		return Enumerator("Executable")
	case "ODIN_PLATFORM_SUBTARGET":
		return subtarget_of(settings)
	case "ODIN_PLATFORM_SUBTARGET_IOS":
		subtarget := subtarget_of(settings)
		return subtarget == "iPhone" || subtarget == "iPhoneSimulator"
	case "ODIN_USE_SEPARATE_MODULES":
		return !is_wasm
	case "ODIN_VALGRIND_SUPPORT":
		return target.arch == .amd64 && target.os != .Windows
	case "ODIN_DEFAULT_TO_NIL_ALLOCATOR":
		if target.os == .Freestanding {
			return true
		}
	}
	for option in SWITCHES {
		if option.name == name {
			return slice.contains(settings.check_flags, option.flag)
		}
	}
	return nil
}

@(private)
size_of_type :: proc(target: workspace.Target, type: string) -> Value {
	is_wide: bool
	#partial switch target.arch {
	case .amd64, .arm64, .riscv64:
		is_wide = true
	}
	switch type {
	case "rawptr", "uintptr", "cstring":
		return i64(8 if is_wide else 4)
	case "int", "uint":
		return i64(8 if is_wide || target.arch == .wasm64p32 else 4)
	case "bool", "byte":
		return i64(1)
	case "rune":
		return i64(4)
	}
	if !is_predeclared(type) {
		return nil
	}
	digits := strings.trim_left(strings.trim_right(type, "lbe"), "abcdefghijklmnopqrstuvwxyz")
	bits, is_number := strconv.parse_i64_of_base(digits, 10)
	return bits / 8 if is_number else nil
}

@(private = "file")
subtarget_of :: proc(settings: ^workspace.Settings) -> Enumerator {
	return Enumerator(reflect.enum_string(workspace.subtarget_of(settings)))
}
