package traces

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

HELP :: `Usage: trace-report <trace> [options]

Shows a trace as a hierarchy of zones, as text. A frame is one measurement of a
benchmark, or one request. Its hierarchy has the work of every thread during it.
Without options, it shows all frames together and names the slow ones.

  --frame <frame>       Show one frame: typical, p99, slowest or its number
  --against <frame>     Compare the --frame with another one
  --against <trace>     Compare with the same frames of another trace
  --only <text>         Only frames of the benchmarks or methods that contain it
  --zone <name>         Make each zone with this name a frame
  --least <percentage>  Sum up zones below this part of a frame, 1 by default
  --help                Show this text
`

@(private = "file")
SLOWEST_COUNT :: 5

Answer :: struct {
	output, problem: string,
}

@(private = "file")
Options :: struct {
	path, frame, against: string,
	using choice:         Choice,
	least:                f64,
	wants_help:           bool,
}

@(private = "file")
Source :: struct {
	path:   string,
	trace:  Trace,
	zone:   string,
	frames: []Frame,
}

run :: proc(arguments: []string, allocator := context.allocator) -> (answer: Answer) {
	context.allocator = allocator
	context.temp_allocator = allocator
	options: Options
	if options, answer.problem = read_options(arguments); answer.problem != "" {
		return
	}
	if options.wants_help {
		answer.output = HELP
		return
	}
	builder := strings.builder_make()
	if answer.problem = report(&builder, options); answer.problem == "" {
		answer.output = strings.to_string(builder)
	}
	return
}

@(private = "file")
read_options :: proc(arguments: []string) -> (options: Options, problem: string) {
	options.least = 1
	for i := 0; i < len(arguments); i += 1 {
		argument := arguments[i]
		target: ^string
		least: string
		switch argument {
		case "--help", "-h":
			options.wants_help = true
			return
		case "--frame":
			target = &options.frame
		case "--against":
			target = &options.against
		case "--only":
			target = &options.only
		case "--zone":
			target = &options.zone
		case "--least":
			target = &least
		case:
			if strings.has_prefix(argument, "-") {
				return options, fmt.tprintf("unknown option %s", argument)
			}
			if options.path != "" {
				return options, "name one trace, and the other after --against"
			}
			options.path = argument
			continue
		}
		i += 1
		if i == len(arguments) || arguments[i] == "" {
			return options, fmt.tprintf("%s needs a value", argument)
		}
		target^ = arguments[i]
		if least != "" {
			percentage, is_number := strconv.parse_f64(least)
			if !is_number || !(percentage >= 0) {
				return options, fmt.tprintf("--least needs a percentage, not %s", least)
			}
			options.least = percentage
		}
	}
	if options.path == "" {
		return options, "name a trace"
	}
	return
}

@(private = "file")
load :: proc(path: string, choice: Choice) -> (source: Source, problem: string) {
	data, error := os.read_entire_file(path, context.allocator)
	if error != nil {
		return {}, fmt.tprintf("cannot read %s", path)
	}
	source.path = path
	source.trace, problem = read(data)
	if problem != "" {
		return {}, fmt.tprintf("%s %s", path, problem)
	}
	found: bool
	if source.zone, found = zone_of_frames(source.trace, choice.zone); !found {
		return {}, fmt.tprintf("no zone is called %s", choice.zone)
	}
	if source.zone == "" {
		source.frames = make([]Frame, 1)
		source.frames[0] = whole(source.trace)
		return
	}
	source.frames = only_labelled(find_frames(source.trace, source.zone), choice.only)
	if len(source.frames) == 0 {
		return {}, fmt.tprintf("no frame of %s contains %s", source.zone, choice.only)
	}
	return
}

