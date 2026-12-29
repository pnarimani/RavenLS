package workspace

import "../arenas"
import "../format"
import "../syntax"
import "../trace"
import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:time"

CONFIG_NAME :: "ravenls.json"

SETTINGS_ARENA_LIMITS :: arenas.Limits {
	kind       = .Growing,
	reserve    = 256 << 10,
	keep_bytes = 256 << 10,
	max_free   = 16,
}

Collection :: struct {
	name: string,
	path: string,
}

Define :: struct {
	name:  string,
	value: string,
}

Check_Delay :: struct {
	plugged_in: Maybe(time.Duration),
	battery:    Maybe(time.Duration),
}

Settings :: struct {
	roots:                  []string,
	odin_root:              string,
	collections:            []Collection,
	aliases:                []Root_Alias,
	using configuration:    Configuration,
	configurations:         []Configuration,
	project_count:          int,
	variants:               []^Settings,
	owner:                  ^Settings,
	configuration_index:    int,
	style:                  format.Style,
	excluded:               []string,
	hints:                  Inlay_Hints,
	greys_inactive:         bool,
	warns_about_coroutines: bool,
	builds:                 []Build,
	check_delay:            Check_Delay,
	problems:               []string,
	is_readable:            bool,
	arena:                  ^virtual.Arena,
	pool:                   ^arenas.Pool,
	reference_count:        int,
	compiled:               Compiled_Files,
	resolved:               Resolved_Imports,
}

MAX_RESOLVED_IMPORTS :: 4096

Resolved_Imports :: struct {
	mutex:      sync.Mutex,
	arena:      virtual.Arena,
	paths:      map[string]string,
	generation: int,
}

MAX_COMPILED_FILES :: 4096

Compiled_Files :: struct {
	mutex: sync.Mutex,
	arena: virtual.Arena,
	files: map[Compiled_Key]Compiled_File,
}

Compiled_Key :: struct {
	configuration: int,
	file:          syntax.File_Id,
}

Compiled_File :: struct {
	is_active: bool,
	names:     map[string]bool,
}

Compiled_Name :: struct {
	is_active:        bool,
	is_declared:      bool,
	is_unconditional: bool,
}

@(private)
Config_File :: struct {
	odin_root:             string,
	collections:           map[string]string,
	target:                string,
	defines:               map[string]json.Value,
	check_flags:           []string,
	profiles:              map[string]Profile_Config,
	default_profile:       string,
	format:                Format_Config,
	exclude:               []string,
	inlay_hints:           Inlay_Hints_Config,
	grey_inactive_code:    bool,
	warn_about_coroutines: bool,
	check_delay:           json.Value,
	package_path:          string `json:"package"`,
	build_flags:           []string,
	args:                  json.Value,
	cwd:                   string,
}

@(private = "file")
LONGEST_CHECK_DELAY :: 5_000

@(private = "file")
DEFAULT_CONFIG :: Config_File {
	grey_inactive_code    = true,
	warn_about_coroutines = true,
}

load_settings :: proc(pool: ^arenas.Pool, roots: []string) -> ^Settings {
	trace.zone("workspace: load settings")
	arena := arenas.acquire(pool)
	context.allocator = virtual.arena_allocator(arena)
	settings := new(Settings)
	settings.arena = arena
	settings.pool = pool
	settings.reference_count = 1
	settings.is_readable = true
	settings.roots = make([]string, len(roots))
	for root, i in roots {
		settings.roots[i] = canonical_path(root)
	}

	problems := make([dynamic]string)
	config := DEFAULT_CONFIG
	config_directory: string
	if content, directory, found := read_config(settings.roots); found {
		config, settings.is_readable = parse_config(content, &problems)
		config_directory = directory
	}

	environment_root := os.get_env("ODIN_ROOT", context.temp_allocator)
	configured_root := join(config_directory, config.odin_root) if config.odin_root != "" else ""
	aliases := make([dynamic]Root_Alias)
	odin_root, root_problem := find_odin_root(configured_root, environment_root)
	settings.odin_root = odin_root.canonical
	keep_drive(&aliases, odin_root)
	if root_problem != "" {
		append(&problems, root_problem)
	}

	settings.target = host_target()
	if config.target != "" {
		if target, known := parse_target(config.target); known {
			settings.target = target
		} else {
			append(&problems, fmt.aprintf("%s: unknown target %q", CONFIG_NAME, config.target))
		}
	}
	settings.collections = list_collections(settings.odin_root, config_directory, config.collections, &aliases)
	settings.aliases = aliases[:]
	settings.defines = list_defines(config.defines, &problems)
	settings.check_flags = config.check_flags
	set_up_configurations(settings, config.profiles, config.default_profile, &problems)
	top_build := Build_Config{config.package_path, config.build_flags, config.args, config.cwd}
	set_up_builds(settings, config_directory, top_build, config.profiles, config.default_profile, &problems)
	settings.style = read_style(config.format, &problems)
	settings.excluded = list_excluded(config_directory, config.exclude)
	settings.hints = read_hints(config.inlay_hints)
	settings.greys_inactive = config.grey_inactive_code
	settings.warns_about_coroutines = config.warn_about_coroutines
	settings.check_delay = read_check_delay(config.check_delay, &problems)
	settings.problems = problems[:]
	create_variants(settings)
	return settings
}

