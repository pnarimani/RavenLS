package workspace

import "base:runtime"
import "core:odin/parser"
import "core:strings"

Target :: struct {
	name: string,
	os:   runtime.Odin_OS_Type,
	arch: runtime.Odin_Arch_Type,
}

host_target :: proc() -> Target {
	return {ODIN_OS_STRING + "_" + ODIN_ARCH_STRING, ODIN_OS, ODIN_ARCH}
}

parse_target :: proc(name: string) -> (target: Target, ok: bool) {
	platform, _, _ := strings.partition(name, ":")
	os_name, _, rest := strings.partition(platform, "_")
	arch_name, _, _ := strings.partition(rest, "_")
	target.name = name
	target.os, _ = parser.get_build_os_from_string(os_name)
	target.arch = parser.get_build_arch_from_string(arch_name)
	return target, target.os != .Unknown && target.arch != .Unknown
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
