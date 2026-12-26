package sema

import "../trace"
import "../workspace"
import "base:runtime"
import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"

Compiler_Constant :: enum u8 {
	None,
	ODIN_ARCH,
	ODIN_ARCH_STRING,
	ODIN_BUILD_MODE,
	ODIN_BUILD_PROJECT_NAME,
	ODIN_COMPILE_TIMESTAMP,
	ODIN_DEBUG,
	ODIN_DEFAULT_CALLING_CONVENTION,
	ODIN_DEFAULT_TO_NIL_ALLOCATOR,
	ODIN_DEFAULT_TO_PANIC_ALLOCATOR,
	ODIN_DISABLE_ASSERT,
	ODIN_ENDIAN,
	ODIN_ENDIAN_STRING,
	ODIN_ERROR_POS_STYLE,
	ODIN_FOREIGN_ERROR_PROCEDURES,
	ODIN_MICROARCH_STRING,
	ODIN_MINIMUM_OS_VERSION,
	ODIN_NO_BOUNDS_CHECK,
	ODIN_NO_CRT,
	ODIN_NO_ENTRY_POINT,
	ODIN_NO_RTTI,
	ODIN_NO_TYPE_ASSERT,
	ODIN_OPTIMIZATION_MODE,
	ODIN_OS,
	ODIN_OS_STRING,
	ODIN_PLATFORM_SUBTARGET,
	ODIN_ROOT,
	ODIN_SANITIZER_FLAGS,
	ODIN_TEST,
	ODIN_USE_SEPARATE_MODULES,
	ODIN_VALGRIND_SUPPORT,
	ODIN_VENDOR,
	ODIN_VERSION,
	ODIN_VERSION_HASH,
	ODIN_WINDOWS_SUBSYSTEM,
	ODIN_WINDOWS_SUBSYSTEM_STRING,
	__ODIN_LLVM_F16_SUPPORTED,
	__ODIN_INTERNAL_BY_REFERENCE,
}

@(private = "file")
Hidden_Enum :: struct {
	name:   string,
	first:  int,
	base:   Basic_Kind,
	values: []string,
}

@(private = "file", rodata)
OS_TYPE := Hidden_Enum{"Odin_OS_Type", 0, .Int, {"Unknown", "Windows", "Darwin", "Linux", "FreeBSD", "OpenBSD", "NetBSD", "WASI", "JS", "Orca", "UEFI", "Freestanding"}}

@(private = "file", rodata)
ARCH_TYPE := Hidden_Enum{"Odin_Arch_Type", 0, .Int, {"Unknown", "amd64", "i386", "arm32", "arm64", "wasm32", "wasm64p32", "riscv64"}}

@(private = "file", rodata)
BUILD_MODE_TYPE := Hidden_Enum{"Odin_Build_Mode_Type", 0, .Int, {"Executable", "Dynamic", "Static", "Object", "Assembly", "LLVM_IR"}}

@(private = "file", rodata)
ENDIAN_TYPE := Hidden_Enum{"Odin_Endian_Type", 0, .Int, {"Little", "Big"}}

@(private = "file", rodata)
SUBTARGET_TYPE := Hidden_Enum{"Odin_Platform_Subtarget_Type", 0, .Int, {"Default", "iPhone", "iPhoneSimulator", "Android", "Playdate"}}

@(private = "file", rodata)
SANITIZER_TYPE := Hidden_Enum{"Odin_Sanitizer_Flag", 0, .Int, {"Address", "Memory", "Thread"}}

@(private = "file", rodata)
OPTIMIZATION_TYPE := Hidden_Enum{"Odin_Optimization_Mode", -1, .Int, {"None", "Minimal", "Size", "Speed", "Aggressive"}}

@(private = "file", rodata)
ERROR_STYLE_TYPE := Hidden_Enum{"Odin_Error_Pos_Style_Type", 0, .Int, {"Default", "Unix"}}

@(private = "file", rodata)
SUBSYSTEM_TYPE := Hidden_Enum {
	"Odin_Windows_Subsystem_Type",
	0,
	.Int,
	{
		"Unknown",
		"Boot_Application",
		"Console",
		"EFI_Application",
		"EFI_Boot_Service_Driver",
		"EFI_Rom",
		"EFI_Runtime_Driver",
		"Native",
		"Posix",
		"Windows",
		"Windows_CE",
	},
}