@(private = "file")
read_check_delay :: proc(value: json.Value, problems: ^[dynamic]string) -> (delay: Check_Delay) {
	places, has_places := value.(json.Object)
	if !has_places {
		both := read_delay("check_delay", value, problems)
		return {both, both}
	}
	for name in places {
		if name != "plugged_in" && name != "battery" {
			append(problems, fmt.aprintf("%s: unknown setting \"check_delay.%s\"", CONFIG_NAME, name))
		}
	}
	delay.plugged_in = read_delay("check_delay.plugged_in", places["plugged_in"], problems)
	delay.battery = read_delay("check_delay.battery", places["battery"], problems)
	return
}

@(private = "file")
read_delay :: proc(name: string, value: json.Value, problems: ^[dynamic]string) -> Maybe(time.Duration) {
	if is_unset(value) {
		return nil
	}
	number, is_number := whole_number(value)
	if !is_number || number < 0 || number > LONGEST_CHECK_DELAY {
		append(problems, fmt.aprintf("%s: setting %q must be between 0 and %d", CONFIG_NAME, name, LONGEST_CHECK_DELAY))
		return nil
	}
	return time.Duration(number) * time.Millisecond
}

retain_settings :: proc(settings: ^Settings) -> ^Settings {
	owner := settings.owner if settings.owner != nil else settings
	sync.atomic_add(&owner.reference_count, 1)
	return settings
}

release_settings :: proc(settings: ^Settings) {
	owner := settings.owner if settings.owner != nil else settings
	if sync.atomic_sub(&owner.reference_count, 1) == 1 {
		virtual.arena_destroy(&owner.compiled.arena)
		virtual.arena_destroy(&owner.resolved.arena)
		arenas.release(owner.pool, owner.arena)
	}
}

resolve_import :: proc(settings: ^Settings, importing_directory, import_path: string, allocator := context.allocator) -> (directory: string, ok: bool) {
	colon := strings.index_byte(import_path, ':')
	if colon < 0 {
		return resolved_import(settings, join(importing_directory, import_path, context.temp_allocator), allocator), true
	}
	for collection in settings.collections {
		if collection.name == import_path[:colon] {
			return resolved_import(settings, join(collection.path, import_path[colon + 1:], context.temp_allocator), allocator), true
		}
	}
	return "", false
}

forget_resolved_imports :: proc(settings: ^Settings) {
	cache := &(settings.owner if settings.owner != nil else settings).resolved
	sync.guard(&cache.mutex)
	forget_all(cache)
}

@(private = "file")
forget_all :: proc(cache: ^Resolved_Imports) {
	virtual.arena_free_all(&cache.arena)
	cache.paths = nil
	cache.generation += 1
}

@(private = "file")
resolved_import :: proc(settings: ^Settings, path: string, allocator := context.allocator) -> string {
	cache := &(settings.owner if settings.owner != nil else settings).resolved
	known, generation, is_known := recall_import(cache, path, allocator)
	if is_known {
		return known
	}
	found := canonical_path(path, allocator)
	sync.guard(&cache.mutex)
	if generation == cache.generation {
		if len(cache.paths) >= MAX_RESOLVED_IMPORTS {
			forget_all(cache)
		}
		context.allocator = virtual.arena_allocator(&cache.arena)
		if cache.paths == nil {
			cache.paths = make(map[string]string)
		}
		cache.paths[strings.clone(path)] = strings.clone(found)
	}
	return found
}

