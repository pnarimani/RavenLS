package check

import "../arenas"
import "../cancellation"
import "../compiler"
import "../coroutines"
import "../index"
import "../sema"
import "../snapshot"
import "../syntax"
import "../tasks"
import "../threads"
import "../workspace"
import "base:runtime"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:sync"

Answer :: struct {
	output:    string,
	messages:  string,
	exit_code: int,
}

Interruption :: struct {
	stop: cancellation.Token,
	slot: compiler.Process_Slot,
}

interrupt :: proc(interruption: ^Interruption) {
	cancellation.cancel(&interruption.stop)
	compiler.request_cancellation(&interruption.slot)
}

@(private)
Job :: struct {
	heap:         runtime.Allocator,
	arena:        virtual.Arena,
	allocator:    runtime.Allocator,
	selection:    Selection,
	settings:     ^workspace.Settings,
	using contents: Contents,

	files:        arenas.Pool,
	configs:      arenas.Pool,
	listings:     arenas.Pool,
	indexes:      arenas.Pool,
	sources:      workspace.Sources,
	reader:       workspace.Bulk_Reader,
	semantics:    sema.Cache,
	workers:      tasks.Pool,
	running:      sync.Wait_Group,
	interruption: ^Interruption,
	view:         ^snapshot.View,
	indexed_view: ^snapshot.View,
	reach:        coroutines.Reach,

	mutex:        sync.Mutex,
	found:        [dynamic]Found,
	notes:        [dynamic]string,
	compiled:     Compiled,
	failure:      string,
}

@(private)
Compiled :: struct {
	found:      [dynamic]Found,
	notes:      [dynamic]string,
	hidden:     map[string]bool,
	file_count: int,
}

run :: proc(arguments: []string, directory: string, worker_count := 0, interruption: ^Interruption = nil, allocator := context.allocator) -> Answer {
	read, problem := read_arguments(arguments, context.temp_allocator)
	if read.wants_help {
		return {output = strings.clone(HELP, allocator)}
	}
	job := new(Job)
	defer free(job)
	uninterrupted: Interruption
	job.interruption = interruption if interruption != nil else &uninterrupted
	job.heap = context.allocator
	job.allocator = virtual.arena_allocator(&job.arena)
	defer virtual.arena_destroy(&job.arena)
	if problem != "" {
		job.failure = fmt.aprintf("%s. Try: ravenls check --help", problem, allocator = job.allocator)
	} else {
		job.selection, job.failure = select(read.paths, directory, job.allocator)
	}

	report: Report
	if job.failure == "" {
		job.found = make([dynamic]Found, job.allocator)
		job.notes = make([dynamic]string, job.allocator)
		examine(job, worker_count if worker_count > 0 else clamp(os.get_processor_core_count(), 2, 16))
		report = {findings_of(job, workspace.canonical_path(directory, context.temp_allocator)), job.compiled.file_count, len(job.compiled.hidden), job.notes[:], ""}
	}
	if cancellation.is_cancelled(&job.interruption.stop) {
		return {exit_code = 2}
	}
	report.failure = job.failure
	exit_code := exit_code_of(report)
	if read.writes_json {
		return {write_json(report, allocator), "", exit_code}
	}
	output, messages := write_text(report, allocator)
	return {output, messages, exit_code}
}

@(private = "file")
examine :: proc(job: ^Job, worker_count: int) {
	arenas.init(&job.configs, workspace.SETTINGS_ARENA_LIMITS)
	defer arenas.destroy(&job.configs)
	job.settings = workspace.load_settings(&job.configs, {job.selection.project})
	defer workspace.release_settings(job.settings)
	for problem in job.settings.problems {
		add_note(job, &job.notes, problem)
	}
	if !job.settings.is_readable {
		job.failure = "Nothing was checked, because the settings of the project could not be read."
		return
	}
	problem: string
	job.contents, problem = find_contents(job.selection, job.settings, job.allocator)
	if problem != "" {
		job.failure = problem
		return
	}
	if len(job.nested_projects) > 0 {
		names := make([]string, len(job.nested_projects), context.temp_allocator)
		for project, i in job.nested_projects {
			names[i] = workspace.relative_path(job.selection.current, project, context.temp_allocator)
		}
		add_note(job, &job.notes, fmt.tprintf("These folders have their own %s, so they were left out: %s. Check them on their own.", workspace.CONFIG_NAME, strings.join(names, ", ", context.temp_allocator)))
	}

	arenas.init(&job.files, syntax.ARENA_LIMITS)
	defer arenas.destroy(&job.files)
	arenas.init(&job.listings, workspace.LISTINGS_ARENA_LIMITS)
	defer arenas.destroy(&job.listings)
	workspace.init_sources(&job.sources, &job.files)
	defer workspace.destroy_sources(&job.sources)
	listings := workspace.create_listings(&job.listings, job.settings.target, nil)
	defer workspace.release_listings(listings)
	job.view = snapshot.create({settings = job.settings, listings = listings, sources = &job.sources})
	defer snapshot.release(job.view)

	compiling := threads.start(job, compile)
	if job.settings.warns_about_coroutines {
		look_for_mistakes(job, listings, worker_count)
	}
	threads.join(compiling)
	threads.destroy(compiling)
	for found in job.compiled.found {
		add_finding(job, &job.found, found)
	}
	for note in job.compiled.notes {
		add_note(job, &job.notes, note)
	}
	if job.compiled.file_count == 0 {
		job.failure = fmt.aprintf("Nothing was checked, because none of this code is built for %s.", job.settings.target.name, allocator = job.allocator)
	}
}

@(private = "file")
look_for_mistakes :: proc(job: ^Job, listings: ^workspace.Listings, worker_count: int) {
	arenas.init(&job.indexes, index.ARENA_LIMITS)
	defer arenas.destroy(&job.indexes)
	workspace.init_bulk_reader(&job.reader)
	defer workspace.destroy_bulk_reader(&job.reader)
	sema.init_cache(&job.semantics)
	defer sema.destroy_cache(&job.semantics)
	tasks.start(&job.workers, worker_count)
	defer tasks.stop(&job.workers)
	built := build_index(job)
	defer index.release(built)
	job.indexed_view = snapshot.create({settings = job.settings, listings = listings, sources = &job.sources, index = built})
	defer snapshot.release(job.indexed_view)
	find_mistakes(job)
}

@(private)
start_task :: proc(job: ^Job, run: proc(data: rawptr), data: rawptr) {
	tasks.submit(&job.workers, .Interactive, run, data)
}
