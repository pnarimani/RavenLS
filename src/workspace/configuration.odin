package workspace

import "core:encoding/json"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:odin/tokenizer"

Configuration :: struct {
	profile:     string,
	target:      Target,
	defines:     []Define,
	check_flags: []string,
}

@(rodata)
OTHER_TARGETS := []string {
	"windows_amd64",
	"linux_amd64",
	"darwin_arm64",
	"js_wasm32",
	"freebsd_amd64",
	"openbsd_amd64",
	"netbsd_amd64",
	"wasi_wasm32",
	"orca_wasm32",
	"uefi_amd64",
	"linux_arm64",
	"darwin_amd64",
	"linux_i386",
	"windows_i386",
	"linux_arm32",
	"linux_riscv64",
	"freestanding_amd64_sysv",
	"freestanding_wasm32",
	"js_wasm64p32",
	"freestanding_arm64",
	"freestanding_riscv64",
	"darwin_arm64:iphone",
	"darwin_arm64:iphonesimulator",
	"linux_arm64:android",
}

@(rodata)
USUAL_TARGETS := []string{"windows_amd64", "linux_amd64", "darwin_arm64", "js_wasm32"}

@(private)
Profile_Config :: struct {
	target:       string,
	defines:      map[string]json.Value,
	check_flags:  []string,
	package_path: string `json:"package"`,
	build_flags:  []string,
	args:         json.Value,
	cwd:          string,
}

@(private)
set_up_configurations :: proc(settings: ^Settings, profiles: map[string]Profile_Config, default_profile: string, problems: ^[dynamic]string) {
	names := make([dynamic]string, context.temp_allocator)
	for name in profiles {
		append(&names, name)
	}
	slice.sort(names[:])

	top := settings.configuration
	top.target.subtarget = subtarget_of(&top)
	active := top
	if default_profile != "" {
		if profile, is_known := profiles[default_profile]; is_known {
			active = configuration_of(settings.configuration, default_profile, profile, problems)
		} else {
			append(problems, fmt.aprintf("%s: unknown profile %q", CONFIG_NAME, default_profile))
		}
	}

	configurations := make([dynamic]Configuration)
	append(&configurations, active)
	for name in names {
		if name != active.profile {
			append(&configurations, configuration_of(settings.configuration, name, profiles[name], problems))
		}
	}
	settings.project_count = len(configurations)
	for name in OTHER_TARGETS {
		target := parse_target(name) or_continue
		if target.os != active.target.os || target.arch != active.target.arch || target.subtarget != active.target.subtarget {
			append(&configurations, Configuration{target = target, defines = active.defines, check_flags = active.check_flags})
		}
	}
	settings.configuration = active
	settings.configurations = configurations[:]
}

@(private = "file")
configuration_of :: proc(base: Configuration, name: string, profile: Profile_Config, problems: ^[dynamic]string) -> Configuration {
	configuration := base
	configuration.profile = strings.clone(name)
	if profile.target != "" {
		if target, known := parse_target(profile.target); known {
			configuration.target = target
		} else {
			append(problems, fmt.aprintf("%s: profile %q: unknown target %q", CONFIG_NAME, name, profile.target))
		}
	}

	defines := make([dynamic]Define)
	own := list_defines(profile.defines, problems)
	for define in base.defines {
		if define.name not_in profile.defines {
			append(&defines, define)
		}
	}
	append(&defines, ..own)
	slice.sort_by(defines[:], proc(a, b: Define) -> bool {
		return a.name < b.name
	})
	configuration.defines = defines[:]

	flags := make([dynamic]string)
	append(&flags, ..base.check_flags)
	for flag in profile.check_flags {
		if !slice.contains(flags[:], flag) {
			append(&flags, flag)
		}
	}
	configuration.check_flags = flags[:]
	configuration.target.subtarget = subtarget_of(&configuration)
	return configuration
}

@(private)
create_variants :: proc(settings: ^Settings) {
	settings.variants = make([]^Settings, len(settings.configurations))
	settings.variants[0] = settings
	for &variant, i in settings.variants[1:] {
		variant = new(Settings)
		variant^ = settings^
		variant.configuration = settings.configurations[i + 1]
		variant.owner = settings
		variant.configuration_index = i + 1
	}
}

is_same_build :: proc(a, b: Configuration) -> bool {
	return a.target == b.target && slice.equal(a.defines, b.defines) && slice.equal(a.check_flags, b.check_flags)
}

repeats_a_build :: proc(settings: ^Settings, index: int) -> bool {
	if index == settings.configuration_index {
		return false
	}
	candidate := settings.configurations[index]
	if is_same_build(candidate, settings.configurations[settings.configuration_index]) {
		return true
	}
	for earlier in settings.configurations[:index] {
		if is_same_build(candidate, earlier) {
			return true
		}
	}
	return false
}

settings_of_configuration :: proc(settings: ^Settings, index: int) -> ^Settings {
	owner := settings.owner if settings.owner != nil else settings
	return owner.variants[index]
}

configuration_for :: proc(settings: ^Settings, name: string, tags: []tokenizer.Token) -> (index: int, ok: bool) {
	for configuration, i in settings.configurations {
		if belongs_to_target(name, tags, configuration.target) {
			return i, true
		}
	}
	return
}
