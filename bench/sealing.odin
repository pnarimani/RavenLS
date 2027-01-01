package bench

import "../src/sema"
import "../src/snapshot"
import "../src/workspace"
import "../tests/testkit"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"

Sealing :: struct {
	package_name: string,
	files:        int,
	symbols:      int,
	ms:           f64,
	is_complete:  bool,
}

@(private = "file")
Sealer :: struct {
	resolver: ^testkit.Resolver,
	done:     map[string]bool,
	measured: map[string]string,
	results:  [dynamic]Sealing,
}

measure_sealing :: proc() {
	chosen, _ := find_workspace("large")
	if !prepare(chosen) {
		fmt.eprintln("could not prepare the large workspace")
		os.exit(1)
	}
	directory := directory_of_workspace(chosen)
	sealer: Sealer
	sealer.resolver = testkit.open_resolver(directory)
	sema.limit_cache(&sealer.resolver.cache, 1 << 40, 1 << 40, 1)
	settings := sealer.resolver.view.settings
	for collection in settings.collections {
		if collection.name == "core" || collection.name == "vendor" {
			collect(&sealer, collection.path, collection.name)
		}
	}
	collect(&sealer, directory, "large")
	for universal in ([]string{"base:runtime", "base:builtin", "base:intrinsics"}) {
		if found, is_resolved := workspace.resolve_import(settings, "", universal, context.allocator); is_resolved {
			seal(&sealer, found)
		}
	}
	names, _ := slice.map_keys(sealer.measured)
	slice.sort(names)
	for name in names {
		seal(&sealer, name)
		free_all(context.temp_allocator)
	}
	slice.sort_by(sealer.results[:], proc(a, b: Sealing) -> bool {
		return a.package_name < b.package_name
	})
	write_results(SEALING, sealer.results[:])
	report_slowest(sealer.results[:])
}

@(private = "file")
collect :: proc(sealer: ^Sealer, root, collection: string) {
	for found in workspace.survey_packages(root, nil) {
		relative := strings.trim_left(strings.trim_prefix(found.directory, root), "/\\")
		sealer.measured[strings.clone(found.directory)] = fmt.aprintf("%s:%s", collection, relative)
	}
}

@(private = "file")
seal :: proc(sealer: ^Sealer, directory: string) {
	if sealer.done[directory] {
		return
	}
	sealer.done[strings.clone(directory)] = true
	session := &sealer.resolver.session
	for imported in sema.imported_by(session, directory, context.temp_allocator) {
		seal(sealer, strings.clone(imported))
	}
	started := time.tick_now()
	symbols, is_complete := sema.resolve_package(session, directory)
	elapsed := time.tick_since(started)
	if !is_complete {
		fmt.eprintfln("%s could not be resolved completely", directory)
	}
	if name, is_measured := sealer.measured[directory]; is_measured {
		files := len(snapshot.package_files(sealer.resolver.view, directory))
		append(&sealer.results, Sealing{name, files, symbols, time.duration_milliseconds(elapsed), is_complete})
	}
}

@(private = "file")
report_slowest :: proc(results: []Sealing) {
	sorted := slice.clone(results)
	slice.sort_by(sorted, proc(a, b: Sealing) -> bool {
		return a.ms > b.ms
	})
	fmt.printfln("sealed %d packages; the slowest:", len(sorted))
	for sealing in sorted[:min(len(sorted), 10)] {
		fmt.printfln("%10.3f ms %6d symbols %4d files  %s", sealing.ms, sealing.symbols, sealing.files, sealing.package_name)
	}
	for sealing in sorted {
		if strings.has_prefix(sealing.package_name, "large:") {
			fmt.printfln("slowest in large: %.3f ms %s", sealing.ms, sealing.package_name)
			break
		}
	}
}
