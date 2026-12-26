package documentation

import "core:strings"

Word_Kind :: enum {
	Keyword,
	Type,
	Directive,
	Attribute,
	File_Tag,
	Feature,
	Vet_Flag,
	Analysis,
	Builtin,
	Intrinsic,
	Struct_Tag,
}

Word :: struct {
	name, text: string,
}

words_of :: proc(kind: Word_Kind) -> []Word {
	switch kind {
	case .Keyword:
		return KEYWORDS
	case .Type:
		return TYPES
	case .Directive:
		return DIRECTIVES
	case .Attribute:
		return ATTRIBUTES
	case .File_Tag:
		return FILE_TAGS
	case .Feature:
		return FEATURES
	case .Vet_Flag:
		return VET_FLAGS
	case .Analysis:
		return ANALYSES
	case .Builtin:
		return BUILTINS
	case .Intrinsic:
		return INTRINSICS
	case .Struct_Tag:
		return STRUCT_TAGS
	}
	return nil
}

explanation_of :: proc(kind: Word_Kind, name: string) -> string {
	for word in words_of(kind) {
		if word.name == name {
			return word.text
		}
	}
	if kind == .Intrinsic {
		best: Word
		for family in INTRINSIC_FAMILIES {
			if strings.has_prefix(name, family.name) && len(family.name) > len(best.name) {
				best = family
			}
		}
		return best.text
	}
	return ""
}

parameters_of_directive :: proc(name: string) -> []string {
	for directive in DIRECTIVE_CALLS {
		if directive.name == name {
			return directive.parameters
		}
	}
	return nil
}

@(private = "file")
Directive_Call :: struct {
	name:       string,
	parameters: []string,
}

@(private = "file")
DIRECTIVE_CALLS := []Directive_Call {
	{"assert", {"condition", `message = ""`}},
	{"caller_expression", {"parameter"}},
	{"config", {"name", "default"}},
	{"defined", {"name"}},
	{"exists", {"path"}},
	{"hash", {"text", "algorithm"}},
	{"load", {"path", "type = []byte"}},
	{"load_directory", {"path"}},
	{"load_hash", {"path", "algorithm"}},
	{"location", {"name"}},
	{"panic", {"message"}},
}

@(private = "file", rodata)
KEYWORDS := []Word {
	{"asm", "Declares a procedure whose body is written in assembly."},
	{"auto_cast", "Converts the expression to the type that is expected here, if a `cast` could do it."},
	{"bit_field", "A record that packs its fields into the bits of one integer. Each field states its width after `|`."},
	{"bit_set", "A set of enum values or of small numbers, stored as one bit each. `+`, `-`, `&`, `~` and `in` work on whole sets."},
	{"break", "Leaves the innermost loop or `switch`, or the one with the given label."},
	{"case", "Begins a branch of a `switch`. Without a value, it is chosen when no other branch fits. Branches do not fall through."},
	{"cast", "Converts a value to the type in parentheses. `cast(T)x` means the same as `T(x)`."},
	{"context", "The implicit context that every procedure with the Odin calling convention receives: allocators, logger, random generator and values of your own. Changes last until the end of the scope and reach the procedures that are called there."},
	{"continue", "Starts the next round of the innermost loop, or of the one with the given label."},
	{"defer", "Runs the statement at the end of the scope, however it is left. Several run in reverse order."},
	{"distinct", "Makes a new type with the same representation. Values do not convert to the original type by themselves."},
	{"do", "Allows a single statement as a body, in place of a block in braces."},
	{"dynamic", "In `[dynamic]T`, an array that grows. It keeps the allocator that it was made with."},
	{"else", "Runs when the condition of the `if` before it is false, or is compiled when that of the `when` is."},
	{"enum", "A type with a fixed list of named values. They count up from zero unless they state a number."},
	{"fallthrough", "Continues with the next branch of the `switch`. It must be the last statement of its branch."},
	{"for", "The only loop. It takes a condition, `init; condition; step`, a range or collection after `in`, or nothing at all."},
	{"foreign", "Declares names that are defined outside of Odin, or imports the library that defines them."},
	{"if", "Runs the block when the condition is true. A statement before the condition declares names for all branches."},
	{"import", "Makes the public names of another package available in this file."},
	{"in", "Tells whether a set holds a value or a map holds a key. In a `for` loop, it stands before what is visited."},
	{"map", "A hash table from keys to values. Reading a missing key gives the zero value; a second result tells whether it was there."},
	{"matrix", "A matrix with fixed numbers of rows and columns, stored column by column. `*` multiplies matrices and vectors."},
	{"nil", "The empty value of pointers, slices, maps, unions and other types that can be without content."},
	{"not_in", "Tells whether a set lacks a value or a map lacks a key."},
	{"or_break", "Unwraps the value, or leaves the loop if the last result is `false` or an error."},
	{"or_continue", "Unwraps the value, or starts the next round of the loop if the last result is `false` or an error."},
	{"or_else", "Uses the value on the right if the last result on the left is `false`."},
	{"or_return", "Unwraps the value, or returns from the procedure with the last result if that is `false` or an error."},
	{"package", "Names the package that this file belongs to. All files of a folder must agree."},
	{"proc", "Declares a procedure, a procedure type, or with braces a group of procedures that are chosen by their arguments."},
	{"return", "Leaves the procedure. Without values, the named results are returned."},
	{"struct", "A record with named fields, laid out in the order in which they are written."},
	{"switch", "Runs the first branch that fits the value. An enum or union must be covered completely, or be marked `#partial`. With `in`, it branches on the type inside a union or `any`."},
	{"transmute", "Reads the bits of a value as another type of the same size, without converting them."},
	{"typeid", "The type of a type: an identifier that can be compared at run time."},
	{"union", "A value of one of the listed types, with a tag that tells which. It is `nil` at first unless it is marked `#no_nil`."},
	{"using", "Makes the members of a value, enum or package available without a prefix. On a struct field, it also lets the outer struct stand for the inner one."},
	{"when", "Chooses code at compile time. The other branches are not checked, and the block opens no scope."},
	{"where", "States conditions on the generic parameters. The procedure or type only fits if they are true at compile time."},
}

