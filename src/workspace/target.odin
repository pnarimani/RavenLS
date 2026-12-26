package workspace

import "base:runtime"
import "core:odin/parser"
import "core:odin/tokenizer"
import "core:strings"

Target :: struct {
	name: string,
	os:   runtime.Odin_OS_Type,
	arch: runtime.Odin_Arch_Type,
	subtarget: runtime.Odin_Platform_Subtarget_Type,
}

SUBTARGET_FLAG :: "-subtarget:"

host_target :: proc() -> Target {
	return {name = ODIN_OS_STRING + "_" + ODIN_ARCH_STRING, os = ODIN_OS, arch = ODIN_ARCH}
}

parse_target :: proc(name: string) -> (target: Target, ok: bool) {
	platform, _, _ := strings.partition(name, ":")
	os_name, _, rest := strings.partition(platform, "_")
	arch_name, _, _ := strings.partition(rest, "_")
	target.name = name
	target.os, _ = parser.get_build_os_from_string(os_name)
	target.arch = parser.get_build_arch_from_string(arch_name)
	_, target.subtarget = parser.get_build_os_from_string(name)
	return target, target.os != .Unknown && target.arch != .Unknown
}

subtarget_of :: proc(configuration: ^Configuration) -> runtime.Odin_Platform_Subtarget_Type {
	if configuration.target.subtarget != .Default {
		return configuration.target.subtarget
	}
	for flag in configuration.check_flags {
		if strings.has_prefix(flag, SUBTARGET_FLAG) {
			_, subtarget := parser.get_build_os_from_string(flag[len(SUBTARGET_FLAG) - 1:])
			return subtarget
		}
	}
	return .Default
}

is_same_platform :: proc(a, b: ^Configuration) -> bool {
	return a.target.os == b.target.os && a.target.arch == b.target.arch && subtarget_of(a) == subtarget_of(b)
}

is_same_platform_target :: proc(built: Target, subtarget: runtime.Odin_Platform_Subtarget_Type, wanted: Target) -> bool {
	return built.os == wanted.os && built.arch == wanted.arch && built.subtarget == subtarget
}

belongs_to_target :: proc(name: string, tags: []tokenizer.Token, target: Target, projects: []string = nil) -> bool {
	return is_package_file(name, target) && matches_build_tags(tags, target, projects)
}

project_name_of :: proc(directory: string) -> string {
	trimmed := strings.trim_right(directory, `/\`)
	slash := strings.last_index_any(trimmed, `/\`)
	return trimmed[slash + 1:]
}

matches_build_tags :: proc(tags: []tokenizer.Token, target: Target, projects: []string = nil) -> bool {
	for tag in tags {
		line, _, _ := strings.partition(tag.text, "//")
		line = strings.trim_space(line)
		if line == "#+ignore" {
			return false
		}
		rest := strings.trim_prefix(line, "#+build")
		if len(rest) < len(line) && rest != "" && (rest[0] == ' ' || rest[0] == '\t') && !matches_any_alternative(rest, target) {
			return false
		}
	}
	if len(projects) == 0 {
		return true
	}
	for project in projects {
		if matches_project_tags(tags, project) {
			return true
		}
	}
	return false
}

has_project_tag :: proc(tags: []tokenizer.Token) -> bool {
	for tag in tags {
		if _, found := project_alternatives(tag); found {
			return true
		}
	}
	return false
}

@(private = "file")
project_alternatives :: proc(tag: tokenizer.Token) -> (alternatives: string, ok: bool) {
	line, _, _ := strings.partition(tag.text, "//")
	line = strings.trim_space(line)
	rest := strings.trim_prefix(line, "#+build-project-name")
	return rest, len(rest) < len(line) && rest != "" && (rest[0] == ' ' || rest[0] == '\t')
}

@(private = "file")
matches_project_tags :: proc(tags: []tokenizer.Token, project: string) -> bool {
	for tag in tags {
		if alternatives, found := project_alternatives(tag); found && !matches_any_project(alternatives, project) {
			return false
		}
	}
	return true
}

@(private = "file")
matches_any_project :: proc(alternatives, project: string) -> bool {
	rest := alternatives
	for alternative in strings.split_iterator(&rest, ",") {
		terms := alternative
		is_matching := false
		for term in strings.fields_iterator(&terms) {
			value := strings.trim_prefix(term, "!")
			is_negated := len(value) < len(term)
			is_matching = (value != "" && value == project) != is_negated
			if !is_matching {
				break
			}
		}
		if is_matching {
			return true
		}
	}
	return false
}

@(private = "file")
matches_any_alternative :: proc(alternatives: string, target: Target) -> bool {
	rest := alternatives
	for alternative in strings.split_iterator(&rest, ",") {
		terms := alternative
		is_matching := false
		for term in strings.fields_iterator(&terms) {
			is_matching = matches_term(term, target)
			if !is_matching {
				break
			}
		}
		if is_matching {
			return true
		}
	}
	return false
}

@(private = "file")
matches_term :: proc(term: string, target: Target) -> bool {
	value := strings.trim_prefix(term, "!")
	is_negated := len(value) < len(term)
	if value == "ignore" {
		return false
	}
	name, _, variant := strings.partition(value, ":")
	if os, subtarget := parser.get_build_os_from_string(value); os != .Unknown {
		return (os == target.os && is_variant(variant, subtarget, target.subtarget)) != is_negated
	}
	if arch := parser.get_build_arch_from_string(name); arch != .Unknown {
		return (arch == target.arch) != is_negated
	}
	return true
}

@(private = "file")
is_variant :: proc(written: string, named, actual: runtime.Odin_Platform_Subtarget_Type) -> bool {
	switch {
	case written == "" || strings.equal_fold(written, "generic"):
		return true
	case strings.equal_fold(written, "default"):
		return actual == .Default
	case strings.equal_fold(written, "ios"):
		return actual == .iPhone || actual == .iPhoneSimulator
	}
	return named == actual
}

is_for_every_target :: proc(name: string, tags: []tokenizer.Token) -> bool {
	stem := strings.trim_suffix(name, ".odin")
	if underscore := strings.last_index_byte(stem, '_'); underscore >= 0 {
		last := stem[underscore + 1:]
		os, _ := parser.get_build_os_from_string(last)
		if os != .Unknown || parser.get_build_arch_from_string(last) != .Unknown {
			return false
		}
	}
	for tag in tags {
		rest := strings.trim_prefix(strings.trim_space(tag.text), "#+build")
		if len(rest) < len(strings.trim_space(tag.text)) && rest != "" && (rest[0] == ' ' || rest[0] == '\t') {
			return false
		}
	}
	return true
}

is_package_file :: proc(name: string, target: Target) -> bool {
	if !strings.has_suffix(name, ".odin") || name[0] == '_' || name[0] == '.' {
		return false
	}
	stem := strings.trim_suffix(name, ".odin")
	underscore := strings.last_index_byte(stem, '_')
	if underscore < 0 {
		return true
	}
	last := stem[underscore + 1:]
	if arch := parser.get_build_arch_from_string(last); arch != .Unknown {
		if arch != target.arch {
			return false
		}
		before := stem[:underscore]
		os_start := strings.last_index_byte(before, '_')
		if os_start < 0 {
			return true
		}
		os, _ := parser.get_build_os_from_string(before[os_start + 1:])
		return os == .Unknown || os == target.os
	}
	os, _ := parser.get_build_os_from_string(last)
	return os == .Unknown || os == target.os
}
