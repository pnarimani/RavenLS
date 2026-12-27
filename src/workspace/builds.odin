package workspace

import "core:encoding/json"
import "core:fmt"
import "core:strings"

Build_Config :: struct {
	package_path: string,
	build_flags:  []string,
	args:         json.Value,
	cwd:          string,
}

Build :: struct {
	configuration: int,
	is_default:    bool,
	directory:     string,
	package_path:  string,
	build_flags:   []string,
	args:          []string,
	cwd:           string,
}

@(private)
set_up_builds :: proc(settings: ^Settings, config_directory: string, top: Build_Config, profiles: map[string]Profile_Config, default_profile: string, problems: ^[dynamic]string) {
	builds := make([dynamic]Build)
	top_args := list_arguments(top.args, {}, problems)
	for configuration, i in settings.configurations[:settings.project_count] {
		name := configuration.profile
		if name == "" {
			continue
		}
		own := profiles[name]
		build := Build {
			configuration = i,
			is_default    = name == default_profile,
			directory     = config_directory,
			package_path  = join(config_directory, first_given(own.package_path, top.package_path)),
			cwd           = join(config_directory, first_given(own.cwd, top.cwd)),
			args          = list_arguments(own.args, top_args, problems),
		}
		build.build_flags = merge_flags(top.build_flags, own.build_flags, problems)
		append(&builds, build)
	}
	settings.builds = builds[:]
}

@(private = "file")
first_given :: proc(own, top: string) -> string {
	return own != "" ? own : top != "" ? top : "."
}

flag_key :: proc(flag: string) -> string {
	colon := strings.index_byte(flag, ':')
	if colon < 0 {
		return flag
	}
	name := flag[:colon]
	if name != "-define" && name != "-collection" {
		return name
	}
	equals := strings.index_byte(flag, '=')
	return flag if equals < 0 else flag[:equals]
}

@(private = "file")
merge_flags :: proc(top, own: []string, problems: ^[dynamic]string) -> []string {
	merged := make([dynamic]string)
	for flags, level in ([2][]string{top, own}) {
		for flag in flags {
			if flag_key(flag) == "-target" {
				append(problems, fmt.aprintf("%s: %q in \"build_flags\" is ignored: use \"target\"", CONFIG_NAME, flag))
				continue
			}
			if level == 1 || !has_flag(own, flag_key(flag)) {
				append(&merged, flag)
			}
		}
	}
	return merged[:]
}

has_flag :: proc(flags: []string, key: string) -> bool {
	for flag in flags {
		if flag_key(flag) == key {
			return true
		}
	}
	return false
}

@(private = "file")
list_arguments :: proc(value: json.Value, inherited: []string, problems: ^[dynamic]string) -> []string {
	if is_unset(value) {
		return inherited
	}
	values, is_list := value.(json.Array)
	arguments := make([dynamic]string)
	for entry in values {
		text, is_text := entry.(json.String)
		if !is_text {
			is_list = false
			break
		}
		append(&arguments, text)
	}
	if !is_list {
		append(problems, fmt.aprintf("%s: setting \"args\" must be a list of strings", CONFIG_NAME))
		return inherited
	}
	return arguments[:]
}