@(private = "file", rodata)
TYPES := []Word {
	{"any", "A pointer to a value of any type, together with its `typeid`. It does not own the value."},
	{"b8", "A boolean of 1 byte."},
	{"b16", "A boolean of 2 bytes."},
	{"b32", "A boolean of 4 bytes, as many C libraries use it."},
	{"b64", "A boolean of 8 bytes."},
	{"bool", "`true` or `false`, stored in one byte."},
	{"byte", "Another name for `u8`."},
	{"complex32", "A complex number made of two `f16`."},
	{"complex64", "A complex number made of two `f32`."},
	{"complex128", "A complex number made of two `f64`."},
	{"cstring", "A pointer to text that ends with a zero byte, for C libraries. Finding its length takes a search."},
	{"cstring16", "A pointer to UTF-16 text that ends with a zero, as used by Windows."},
	{"f16", "A floating-point number of 16 bits, with about 3 decimal digits."},
	{"f32", "A floating-point number of 32 bits, with about 7 decimal digits."},
	{"f64", "A floating-point number of 64 bits, with about 15 decimal digits."},
	{"i8", "A signed integer of 8 bits, from -128 to 127."},
	{"i16", "A signed integer of 16 bits, from -32768 to 32767."},
	{"i32", "A signed integer of 32 bits, up to about 2.1 billion."},
	{"i64", "A signed integer of 64 bits."},
	{"i128", "A signed integer of 128 bits."},
	{"int", "A signed integer as wide as a register: 64 bits on 64-bit targets. The default for whole numbers."},
	{"quaternion64", "A quaternion made of four `f16`."},
	{"quaternion128", "A quaternion made of four `f32`."},
	{"quaternion256", "A quaternion made of four `f64`."},
	{"rawptr", "A pointer to data of an unknown type. Other pointers convert to it silently."},
	{"rune", "A Unicode code point, stored in 32 bits."},
	{"string", "A pointer to UTF-8 text and its length in bytes. It does not own the text."},
	{"string16", "A pointer to UTF-16 text and its length in units of 16 bits."},
	{"typeid", "An identifier of a type that can be compared at run time."},
	{"u8", "An unsigned integer of 8 bits, up to 255."},
	{"u16", "An unsigned integer of 16 bits, up to 65535."},
	{"u32", "An unsigned integer of 32 bits, up to about 4.3 billion."},
	{"u64", "An unsigned integer of 64 bits."},
	{"u128", "An unsigned integer of 128 bits."},
	{"uint", "An unsigned integer as wide as a register: 64 bits on 64-bit targets."},
	{"uintptr", "An unsigned integer that can hold a pointer."},
}

