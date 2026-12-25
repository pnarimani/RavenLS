package testkit

import "../../src/arenas"
import "../../src/coroutines"
import "../../src/index"
import "../../src/snapshot"
import "../../src/syntax"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

expect_coroutine_problems :: proc(t: ^testing.T, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	marked := parse_or_report(t, source, loc, {"warning", "hint", "cause"})
	if len(marked) == 0 {
		return
	}
	library, _ := parse_project(COROUTINE_LIBRARY)
	files := slice.concatenate([][]Project_File{marked, library})
	directory := create_directory(files)
	defer remove_directory(directory)
	configure_odin_root(directory, ODIN_ROOT)
	indexes: arenas.Pool
	arenas.init(&indexes, index.ARENA_LIMITS)
	defer arenas.destroy(&indexes)
	resolver := open_resolver(directory)
	defer close_resolver(resolver)
	index_project(resolver, files, &indexes)

	reach := coroutines.reach_of(resolver.view.index)
	actual := slice.clone(marked)
	shows_causes := false
	for file in marked {
		for range in file.source.ranges {
			shows_causes ||= range.label == "cause"
		}
	}
	for &file in actual {
		file.source.ranges = nil
	}
	for &file in actual {
		held := snapshot.hold_file(&resolver.files, path_in(resolver.directory, file.path))
		for finding in coroutines.find(&resolver.session, held, reach) {
			add_range(&file, {"hint" if finding.is_hint else "warning", finding.message, finding.start, finding.end})
			for cause in (finding.causes if shows_causes else nil) {
				for &other in actual {
					if path_in(resolver.directory, other.path) == cause.path {
						add_range(&other, {"cause", cause.message, cause.start, cause.end})
					}
				}
			}
		}
	}
	for &file, i in actual {
		if !are_same_ranges(marked[i].source.ranges, file.source.ranges) {
			report(t, loc, "other problems were found.\n--- expected\n%s\n--- actual\n%s", render_project(marked), render_project(actual))
			return
		}
	}
}

expect_no_coroutine_problems :: proc(t: ^testing.T, source: string, loc := #caller_location) {
	expect_coroutine_problems(t, source, loc)
}

index_project :: proc(resolver: ^Resolver, files: []Project_File, indexes: ^arenas.Pool) {
	drafts := make([dynamic]index.Draft)
	for file in files {
		if strings.has_suffix(file.path, ".odin") {
			path := path_in(resolver.directory, file.path)
			parsed := syntax.create(&resolver.documents, path, 1, file.source.text)
			defer syntax.release(parsed)
			append(&drafts, index.draft_file(parsed, {directory = os.dir(path), is_in_workspace = true}, resolver.view.settings))
		}
	}
	segment := index.create_segment(indexes, drafts[:])
	indexed := index.create(indexes, {segment})
	index.release_segment(segment)
	end_resolving(resolver)
	closed := resolver.view
	contents := closed^
	contents.index = indexed
	context.allocator = closed.allocator
	resolver.view = snapshot.create(contents)
	index.release(indexed)
	snapshot.release(closed)
	begin_resolving(resolver)
}

@(private = "file")
add_range :: proc(file: ^Project_File, range: Marked_Range) {
	for known in file.source.ranges {
		if known == range {
			return
		}
	}
	file.source.ranges = slice.concatenate([][]Marked_Range{file.source.ranges, {range}})
}

@(private = "file")
are_same_ranges :: proc(expected, actual: []Marked_Range) -> bool {
	order :: proc(a, b: Marked_Range) -> bool {
		if a.start != b.start {
			return a.start < b.start
		}
		if a.end != b.end {
			return a.end > b.end
		}
		return a.label < b.label
	}
	if len(expected) != len(actual) {
		return false
	}
	slice.sort_by(expected, order)
	slice.sort_by(actual, order)
	for range, i in expected {
		found := actual[i]
		if range.label != found.label || range.start != found.start || range.end != found.end || !strings.contains(found.message, range.message) {
			return false
		}
	}
	return true
}

