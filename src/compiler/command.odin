package compiler

import "../workspace"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"

DEFAULT_MAX_ERRORS :: 1000

Ability :: enum {
	Json_Errors,
	Overlay,
	Several_Packages,
	Quiet_Defines,
}

Abilities :: bit_set[Ability]

Check :: struct {
	packages:    []string,
	single_file: string,
	overlay:     string,
	nodes:       []^Node,
}

@(private = "file")
MAX_ERRORS_FLAG :: "-max-error-count"

@(private = "file")
FLAGS := [Ability]string {
	.Json_Errors      = "-json-errors",
	.Overlay          = "-overlay",
	.Several_Packages = "-workspace",
	.Quiet_Defines    = "-ignore-unused-defineables",
}

max_errors :: proc(settings: ^workspace.Settings) -> int {
	for flag in settings.check_flags {
		if limits_errors(flag) {
			_, _, count := strings.partition(flag, ":")
			return strconv.parse_int(count, 10) or_else DEFAULT_MAX_ERRORS
		}
	}
	return DEFAULT_MAX_ERRORS
}

abilities_in :: proc(help: string) -> (abilities: Abilities) {
	rest := help
	for line in strings.split_lines_iterator(&rest) {
		flag := flag_name(strings.trim_space(line))
		for known, ability in FLAGS {
			if flag == known {
				abilities += {ability}
			}
		}
	}
	return
}

command_for :: proc(compiler: string, settings: ^workspace.Settings, abilities: Abilities, check: Check, allocator := context.allocator) -> []string {
	command := make([dynamic]string, allocator)
	append(&command, compiler, "check")
	if check.single_file != "" {
		append(&command, check.single_file, "-file")
	} else {
		append(&command, ..check.packages)
		if len(check.packages) > 1 {
			append(&command, FLAGS[.Several_Packages])
		}
	}
	append(&command, FLAGS[.Json_Errors], "-no-entry-point")
	if !slice.any_of_proc(settings.check_flags, limits_errors) {
		append(&command, fmt.aprintf("%s:%d", MAX_ERRORS_FLAG, DEFAULT_MAX_ERRORS, allocator = allocator))
	}
	if .Quiet_Defines in abilities {
		append(&command, FLAGS[.Quiet_Defines])
	}
	if check.overlay != "" {
		append(&command, strings.concatenate({FLAGS[.Overlay], ":", check.overlay}, allocator))
	}
	append_project_flags(&command, settings, settings.configuration, allocator)
	for flag in settings.check_flags {
		if is_allowed(flag) && !slice.contains(command[:], flag) {
			append(&command, flag)
		}
	}
	return command[:]
}

@(private)
append_project_flags :: proc(command: ^[dynamic]string, settings: ^workspace.Settings, configuration: workspace.Configuration, allocator := context.allocator) {
	if configuration.target.name != workspace.host_target().name {
		platform, _, subtarget := strings.partition(configuration.target.name, ":")
		append(command, strings.concatenate({"-target:", platform}, allocator))
		if subtarget != "" && !slice.contains(configuration.check_flags, strings.concatenate({workspace.SUBTARGET_FLAG, subtarget}, context.temp_allocator)) {
			append(command, strings.concatenate({workspace.SUBTARGET_FLAG, subtarget}, allocator))
		}
	}
	for collection in settings.collections {
		if !workspace.is_built_in_collection(collection.name) && os.is_directory(collection.path) {
			append(command, strings.concatenate({"-collection:", collection.name, "=", collection.path}, allocator))
		}
	}
	for attribute in settings.custom_attributes {
		append(command, strings.concatenate({"-custom-attribute:", attribute}, allocator))
	}
	for define in configuration.defines {
		append(command, strings.concatenate({"-define:", define.name, "=", define.value}, allocator))
	}
}

ignored_flags :: proc(settings: ^workspace.Settings, allocator := context.allocator) -> []string {
	ignored := make([dynamic]string, allocator)
	for flag in settings.check_flags {
		if !is_allowed(flag) {
			append(&ignored, flag)
		}
	}
	return ignored[:]
}

@(private)
is_allowed :: proc(flag: string) -> bool {
	name := flag_name(flag)
	switch name {
	case "-help", "-json-errors", "-overlay", "-no-entry-point", "-file", "-workspace", "-target", "-error-pos-style":
		return false
	case "-collection":
		collection, _, _ := strings.partition(flag[len(name) + 1:] if len(flag) > len(name) else "", "=")
		return !workspace.is_built_in_collection(collection)
	}
	return !strings.has_prefix(name, "-show-") && !strings.has_prefix(name, "-export-")
}

@(private = "file")
limits_errors :: proc(flag: string) -> bool {
	return flag_name(flag) == MAX_ERRORS_FLAG
}

@(private)
flag_name :: proc(flag: string) -> string {
	name, _, _ := strings.partition(flag, ":")
	return name
}