@(private = "file", rodata)
DIRECTIVES := []Word {
	{"align", "Sets the alignment of the type in bytes, in place of the one that its fields need."},
	{"align_stack", "Aligns the stack before the assembly template, which it needs for calls."},
	{"all_or_none", "A literal of this struct must set either all fields or none."},
	{"any_int", "The parameter accepts every integer type and converts it."},
	{"assert", "Stops the compilation if the constant condition is false."},
	{"bounds_check", "Checks indices in this statement or procedure, even if the checks are turned off elsewhere."},
	{"branch_location", "In a `defer`, the place in the code where the scope was left."},
	{"by_ptr", "Passes the argument as a pointer to a constant value, as C code expects it."},
	{"c_vararg", "The parameter stands for the variable arguments of a C procedure."},
	{"caller_expression", "As a default value: the text of the call, or of the argument for the given parameter."},
	{"caller_location", "As a default value: the place in the code where the procedure was called."},
	{"clobber", "The assembly template overwrites this register, the flags (`%flags`) or `memory`."},
	{"column_major", "Stores the matrix column by column, which is the default."},
	{"config", "A constant that the command line can set with `-define:NAME=value`. The second argument is its default."},
	{"const", "The argument must be a constant."},
	{"defined", "Tells whether the name exists at this point."},
	{"directory", "The folder of this file, as a constant string."},
	{"exists", "Tells at compile time whether a file exists. The path starts at the folder of this file."},
	{"file", "The path of this file, as a constant string."},
	{"force_inline", "Always copies the body to the place of the call."},
	{"force_no_inline", "Never copies the body to the place of the call."},
	{"hash", "Hashes a constant string at compile time with the named algorithm."},
	{"line", "The number of this line, as a constant."},
	{"load", "Embeds a file into the program as bytes, a string or a slice of the given type. `or_else` gives a value for a missing file."},
	{"load_directory", "Embeds all files of a folder into the program, with their names."},
	{"load_hash", "The hash of a file at compile time, by the named algorithm."},
	{"location", "The place in the code where a name is declared, or this place if none is given."},
	{"max_field_align", "Limits the alignment of the fields to this many bytes."},
	{"min_field_align", "Aligns each field to at least this many bytes."},
	{"must_tail", "The call must replace this procedure on the stack, or the compilation fails."},
	{"no_alias", "Promises that no other pointer leads to the same memory while the procedure runs."},
	{"no_bounds_check", "Leaves out the checks of indices in this statement or procedure."},
	{"no_broadcast", "A single value is not spread over an array for this parameter."},
	{"no_capture", "Promises that the procedure keeps no copy of the pointer."},
	{"no_nil", "The union is never `nil`. It begins as the zero value of its first type."},
	{"no_type_assert", "Leaves out the checks of type assertions in this statement or procedure."},
	{"optional_allocator_error", "The caller may ignore the last result, which is an allocator error."},
	{"optional_ok", "The caller may ignore the last result, which tells whether it worked."},
	{"packed", "Leaves no gaps between the fields of the struct."},
	{"panic", "Stops the compilation with this message."},
	{"partial", "The `switch` need not cover every value of the enum or union. On an array literal, some indices may be missing."},
	{"preserve", "The assembly template saves this register and restores it."},
	{"procedure", "The name of this procedure, as a constant string."},
	{"pure", "The result of the assembly template depends on its inputs alone, and it changes nothing else."},
	{"raw_union", "All fields of the struct share the same memory, as in a `union` of C."},
	{"reverse", "Visits the elements from the last to the first."},
	{"row_major", "Stores the matrix row by row."},
	{"shared_nil", "The union is `nil` whenever the value inside is `nil`."},
	{"simd", "A vector that fits the registers of the processor. Its lanes are computed together."},
	{"simple", "The struct can be compared as plain memory."},
	{"soa", "Stores each field in an array of its own, although the code still reads as an array of structs."},
	{"soa_split", "The field is spread over arrays of its own when the struct is stored with `#soa`."},
	{"sparse", "The array may use an enum that has gaps between its values."},
	{"subtype", "The struct can stand for this field where the type of the field is expected. Its members still need the name of the field."},
	{"type", "Says that a type follows where a value could stand."},
	{"type_assert", "Checks type assertions in this statement or procedure, even if the checks are turned off elsewhere."},
	{"unroll", "Unrolls the loop: `#unroll` repeats the body once for every value, `#unroll(N)` in groups of N, and `#unroll(1)` keeps the compiler from unrolling it."},
	{"volatile", "The assembly template does more than compute its outputs, so it must not be removed."},
}

