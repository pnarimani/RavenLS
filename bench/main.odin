package bench

import "../src/trace"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

FOLDER :: "bin/bench"
BASELINE :: "bench/baseline.json"
SEALING :: "bench/sealing.json"
RESULTS :: FOLDER + "/results.json"

@(private = "file")
RESULT_PREFIX :: "RESULT "

Result :: struct {
	workspace:             string,
	scenario:              string,
	runs:                  int,
	p50_ms:                f64,
	p99_ms:                f64,
	longest_owner_turn_ms: f64,
	peak_memory_mib:       f64,
	stats_per_run:         f64,
	reads_per_run:         f64,
	lists_per_run:         f64,
	serving_calls_per_run: f64,
	failure:               string,
}

main :: proc() {
	#assert(trace.COUNTS, "build the benchmarks with -define:COUNTS=true")
	arguments := os.args[1:]
	switch {
	case len(arguments) == 3 && arguments[0] == "run":
		run_child(arguments[1], arguments[2])
	case len(arguments) >= 1 && arguments[0] == "sealing":
		measure_sealing()
	case:
		filter := arguments[0] if len(arguments) > 0 else ""
		record := len(arguments) > 1 && arguments[1] == "record"
		if !run_all(filter, record) {
			os.exit(1)
		}
	}
}

@(private = "file")
run_child :: proc(workspace_name, scenario_name: string) {
	workspace, has_workspace := find_workspace(workspace_name)
	scenario, has_scenario := find_scenario(scenario_name)
	if !has_workspace || !has_scenario {
		fmt.eprintfln("no benchmark is called %s on %s", scenario_name, workspace_name)
		os.exit(2)
	}
	result := measure(workspace, scenario)
	encoded, _ := json.marshal(result)
	fmt.println(RESULT_PREFIX, string(encoded), sep = "")
}

@(private = "file")
run_all :: proc(filter: string, record: bool) -> (passed: bool) {
	passed = true
	baseline := read_results(BASELINE)
	limits, has_limits := read_limits()
	passed = has_limits
	misses := make([dynamic]string)
	results := make([dynamic]Result)
	fmt.printfln("%-32s %5s %10s %10s %10s %9s %8s %8s %8s %10s", "benchmark", "runs", "p50 ms", "p99 ms", "owner ms", "peak MiB", "stats", "reads", "lists", "p99 change")
	for workspace in WORKSPACES {
		is_prepared := false
		for scenario in SCENARIOS {
			name := fmt.aprintf("%s: %s", workspace.name, scenario.name)
			if !is_chosen(name, filter) {
				continue
			}
			if !is_prepared {
				is_prepared = prepare(workspace)
				if !is_prepared {
					fmt.eprintfln("could not prepare the %s workspace", workspace.name)
					passed = false
					break
				}
			}
			result := run_apart(workspace.name, scenario.name)
			append(&results, result)
			print_result(name, result, baseline)
			passed &&= result.failure == ""
			if result.failure == "" {
				add_misses(&misses, result, limits)
			}
		}
	}
	if len(results) == 0 {
		fmt.eprintfln("no benchmark is called %s", filter)
		return false
	}
	for miss in misses {
		fmt.println("missed limit:", miss)
	}
	passed &&= len(misses) == 0
	write_results(RESULTS, results[:])
	if record {
		write_results(BASELINE, merged(baseline, results[:]))
	}
	return
}

@(private = "file")
is_chosen :: proc(name, filter: string) -> bool {
	rest, _ := strings.replace_all(filter, `\|`, "|")
	for part in strings.split_iterator(&rest, "|") {
		if strings.contains(name, part) {
			return true
		}
	}
	return filter == ""
}

@(private = "file")
run_apart :: proc(workspace, scenario: string) -> (result: Result) {
	result = {workspace = workspace, scenario = scenario}
	state, output, errors, error := os.process_exec({command = {os.args[0], "run", workspace, scenario}}, context.allocator)
	rest := string(output)
	for line in strings.split_lines_iterator(&rest) {
		if strings.has_prefix(line, RESULT_PREFIX) {
			if json.unmarshal(transmute([]byte)line[len(RESULT_PREFIX):], &result) == nil {
				return
			}
		}
	}
	last := strings.trim_space(string(errors))
	result.failure = fmt.aprintf("the benchmark ended with %d (%v): %s", state.exit_code, error, last[max(0, len(last) - 600):])
	return
}

@(private = "file")
print_result :: proc(name: string, result: Result, baseline: []Result) {
	if result.failure != "" {
		fmt.printfln("%-32s FAILED: %s", name, result.failure)
		return
	}
	change := ""
	for known in baseline {
		if known.workspace == result.workspace && known.scenario == result.scenario && known.p99_ms > 0 {
			change = fmt.tprintf("%+.0f%%", (result.p99_ms / known.p99_ms - 1) * 100)
		}
	}
	fmt.printfln(
		"%-32s %5d %10.3f %10.3f %10.3f %9.0f %8.1f %8.1f %8.1f %10s",
		name,
		result.runs,
		result.p50_ms,
		result.p99_ms,
		result.longest_owner_turn_ms,
		result.peak_memory_mib,
		result.stats_per_run,
		result.reads_per_run,
		result.lists_per_run,
		change,
	)
}

read_results :: proc(path: string) -> (results: []Result) {
	data, error := os.read_entire_file(path, context.allocator)
	if error == nil {
		_ = json.unmarshal(data, &results)
	}
	return
}

@(private = "file")
merged :: proc(old, new: []Result) -> []Result {
	all := make([dynamic]Result)
	for known in old {
		is_replaced := false
		for result in new {
			is_replaced ||= result.failure == "" && result.workspace == known.workspace && result.scenario == known.scenario
		}
		if !is_replaced {
			append(&all, known)
		}
	}
	for result in new {
		if result.failure == "" {
			append(&all, result)
		}
	}
	slice.stable_sort_by(all[:], proc(a, b: Result) -> bool {
		return workspace_order(a.workspace) < workspace_order(b.workspace)
	})
	return all[:]
}

@(private = "file")
workspace_order :: proc(name: string) -> int {
	for workspace, i in WORKSPACES {
		if workspace.name == name {
			return i
		}
	}
	return len(WORKSPACES)
}

write_results :: proc(path: string, results: any) {
	encoded, error := json.marshal(results, {pretty = true, use_spaces = true, spaces = 2})
	if error != nil || os.write_entire_file(path, encoded) != nil {
		fmt.eprintfln("could not write %s", path)
	}
}
