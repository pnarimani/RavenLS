package compiler

import "../workspace"
import "core:os"
import "core:slice"
import "core:strings"

BUILD_MODE :: "-build-mode"
OUT :: "-out"
DEBUG :: "-debug"

Product :: struct {
	arguments: []string,
	output:    string,
}

build_product :: proc(settings: ^workspace.Settings, build: workspace.Build, is_debug: bool, allocator := context.allocator) -> Product {
	configuration := settings.configurations[build.configuration]
	command := make([dynamic]string, allocator)
	append(&command, "build", build.package_path)
	if is_single_file(build) {
		append(&command, "-file")
	}
	append_project_flags(&command, settings, configuration, allocator)
	for flag in configuration.check_flags {
		if is_allowed(flag) && !workspace.has_flag(build.build_flags, workspace.flag_key(flag)) && !slice.contains(command[:], flag) {
			append(&command, flag)
		}
	}
	output: string
	for flag in build.build_flags {
		if flag_name(flag) == OUT {
			output = absolute_in(build.directory, flag[len(OUT) + 1:] if len(flag) > len(OUT) else "", allocator)
		} else if !slice.contains(command[:], flag) {
			append(&command, flag)
		}
	}
	if is_debug && !slice.contains(command[:], DEBUG) {
		append(&command, DEBUG)
	}
	if output == "" {
		output = default_output(configuration, build, is_debug, allocator)
	}
	append(&command, strings.concatenate({OUT, ":", output}, allocator))
	return {command[:], output}
}

can_run :: proc(settings: ^workspace.Settings, build: workspace.Build) -> bool {
	configuration := settings.configurations[build.configuration]
	host := workspace.host_target()
	target := configuration.target
	is_this_computer := target.os == host.os && target.arch == host.arch && target.subtarget == .Default
	return is_this_computer && value_of(build.build_flags, "-subtarget") == "" && mode_of(configuration, build) == "exe"
}

@(private = "file")
is_single_file :: proc(build: workspace.Build) -> bool {
	return strings.has_suffix(build.package_path, ".odin")
}

@(private = "file")
value_of :: proc(flags: []string, name: string) -> string {
	for flag in flags {
		if flag_name(flag) == name && len(flag) > len(name) {
			return flag[len(name) + 1:]
		}
	}
	return ""
}

@(private = "file")
mode_of :: proc(configuration: workspace.Configuration, build: workspace.Build) -> string {
	mode := value_of(build.build_flags, BUILD_MODE)
	if mode == "" {
		mode = value_of(configuration.check_flags, BUILD_MODE)
	}
	return mode if mode != "" else "exe"
}

@(private = "file")
extension_of :: proc(configuration: workspace.Configuration, mode: string) -> string {
	target := configuration.target
	is_wasm := target.arch == .wasm32 || target.arch == .wasm64p32
	switch mode {
	case "exe":
		return ".wasm" if is_wasm else ".exe" if target.os == .Windows else ".efi" if strings.has_prefix(target.name, "uefi") else ""
	case "dll", "shared", "dynamic":
		return ".wasm" if is_wasm else ".dll" if target.os == .Windows else ".dylib" if target.os == .Darwin else ".so"
	case "lib", "static":
		return ".lib" if target.os == .Windows else ".a"
	}
	return ""
}

@(private = "file")
default_output :: proc(configuration: workspace.Configuration, build: workspace.Build, is_debug: bool, allocator := context.allocator) -> string {
	name := os.base(build.package_path)
	if is_single_file(build) {
		name = strings.trim_suffix(name, ".odin")
	}
	folder, _ := strings.replace_all(configuration.profile, "/", "_", context.temp_allocator)
	folder, _ = strings.replace_all(folder, `\`, "_", context.temp_allocator)
	file := strings.concatenate({name, extension_of(configuration, mode_of(configuration, build))}, context.temp_allocator)
	parts := []string{build.directory, "build", folder, "debug" if is_debug else "", file}
	path, _ := os.join_path(parts, allocator)
	cleaned, _ := os.clean_path(path, allocator)
	return cleaned
}

@(private = "file")
absolute_in :: proc(directory, path: string, allocator := context.allocator) -> string {
	joined := path
	if !os.is_absolute_path(path) {
		joined, _ = os.join_path({directory, path}, context.temp_allocator)
	}
	cleaned, _ := os.clean_path(joined, allocator)
	return cleaned
}