@(private = "file", rodata)
ATTRIBUTES := []Word {
	{"align", "Sets the alignment of the variable in bytes."},
	{"builtin", "Makes the name visible everywhere without an import. Only `base:runtime` may use it."},
	{"cold", "The procedure is rarely called, so the compiler moves it out of the way."},
	{"default_calling_convention", "The calling convention of all procedures in this `foreign` block."},
	{"deferred_in", "Calls the given procedure with the arguments of this one at the end of the caller's scope."},
	{"deferred_in_by_ptr", "Calls the given procedure with pointers to the arguments of this one at the end of the caller's scope."},
	{"deferred_in_out", "Calls the given procedure with the arguments and results of this one at the end of the caller's scope."},
	{"deferred_in_out_by_ptr", "Calls the given procedure with pointers to the arguments and results of this one at the end of the caller's scope."},
	{"deferred_none", "Calls the given procedure without arguments at the end of the caller's scope."},
	{"deferred_out", "Calls the given procedure with the results of this one at the end of the caller's scope."},
	{"deferred_out_by_ptr", "Calls the given procedure with pointers to the results of this one at the end of the caller's scope."},
	{"deprecated", "Using the name gives a warning with this message."},
	{"disabled", "Removes all calls of the procedure if the condition is true. It must not return anything."},
	{"enable_target_feature", "Compiles the procedure for processors with these features. The caller has to make sure that they exist."},
	{"entry_point_only", "The procedure may only be called from the entry point."},
	{"export", "Makes the name visible to programs that link to this library."},
	{"extra_linker_flags", "Passes these flags to the linker when the library is used."},
	{"fast_math", "Lets the compiler trade exactness of floating-point numbers for speed in this procedure, as far as the given `intrinsics.Fast_Math_Flags` allow."},
	{"fini", "Runs the procedure after `main` has returned."},
	{"futex", "Says that the procedure waits on or wakes what its first argument points to."},
	{"futex_parameter", "The parameter that the procedure waits on or wakes, if it is not the first one. It needs `futex` as well."},
	{"ignore_duplicates", "Allows several imports of the same library."},
	{"init", "Runs the procedure before `main`."},
	{"instrumentation_enter", "Calls this procedure whenever an instrumented procedure begins."},
	{"instrumentation_exit", "Calls this procedure whenever an instrumented procedure ends."},
	{"link_name", "The name of the symbol for the linker."},
	{"link_prefix", "Put before every name of this `foreign` block for the linker."},
	{"link_section", "The section of the binary that holds the symbol."},
	{"link_suffix", "Put after every name of this `foreign` block for the linker."},
	{"linkage", "How the symbol is linked: `\"internal\"`, `\"strong\"`, `\"weak\"` or `\"link_once\"`."},
	{"no_instrumentation", "Calls no instrumentation procedures for this procedure."},
	{"no_sanitize_address", "Leaves the procedure out of the address sanitizer."},
	{"no_sanitize_memory", "Leaves the procedure out of the memory sanitizer."},
	{"no_sanitize_thread", "Leaves the procedure out of the thread sanitizer."},
	{"objc_class", "The Objective-C class that this type stands for."},
	{"objc_context_provider", "The procedure that returns the `context` for methods of this Objective-C class. It receives a pointer to the object."},
	{"objc_implement", "Creates the Objective-C class or method from this declaration."},
	{"objc_is_class_method", "The method belongs to the Objective-C class rather than to an object."},
	{"objc_ivar", "The type that holds the instance variables of the Objective-C class. It needs `objc_implement` as well."},
	{"objc_name", "The name of the method after `->`."},
	{"objc_selector", "The selector of the Objective-C method."},
	{"objc_superclass", "The class that this Objective-C class extends."},
	{"objc_type", "The type that this procedure is a method of."},
	{"optimization_mode", "How to optimize the procedure: `\"none\"` or `\"favor_size\"`."},
	{"priority_index", "The place of the library in the order of linking."},
	{"private", "Hides the name from other packages, or with `\"file\"` also from the other files of this package."},
	{"raddbg_type_view", "Tells the RAD Debugger how to show values of this type."},
	{"require", "Keeps the declaration in the program even if nothing uses it."},
	{"require_results", "The caller must use the results."},
	{"require_target_feature", "The procedure may only be called where these processor features are enabled."},
	{"rodata", "Puts the variable into memory that cannot be written."},
	{"static", "The variable keeps its value between calls."},
	{"synchronizes", "Says that the procedure acts as an atomic operation with this memory order."},
	{"synchronizes_shared", "Says that the procedure acts as an atomic operation with this memory order for readers."},
	{"tag", "Attaches a text to the declaration."},
	{"test", "The procedure is a test that `odin test` runs."},
	{"thread_local", "Every thread has a variable of its own."},
}

