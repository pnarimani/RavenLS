package compiler

import "../files"
import "../snapshot"
import "../syntax"
import "../text"
import "../trace"
import "../workspace"
import format "core:odin/tool-format"
import "core:os"
import "core:slice"
import "core:strings"

Reading :: struct {
	graph:          ^Graph,
	view:           ^snapshot.View,
	uses_open_text: bool,
	encoding:       text.Encoding,
}

File_Problems :: struct {
	file:       ^syntax.File,
	is_library: bool,
	problems:   []Problem,
}

Collected :: struct {
	files:          []File_Problems,
	broken:         []string,
	outdated:       []string,
	is_syntax_only: bool,
}

@(private = "file")
Sources_Seen :: struct {
	using reading: Reading,
	files:         map[string]^syntax.File,
}

@(private = "file")
file_seen :: proc(seen: ^Sources_Seen, path: string) -> ^syntax.File {
	if file, is_known := seen.files[path]; is_known {
		return file
	}
	file: ^syntax.File
	canonical := workspace.canonical_path(path, context.temp_allocator)
	if seen.uses_open_text {
		if open_file := snapshot.find_open_file(seen.view, canonical); open_file != nil {
			file = syntax.retain(open_file)
		}
	}
	if file == nil {
		file, _ = files.read(seen.view.root, canonical)
	}
	seen.files[path] = file
	return file
}

collect_problems :: proc(reading: Reading, covered: []string, report: format.Diagnostics, stamps: map[string]workspace.Stamp, allocator := context.allocator) -> (collected: Collected) {
	trace.zone("compiler: collect problems")
	allocator := allocator
	context.allocator = context.temp_allocator
	view := reading.view
	seen := Sources_Seen{reading, make(map[string]^syntax.File)}
	defer for _, file in seen.files {
		if file != nil {
			syntax.release(file)
		}
	}

	collected.is_syntax_only = is_syntax_only(report)
	broken := make([dynamic]string)
	changed := make([dynamic]string)
	grouped := make(map[^syntax.File][dynamic]Problem)
	order := make([dynamic]^syntax.File)
	lookup := Code_Lookup{&seen, proc(data: rawptr, path: string) -> (code: string, ok: bool) {
		file := file_seen((^Sources_Seen)(data), path)
		return file.text if file != nil else "", file != nil
	}}
	for reported in report.errors {
		if reported.pos.file == "" {
			continue
		}
		file := file_seen(&seen, reported.pos.file)
		if file == nil {
			continue
		}
		if stamp, is_tracked := stamps[file.path]; is_tracked {
			if now, _ := workspace.stamp_of(file.path); now != stamp && !slice.contains(changed[:], file.path) {
				append(&changed, strings.clone(file.path, allocator))
			}
		}
		is_foreign := workspace.is_library(view.settings, os.dir(file.path))
		if is_foreign && reported.type == "warning" {
			continue
		}
		if file not_in grouped {
			grouped[file] = make([dynamic]Problem, allocator)
			append(&order, file)
		}
		problem := problem_from(reported, file.text, lookup, allocator)
		locate_related(&seen, &problem, reading.encoding, allocator)
		append(&grouped[file], problem)
		if problem.is_syntax && (len(broken) == 0 || broken[len(broken) - 1] != file.path) {
			append(&broken, file.path)
		}
	}
	if len(changed) > 0 {
		collected.outdated = changed[:]
		return
	}
	for repeated in repeated_missing_imports(&seen, covered, report) {
		if repeated.file not_in grouped {
			grouped[repeated.file] = make([dynamic]Problem, allocator)
			append(&order, repeated.file)
		}
		problem := repeated.problem
		problem.message = strings.clone(problem.message, allocator)
		append(&grouped[repeated.file], problem)
		if !slice.contains(broken[:], repeated.file.path) {
			append(&broken, repeated.file.path)
		}
	}

	collected.files = make([]File_Problems, len(order), allocator)
	for file, i in order {
		collected.files[i] = {syntax.retain(file), workspace.is_library(view.settings, os.dir(file.path)), grouped[file][:]}
	}
	collected.broken = broken[:]
	return
}

@(private = "file")
Missing_Import :: struct {
	file:    ^syntax.File,
	problem: Problem,
}

@(private = "file")
repeated_missing_imports :: proc(seen: ^Sources_Seen, covered: []string, report: format.Diagnostics) -> []Missing_Import {
	MISSING :: SYNTAX_PREFIX + "Path does not exist: "
	Place :: struct {
		file:      ^syntax.File,
		directory: string,
	}
	settings := seen.view.settings
	missing := make(map[string]bool)
	reported_places := make(map[Place]bool)
	for reported in report.errors {
		if reported.pos.file == "" || len(reported.msgs) == 0 || !strings.has_prefix(reported.msgs[0], MISSING) {
			continue
		}
		file := file_seen(seen, reported.pos.file)
		if file == nil {
			continue
		}
		path := strings.trim_space(reported.msgs[0][len(MISSING):])
		directory := workspace.resolve_import(settings, os.dir(file.path), path, context.temp_allocator) or_continue
		missing[directory] = true
		reported_places[{file, directory}] = true
	}

	found := make([dynamic]Missing_Import)
	if len(missing) == 0 {
		return nil
	}
	for directory in covered {
		node := find_node(seen.graph, directory)
		if node == nil || node.is_library {
			continue
		}
		for recorded in node.files {
			if !recorded.is_buildable || !imports_any(recorded, missing) {
				continue
			}
			file := file_seen(seen, recorded.path)
			if file == nil {
				continue
			}
			for imported in syntax.list_imports(file, context.temp_allocator) {
				target := workspace.resolve_import(settings, directory, imported.path, context.temp_allocator) or_continue
				place := Place{file, target}
				if target not_in missing || place in reported_places {
					continue
				}
				reported_places[place] = true
				start, end := range_at(file.text, imported.declaration.pos.offset)
				message := strings.concatenate({MISSING[len(SYNTAX_PREFIX):], imported.path})
				append(&found, Missing_Import{file, {start = start, end = end, severity = .Error, is_syntax = true, message = message}})
			}
		}
	}
	return found[:]
}

@(private = "file")
imports_any :: proc(file: Code_File, directories: map[string]bool) -> bool {
	for imported in file.imports {
		if imported.directory in directories {
			return true
		}
	}
	return false
}

@(private = "file")
locate_related :: proc(seen: ^Sources_Seen, problem: ^Problem, encoding: text.Encoding, allocator := context.allocator) {
	for &related in problem.related {
		file := file_seen(seen, related.path)
		related.path = strings.clone(file.path, allocator)
		related.version = file.id
		related.location = {strings.clone(file.uri, allocator), text.range_at(file.text, file.lines, related.start, related.end, encoding)}
	}
}

@(private = "file")
is_syntax_only :: proc(report: format.Diagnostics) -> bool {
	has_syntax_error := false
	for reported in report.errors {
		if reported.pos.file == "" || len(reported.msgs) == 0 {
			continue
		}
		if !strings.has_prefix(reported.msgs[0], SYNTAX_PREFIX) {
			return false
		}
		has_syntax_error = true
	}
	return has_syntax_error
}