@(private = "file")
report :: proc(builder: ^strings.Builder, options: Options) -> (problem: string) {
	compares_frames := options.against != "" && is_name_of_frame(options.against)
	source, other: Source
	if source, problem = load(options.path, options.choice); problem != "" {
		return
	}
	if compares_frames && options.frame == "" {
		return fmt.tprintf("choose a --frame to compare with %s", options.against)
	}
	other = source
	if options.against != "" && !compares_frames {
		if other, problem = load(options.against, options.choice); problem != "" {
			return
		}
	}
	write_state(builder, source)
	if other.path != source.path {
		write_state(builder, other)
	}
	if source.zone == "" {
		if options.frame != "" {
			return "the trace has no frames, name a --zone"
		}
	} else if options.frame == "" || !is_number(options.frame) {
		kinds := group_by_label(source.frames)
		if options.frame == "" || len(kinds) > 1 {
			write_kinds(builder, kinds)
		}
		if len(kinds) > 1 {
			strings.write_string(builder, "\nChoose one of them with --only to see its hierarchy.\n")
			return
		}
	}
	mine, theirs: Hierarchy
	is_single := options.frame != "" || source.zone == ""
	if is_single {
		frame := source.frames[0]
		opposite := other.frames[0]
		if options.frame != "" {
			if frame, problem = choose_frame(source.frames, options.frame); problem != "" {
				return
			}
			if opposite, problem = choose_frame(other.frames, options.against if compares_frames else options.frame); problem != "" {
				return
			}
		}
		write_frame(builder, source, frame)
		add_frame(&mine, source.trace, frame)
		if options.against != "" {
			strings.write_string(builder, "against ")
			write_frame(builder, other, opposite)
			add_frame(&theirs, other.trace, opposite)
		}
	} else {
		if problem = add_undisturbed(&mine, source); problem != "" {
			return
		}
		if options.against != "" {
			if problem = add_undisturbed(&theirs, other); problem != "" {
				return
			}
		}
	}
	strings.write_string(builder, "\n")
	sort_all_times(&mine)
	sort_all_times(&theirs)
	table: Table
	switch {
	case options.against != "":
		compare_hierarchies(&table, &mine, &theirs, options.least, is_single)
	case is_single:
		show_frame(&table, &mine, options.least)
	case:
		show_all_frames(&table, &mine, options.least)
	}
	write_table(builder, table)
	return
}

@(private = "file")
is_number :: proc(text: string) -> bool {
	_, ok := strconv.parse_int(text, 10)
	return ok
}

@(private = "file")
add_undisturbed :: proc(hierarchy: ^Hierarchy, source: Source) -> (problem: string) {
	for frame in source.frames {
		if !frame.is_disturbed {
			add_frame(hierarchy, source.trace, frame)
		}
	}
	return "" if hierarchy.frame_count > 0 else "the trace was being written during every frame"
}

@(private = "file")
write_state :: proc(builder: ^strings.Builder, source: Source) {
	fmt.sbprintf(builder, "%s\n", source.path)
	if source.trace.is_cut {
		strings.write_string(builder, "The trace is cut off or damaged, and is shown as far as it can be read.\n")
	}
	if source.trace.unfinished > 0 {
		fmt.sbprintf(builder, "%d zones never ended, and count until the last time of their thread.\n", source.trace.unfinished)
	}
	disturbed := 0
	for frame in source.frames {
		disturbed += 1 if frame.is_disturbed else 0
	}
	if disturbed > 0 {
		fmt.sbprintf(builder, "%d left out of %d frames, because the trace was being written during them.\n", disturbed, len(source.frames))
	}
}

@(private = "file")
write_frame :: proc(builder: ^strings.Builder, source: Source, frame: Frame) {
	if frame.thread < 0 {
		fmt.sbprintf(builder, "the whole trace, %s ms\n", milliseconds(frame.end - frame.start))
		return
	}
	fmt.sbprintf(builder, "frame %d, %s ms, %s", frame.number, milliseconds(frame.end - frame.start), frame.label)
	fmt.sbprintf(builder, "%s\n", ", disturbed by writing the trace" if frame.is_disturbed else "")
}

@(private = "file")
write_kinds :: proc(builder: ^strings.Builder, kinds: []Kind) {
	table := Table {
		headers = {"frames of", "frames", "p50 ms", "p99 ms", "slowest ms"},
	}
	strings.write_string(builder, "\n")
	for kind in kinds {
		sorted := from_fast_to_slow(kind.frames)
		if len(sorted) == 0 {
			add_row(&table, 0, kind.label, {"0", "", "", ""})
			continue
		}
		p50, p99, slowest := percentile(sorted, 50), percentile(sorted, 99), sorted[len(sorted) - 1]
		add_row(
			&table,
			0,
			kind.label,
			{
				fmt.tprint(len(sorted)),
				milliseconds(p50.end - p50.start),
				milliseconds(p99.end - p99.start),
				milliseconds(slowest.end - slowest.start),
			},
		)
	}
	write_table(builder, table)
	if len(kinds) > 1 {
		return
	}
	sorted := from_fast_to_slow(kinds[0].frames)
	if len(sorted) == 0 {
		return
	}
	fmt.sbprintf(builder, "\ntypical: frame %d\np99: frame %d\nslowest: ", percentile(sorted, 50).number, percentile(sorted, 99).number)
	for i in 0 ..< min(SLOWEST_COUNT, len(sorted)) {
		frame := sorted[len(sorted) - 1 - i]
		fmt.sbprintf(builder, "%sframe %d (%s ms)", ", " if i > 0 else "", frame.number, milliseconds(frame.end - frame.start))
	}
	strings.write_string(builder, "\n")
}