@(private = "file", rodata)
STRUCT_TAGS := []Word {
	{"args", "How `core:flags` reads this field from the command line."},
	{"cbor", "The key in CBOR."},
	{"cbor_tag", "The CBOR tag number or identifier for this field."},
	{"dynlib", "The symbol to look up in the library for this field, in place of its name."},
	{"fmt", "How `fmt` prints or reads this field: a verb, with optional flags, width and precision."},
	{"json", "The key in JSON. `-` skips the field, and `omitempty` after a comma leaves it out when it is empty."},
	{"jsoncomment", "A comment to write above this field in JSON."},
	{"raw_union_tag", "The type name to use for this field when formatting a raw union."},
	{"usage", "The help text for this command-line flag."},
}

@(private = "file", rodata)
FILE_TAGS := []Word {
	{"analysis", "Turns on or off how the compiler looks for certain mistakes in this file. `!` before a name turns it off."},
	{"build", "Compiles the file only for the listed targets. A space means *and*, a comma means *or*, `!` excludes, and several lines must all fit."},
	{"build-project-name", "Compiles the file only for projects with one of these names."},
	{"feature", "Turns on language features for this file that are off by default."},
	{"ignore", "Never compiles the file."},
	{"lazy", "Compiles only those declarations of the file that are used."},
	{"no-instrumentation", "Calls no instrumentation procedures for the procedures of this file."},
	{"private", "Makes every declaration of the file private to the package, or with `file` to the file."},
	{"test", "Compiles the file only for `odin test`."},
	{"vet", "Turns checks on or off for this file. `!` before a name turns it off."},
}

@(private = "file", rodata)
FEATURES := []Word {
	{"dynamic-literals", "Allows literals of maps and dynamic arrays. They allocate memory with the allocator of the context."},
	{"force-type-assert", "Asks for checked type assertions in this file. `-no-type-assert` still turns the checks off."},
	{"global-context", "Allows `context` outside of procedures."},
	{"integer-division-by-zero:all-bits", "Dividing an integer by zero gives a number with all bits set."},
	{"integer-division-by-zero:self", "Dividing an integer by zero gives the number itself."},
	{"integer-division-by-zero:trap", "Dividing an integer by zero stops the program."},
	{"integer-division-by-zero:zero", "Dividing an integer by zero gives zero."},
	{"using-stmt", "Allows `using` as a statement and on parameters."},
}

@(private = "file", rodata)
VET_FLAGS := []Word {
	{"atomic-access", "Reports plain access to memory that is accessed atomically elsewhere."},
	{"cast", "Reports conversions to the type that a value already has."},
	{"deprecated", "Reports uses of deprecated names."},
	{"explicit-allocators", "Reports calls that rely on the allocator of the context."},
	{"extra", "Turns on checks that may report correct code."},
	{"nil-deref", "Reports pointers that may be `nil` when they are followed."},
	{"semicolon", "Reports semicolons that are not needed."},
	{"shadowing", "Reports variables that hide another one."},
	{"style", "Reports trailing commas that are missing and similar matters of style."},
	{"tabs", "Reports lines that are indented with spaces."},
	{"uninitialized", "Reports variables that may be read before they are set."},
	{"unused", "Reports variables and imports that are not used."},
	{"unused-imports", "Reports imports that are not used."},
	{"unused-procedures", "Reports private procedures that are not used."},
	{"unused-variables", "Reports variables that are not used."},
	{"using-param", "Reports `using` on parameters."},
	{"using-stmt", "Reports `using` as a statement."},
	{"when-shadowing", "Reports names inside of `when` that hide another one."},
}