@(private = "file")
recall_import :: proc(cache: ^Resolved_Imports, path: string, allocator := context.allocator) -> (found: string, generation: int, is_known: bool) {
	sync.guard(&cache.mutex)
	stored: string
	stored, is_known = cache.paths[path]
	if is_known {
		found = strings.clone(stored, allocator)
	}
	return found, cache.generation, is_known
}

import_path_of :: proc(settings: ^Settings, directory: string, allocator := context.allocator) -> string {
	best: Collection
	for collection in settings.collections {
		if is_inside(directory, collection.path) && len(collection.path) > len(best.path) {
			best = collection
		}
	}
	if best.name == "" {
		return ""
	}
	rest, _ := inside_of(directory, best.path)
	folder, _ := strings.replace_all(rest, `\`, "/", context.temp_allocator)
	return strings.concatenate({best.name, ":", folder if folder != "" else "."}, allocator)
}

is_library :: proc(settings: ^Settings, directory: string) -> bool {
	for root in settings.roots {
		if is_inside(directory, root) {
			return false
		}
	}
	if is_inside(directory, settings.odin_root) {
		return true
	}
	for collection in settings.collections {
		if is_inside(directory, collection.path) {
			return true
		}
	}
	return false
}

is_inside :: proc(path, directory: string) -> bool {
	_, ok := inside_of(path, directory)
	return ok
}

find_odin_root :: proc(configured, environment: string, allocator := context.allocator) -> (root: Root_Alias, problem: string) {
	if configured != "" {
		if !is_odin_root(configured) {
			return {}, fmt.aprintf("%s: %q is not an Odin installation", CONFIG_NAME, configured, allocator = allocator)
		}
		return alias_of(join(configured, "", allocator), allocator), ""
	}
	if environment != "" && is_odin_root(environment) {
		return alias_of(join(environment, "", allocator), allocator), ""
	}
	reported, is_reported := root_on_path()
	if !is_reported {
		return {}, strings.clone("could not find Odin: put odin on the PATH, or set ODIN_ROOT or \"odin_root\" in " + CONFIG_NAME, allocator)
	}
	return alias_of(join(reported, "", allocator), allocator), ""
}

@(private = "file")
Reported_Roots :: struct {
	mutex:   sync.Mutex,
	by_path: map[string]string,
}

@(private = "file")
reported_roots: Reported_Roots

@(private = "file")
root_on_path :: proc() -> (root: string, ok: bool) {
	path := os.get_env("PATH", context.temp_allocator)
	sync.guard(&reported_roots.mutex)
	if known, is_known := reported_roots.by_path[path]; is_known && is_odin_root(known) {
		return known, true
	}
	state, output, errors, error := os.process_exec({command = {"odin", "root"}}, context.temp_allocator)
	_ = errors
	reported := strings.trim_space(string(output))
	if error != nil || !state.success || !is_odin_root(reported) {
		return
	}
	forever := runtime.heap_allocator()
	if reported_roots.by_path == nil {
		reported_roots.by_path = make(map[string]string, forever)
	}
	root = strings.clone(reported, forever)
	reported_roots.by_path[strings.clone(path, forever)] = root
	return root, true
}

@(private)
join :: proc(directory, path: string, allocator := context.allocator) -> string {
	if os.is_absolute_path(path) {
		cleaned, _ := os.clean_path(path, allocator)
		return cleaned
	}
	joined, _ := os.join_path({directory, path}, allocator)
	return joined
}

@(private = "file")
is_odin_root :: proc(path: string) -> bool {
	trace.count(.Stats)
	return path != "" && os.is_directory(join(path, "core", context.temp_allocator)) && os.is_directory(join(path, "base", context.temp_allocator))
}

@(private)
parse_config :: proc(content: []byte, problems: ^[dynamic]string) -> (config: Config_File, ok: bool) {
	config = DEFAULT_CONFIG
	error := json.unmarshal(content, &config, .JSON5, context.allocator, {.Disallow_Unknown_Fields})
	#partial switch problem in error {
	case json.Unknown_Field_Error:
		append(problems, fmt.aprintf("%s: unknown setting %q", CONFIG_NAME, problem.field))
		config = DEFAULT_CONFIG
		error = json.unmarshal(content, &config, .JSON5)
	}
	if error == nil {
		return config, true
	}
	if problem, is_type_error := error.(json.Unsupported_Type_Error); is_type_error {
		append(problems, fmt.aprintf("%s: setting %q has the wrong type", CONFIG_NAME, problem.field))
	} else {
		append(problems, CONFIG_NAME + " is not valid JSON")
	}
	return DEFAULT_CONFIG, false
}

@(private = "file")
list_collections :: proc(odin_root, config_directory: string, configured: map[string]string, aliases: ^[dynamic]Root_Alias) -> []Collection {
	collections := make([dynamic]Collection)
	for name, path in configured {
		folder := alias_of(join(config_directory, path))
		append(&collections, Collection{name, folder.canonical})
		keep_drive(aliases, folder)
	}
	if odin_root != "" {
		for name in ([]string{"base", "core", "vendor", "shared"}) {
			if name not_in configured {
				append(&collections, Collection{name, canonical_path(join(odin_root, name))})
			}
		}
	}
	slice.sort_by(collections[:], proc(a, b: Collection) -> bool {
		return a.name < b.name
	})
	return collections[:]
}

@(private = "file")
alias_of :: proc(given: string, allocator := context.allocator) -> Root_Alias {
	return {given, canonical_path(given, allocator)}
}

@(private = "file")
keep_drive :: proc(aliases: ^[dynamic]Root_Alias, folder: Root_Alias) {
	if !strings.equal_fold(volume_of(folder.given), volume_of(folder.canonical)) {
		append(aliases, folder)
	}
}

@(private = "file")
list_excluded :: proc(config_directory: string, configured: []string) -> []string {
	excluded := make([]string, len(configured))
	for folder, i in configured {
		is_name := !strings.contains_any(folder, "/\\")
		excluded[i] = folder if is_name else canonical_path(join(config_directory, folder))
	}
	return excluded
}

@(private)
list_defines :: proc(configured: map[string]json.Value, problems: ^[dynamic]string) -> []Define {
	defines := make([dynamic]Define)
	for name, value in configured {
		#partial switch content in value {
		case json.Integer, json.Float, json.Boolean, json.String:
			append(&defines, Define{name, fmt.aprint(content)})
		case:
			append(problems, fmt.aprintf("%s: define %q must be a number, a boolean or a string", CONFIG_NAME, name))
		}
	}
	slice.sort_by(defines[:], proc(a, b: Define) -> bool {
		return a.name < b.name
	})
	return defines[:]
}

compiled_name :: proc(settings: ^Settings, file: syntax.File_Id, name: string) -> (found: Compiled_Name, is_known: bool) {
	owner := settings.owner if settings.owner != nil else settings
	sync.guard(&owner.compiled.mutex)
	compiled := owner.compiled.files[{settings.configuration_index, file}] or_return
	return name_in(compiled, name), true
}

keep_compiled_file :: proc(settings: ^Settings, file: syntax.File_Id, compiled: Compiled_File, name: string) -> Compiled_Name {
	owner := settings.owner if settings.owner != nil else settings
	sync.guard(&owner.compiled.mutex)
	cache := &owner.compiled
	key := Compiled_Key{settings.configuration_index, file}
	if known, is_known := cache.files[key]; is_known {
		return name_in(known, name)
	}
	if len(cache.files) >= MAX_COMPILED_FILES {
		virtual.arena_free_all(&cache.arena)
		cache.files = nil
	}
	context.allocator = virtual.arena_allocator(&cache.arena)
	kept := Compiled_File{compiled.is_active, make(map[string]bool, len(compiled.names))}
	for declared, is_unconditional in compiled.names {
		kept.names[strings.clone(declared)] = is_unconditional
	}
	if cache.files == nil {
		cache.files = make(map[Compiled_Key]Compiled_File)
	}
	cache.files[key] = kept
	return name_in(kept, name)
}

@(private = "file")
name_in :: proc(compiled: Compiled_File, name: string) -> Compiled_Name {
	is_unconditional, is_declared := compiled.names[name]
	return {compiled.is_active, is_declared, is_unconditional}
}