@(private = "file", rodata)
CONVENTION_TYPE := Hidden_Enum {
	"Odin_Calling_Convention",
	0,
	.U8,
	{
		"Invalid",
		"Odin",
		"Contextless",
		"CDecl",
		"Std_Call",
		"Fast_Call",
		"None",
		"Naked",
		"_",
		"Win64",
		"SysV",
		"PreserveNone",
		"PreserveMost",
		"PreserveAll",
		"Vector_Call",
		"COM",
	},
}

@(private)
declare_universe :: proc(c: ^Program) {
	trace.zone("sema: declare universe")
	context.allocator = c.allocator
	c.universe = make(map[string]^Symbol, 256)
	for &type in BASIC_TYPES {
		kind := type.variant.(Basic).kind
		if kind == .Invalid || kind >= .Untyped_Bool {
			continue
		}
		declare_universal(c, {name = type.variant.(Basic).name, kind = .Type, type = &type})
	}
	declare_universal(c, {name = "byte", kind = .Type, type = basic(.U8)})
	declare_universal(c, {name = "nil", kind = .Nil, type = basic(.Untyped_Nil)})
	declare_universal(c, {name = "true", kind = .Constant, type = basic(.Untyped_Bool), value = true})
	declare_universal(c, {name = "false", kind = .Constant, type = basic(.Untyped_Bool), value = false})
	for constant in Compiler_Constant {
		if constant != .None {
			type, value := compiler_constant(c, constant)
			declare_universal(c, {name = fmt.aprint(constant), kind = .Constant, type = type, value = value})
		}
	}
	for name, builtin in BUILTIN_NAMES {
		if name != "" {
			declare_universal(c, {name = name, kind = .Builtin, builtin = builtin})
		}
	}
}

@(private = "file")
declare_universal :: proc(c: ^Program, symbol: Symbol) {
	declared := new_clone(symbol, c.allocator)
	declared.state = .Resolved
	c.universe[declared.name] = declared
}

@(private)
find_universal :: proc(c: ^Program, name: string) -> ^Symbol {
	if symbol, is_known := c.universe[name]; is_known {
		return symbol
	}
	package_ := runtime_package(c)
	first := find_package_symbol(c, package_, name)
	if first == nil {
		return nil
	}
	declaration, is_declaration := first.node.derived.(^ast.Value_Decl)
	if !is_declaration {
		return nil
	}
	if _, is_builtin := attribute_value(declaration.attributes[:], "builtin"); is_builtin {
		return first
	}
	return nil
}

@(private = "file")
declare_hidden_enum :: proc(c: ^Program, hidden: Hidden_Enum) -> ^Type {
	symbol := new(Symbol)
	enumeration := new(Type)
	named := new(Type)
	symbol^ = {name = hidden.name, kind = .Type, state = .Resolved, type = named}
	named.variant = Named{symbol = symbol, origin = symbol, base = enumeration}
	values := make([]^Symbol, len(hidden.values))
	for name, i in hidden.values {
		values[i] = new(Symbol)
		values[i]^ = {name = name, kind = .Constant, state = .Resolved, flags = {.Enum_Value}, type = named, value = i128(i + hidden.first), index = i}
	}
	enumeration.variant = Enum{base = basic(hidden.base), values = values}
	return named
}

@(private = "file")
hidden_value :: proc(c: ^Program, hidden: Hidden_Enum, name: string) -> (^Type, Value) {
	type := declare_hidden_enum(c, hidden)
	value := find_enum_value(type, name)
	return type, value.value if value != nil else nil
}

@(private)
pointer_size :: proc(c: ^Program) -> i64 {
	#partial switch c.settings.target.arch {
	case .i386, .arm32, .wasm32, .wasm64p32:
		return 4
	}
	return 8
}

@(private)
int_size :: proc(c: ^Program) -> i64 {
	return 8 if c.settings.target.arch == .wasm64p32 else pointer_size(c)
}