@(private = "file", rodata)
ANALYSES := []Word {
	{"atomic", "Looks for memory that is accessed both atomically and plainly, or with orderings that do not fit. On unless `-no-atomic-analysis` is given."},
	{"escape", "Looks for pointers to the stack that outlive their procedure. On unless `-no-escape-analysis` is given."},
}

@(private = "file", rodata)
BUILTINS := []Word {
	{"abs", "The number without its sign. For complex numbers and quaternions, their length."},
	{"align_of", "The alignment of a type or value in bytes, at compile time."},
	{"cap", "How many elements fit before a dynamic array or map has to grow."},
	{"clamp", "The value, but at least the minimum and at most the maximum."},
	{"complex", "Makes a complex number from its real and imaginary part."},
	{"compress_values", "Puts several values into a struct or array, the opposite of `expand_values`."},
	{"conj", "The conjugate: the imaginary parts change their sign."},
	{"expand_values", "Turns the fields of a struct or the elements of an array into several values."},
	{"imag", "The imaginary part of a complex number, or the `i` part of a quaternion."},
	{"jmag", "The `j` part of a quaternion."},
	{"kmag", "The `k` part of a quaternion."},
	{"len", "The number of elements, or the number of bytes of a string. For a `cstring`, it has to search for the end."},
	{"max", "The largest of the values, the largest value of a type."},
	{"min", "The smallest of the values, the smallest value of a type."},
	{"offset_of", "How many bytes lie before a field of a struct, at compile time."},
	{"offset_of_by_string", "How many bytes lie before the field with this name, at compile time."},
	{"offset_of_member", "How many bytes lie before a field of a struct type, at compile time."},
	{"offset_of_selector", "How many bytes lie before the selected field, at compile time."},
	{"quaternion", "Makes a quaternion from its four named parts."},
	{"raw_data", "The pointer to the first element of a slice, string or dynamic array."},
	{"real", "The real part of a complex number or quaternion."},
	{"size_of", "The size of a type or value in bytes, at compile time."},
	{"soa_unzip", "Splits an `#soa` slice into one slice for each field."},
	{"soa_zip", "Joins slices into one `#soa` slice, without copying them."},
	{"swizzle", "An array with the elements at the given constant indices."},
	{"type_info_of", "What the program knows about a type at run time."},
	{"type_of", "The type of an expression, which is not evaluated."},
	{"typeid_of", "The identifier of a type for run time."},
	{"unreachable", "Tells the compiler that the program never gets here. If it does, anything may happen."},
}