@(private = "file")
compiler_constant :: proc(c: ^Program, constant: Compiler_Constant) -> (^Type, Value) {
	target := c.settings.target
	is_windows := target.os == .Windows
	switch constant {
	case .None:
	case .ODIN_ARCH:
		return hidden_value(c, ARCH_TYPE, fmt.aprint(target.arch))
	case .ODIN_OS:
		return hidden_value(c, OS_TYPE, fmt.aprint(target.os))
	case .ODIN_BUILD_MODE:
		return hidden_value(c, BUILD_MODE_TYPE, "Executable")
	case .ODIN_ENDIAN:
		return hidden_value(c, ENDIAN_TYPE, "Little")
	case .ODIN_PLATFORM_SUBTARGET:
		return hidden_value(c, SUBTARGET_TYPE, fmt.aprint(workspace.subtarget_of(c.settings)))
	case .ODIN_DEFAULT_CALLING_CONVENTION:
		return hidden_value(c, CONVENTION_TYPE, "Odin")
	case .ODIN_OPTIMIZATION_MODE:
		return hidden_value(c, OPTIMIZATION_TYPE, "Minimal")
	case .ODIN_ERROR_POS_STYLE:
		return hidden_value(c, ERROR_STYLE_TYPE, "Default")
	case .ODIN_WINDOWS_SUBSYSTEM:
		return hidden_value(c, SUBSYSTEM_TYPE, "Console" if is_windows else "Unknown")
	case .ODIN_SANITIZER_FLAGS:
		element := declare_hidden_enum(c, SANITIZER_TYPE)
		flags := new(Symbol)
		set := new(Type)
		set.variant = Bit_Set{element = element, underlying = basic(.U32)}
		named := new(Type)
		named.variant = Named{symbol = flags, origin = flags, base = set}
		flags^ = {name = "Odin_Sanitizer_Flags", kind = .Type, state = .Resolved, type = named}
		return named, i128(0)
	case .ODIN_ARCH_STRING:
		return basic(.Untyped_String), fmt.aprint(target.arch)
	case .ODIN_OS_STRING:
		return basic(.Untyped_String), os_text(target.os)
	case .ODIN_ENDIAN_STRING:
		return basic(.Untyped_String), "little"
	case .ODIN_WINDOWS_SUBSYSTEM_STRING:
		return basic(.Untyped_String), "Console" if is_windows else ""
	case .ODIN_VENDOR:
		return basic(.Untyped_String), "odin"
	case .ODIN_ROOT:
		return basic(.Untyped_String), fmt.aprintf("%s/", strings.trim_suffix(c.settings.odin_root, "/"))
	case .ODIN_BUILD_PROJECT_NAME, .ODIN_MICROARCH_STRING, .ODIN_VERSION, .ODIN_VERSION_HASH:
		return basic(.Untyped_String), nil
	case .ODIN_COMPILE_TIMESTAMP:
		return basic(.Untyped_Integer), nil
	case .ODIN_MINIMUM_OS_VERSION:
		return basic(.Untyped_Integer), i128(11_00_00 if target.os == .Darwin else 0)
	case .ODIN_DEBUG:
		return basic(.Untyped_Bool), has_check_flag(c, "-debug")
	case .ODIN_DISABLE_ASSERT:
		return basic(.Untyped_Bool), has_check_flag(c, "-disable-assert")
	case .ODIN_NO_BOUNDS_CHECK:
		return basic(.Untyped_Bool), has_check_flag(c, "-no-bounds-check")
	case .ODIN_NO_TYPE_ASSERT:
		return basic(.Untyped_Bool), has_check_flag(c, "-no-type-assert")
	case .ODIN_DEFAULT_TO_NIL_ALLOCATOR, .ODIN_DEFAULT_TO_PANIC_ALLOCATOR, .ODIN_FOREIGN_ERROR_PROCEDURES, .ODIN_NO_CRT, .ODIN_NO_ENTRY_POINT, .ODIN_NO_RTTI, .ODIN_TEST, .__ODIN_INTERNAL_BY_REFERENCE:
		return basic(.Untyped_Bool), false
	case .ODIN_USE_SEPARATE_MODULES, .__ODIN_LLVM_F16_SUPPORTED:
		return basic(.Untyped_Bool), true
	case .ODIN_VALGRIND_SUPPORT:
		return basic(.Untyped_Bool), target.arch == .amd64 && !is_windows
	}
	return nil, nil
}

@(private)
has_check_flag :: proc(c: ^Program, flag: string) -> bool {
	return slice.contains(c.settings.check_flags, flag)
}

@(private = "file")
os_text :: proc(os: runtime.Odin_OS_Type) -> string {
	#partial switch os {
	case .Windows:
		return "windows"
	case .Darwin:
		return "darwin"
	case .Linux:
		return "linux"
	case .FreeBSD:
		return "freebsd"
	case .OpenBSD:
		return "openbsd"
	case .NetBSD:
		return "netbsd"
	case .WASI:
		return "wasi"
	case .JS:
		return "js"
	case .Orca:
		return "orca"
	case .UEFI:
		return "uefi"
	case .Freestanding:
		return "freestanding"
	}
	return "unknown"
}