@(private = "file", rodata)
INTRINSICS := []Word {
	{"alloca", "Takes memory from the stack that lasts until the procedure returns."},
	{"atomic_signal_fence", "Orders memory access between a thread and a signal handler that runs on it."},
	{"atomic_thread_fence", "Orders the memory access before and after it, as other threads see it."},
	{"byte_swap", "The number with its bytes in reverse order."},
	{"concatenate", "Joins constant arrays or slices at compile time."},
	{"constant_ceil", "Rounds a constant up at compile time."},
	{"constant_floor", "Rounds a constant down at compile time."},
	{"constant_log2", "The base-2 logarithm of a constant integer, rounded down."},
	{"constant_round", "Rounds a constant to the nearest whole number at compile time."},
	{"constant_trunc", "Removes the fraction of a constant at compile time."},
	{"constant_utf16_cstring", "Turns a constant string into UTF-16 text with a zero at the end, at compile time."},
	{"count_leading_ones", "How many ones the number begins with, from its highest bit."},
	{"count_leading_zeros", "How many zeros the number begins with, from its highest bit."},
	{"count_ones", "How many bits are one."},
	{"count_trailing_ones", "How many ones the number ends with, from its lowest bit."},
	{"count_trailing_zeros", "How many zeros the number ends with, from its lowest bit."},
	{"count_zeros", "How many bits are zero."},
	{"cpu_relax", "Tells the processor that the thread is waiting in a loop."},
	{"debug_trap", "Stops in the debugger. The program can continue from there."},
	{"expect", "Returns the value and tells the compiler which one is likely, so that it can favour that path."},
	{"fused_mul_add", "`a * b + c`, rounded only once."},
	{"hadamard_product", "Multiplies two matrices element by element."},
	{"likely", "Returns the condition and tells the compiler that it is mostly true."},
	{"matrix_flatten", "The elements of a matrix as an array."},
	{"mem_copy", "Copies bytes between two places that may overlap."},
	{"mem_copy_non_overlapping", "Copies bytes between two places that must not overlap."},
	{"mem_zero", "Sets bytes to zero."},
	{"mem_zero_volatile", "Sets bytes to zero, even if nobody reads them later."},
	{"outer_product", "The matrix of all products between the elements of two vectors."},
	{"ptr_offset", "The pointer moved by a number of elements."},
	{"ptr_sub", "How many elements lie between two pointers."},
	{"read_cycle_counter", "The number of cycles that the processor has counted."},
	{"read_cycle_counter_frequency", "How often the cycle counter counts in a second."},
	{"reverse_bits", "The number with its bits in reverse order."},
	{"sqrt", "The square root."},
	{"syscall", "Calls the kernel directly, on Linux and Darwin."},
	{"syscall_bsd", "Calls the kernel directly, on the BSD systems. The second result tells whether it worked."},
	{"transpose", "Swaps the rows and columns of a matrix."},
	{"trap", "Stops the program at once."},
	{"type_base_type", "The type behind a named type."},
	{"type_core_type", "The type behind a named type, and the integer behind an enum or `bit_field`."},
	{"type_elem_type", "The type of the elements."},
	{"unaligned_load", "Reads a value from an address that may not be aligned."},
	{"unaligned_store", "Writes a value to an address that may not be aligned."},
	{"unlikely", "Returns the condition and tells the compiler that it is mostly false."},
}

@(private = "file", rodata)
INTRINSIC_FAMILIES := []Word {
	{"atomic_", "Accesses memory in one step that no other thread can interrupt. Names ending in `_explicit` take a memory order; the others are sequentially consistent."},
	{"atomic_add", "Adds to the value in one atomic step and returns the old value."},
	{"atomic_and", "Combines the bits with *and* in one atomic step and returns the old value."},
	{"atomic_compare_exchange_strong", "Stores the new value in one atomic step if the current one equals `old`. Returns the previous value and whether it was replaced."},
	{"atomic_compare_exchange_weak", "Stores the new value in one atomic step if the current one equals `old`. It may fail without a reason, so it belongs into a loop."},
	{"atomic_exchange", "Stores the value in one atomic step and returns the old one."},
	{"atomic_load", "Reads the value in one atomic step."},
	{"atomic_nand", "Combines the bits with *nand* in one atomic step and returns the old value."},
	{"atomic_or", "Combines the bits with *or* in one atomic step and returns the old value."},
	{"atomic_store", "Writes the value in one atomic step."},
	{"atomic_sub", "Subtracts from the value in one atomic step and returns the old value."},
	{"atomic_xor", "Combines the bits with *exclusive or* in one atomic step and returns the old value."},
	{"c_va_", "Handles the variable arguments of a C procedure."},
	{"fixed_point_", "Computes with numbers that have `scale` bits after the point. Names ending in `_sat` stop at the limits of the type."},
	{"non_temporal_", "Accesses memory without putting it into the cache."},
	{"objc_", "Talks to the Objective-C runtime, on Darwin only."},
	{"overflow_", "Computes with wrapping. The second result tells whether the result did not fit."},
	{"prefetch_", "Tells the processor which memory is needed soon. `locality` goes from 0, used once, to 3, used often."},
	{"saturating_", "Computes and stops at the limits of the type rather than wrapping."},
	{"simd_", "Works on all lanes of a vector together."},
	{"simd_reduce_", "Combines all lanes of a vector into one value."},
	{"type_", "Answers a question about a type at compile time."},
	{"type_is_", "Tells at compile time whether the type is of this kind."},
	{"type_proc_", "Answers a question about a procedure type at compile time."},
	{"type_union_", "Answers a question about a union type at compile time."},
	{"volatile_", "Accesses memory exactly as written. The compiler neither removes nor joins such accesses."},
	{"wasm_", "Uses an instruction of WebAssembly, on that target only."},
	{"x86_", "Uses an instruction of x86 processors, on those targets only."},
}
