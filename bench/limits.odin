package bench

import "core:encoding/json"
import "core:fmt"
import "core:os"

LIMITS :: "bench/limits.json"

Limit :: struct {
	workspace: string,
	scenario:  string,
	measure:   string,
	most:      f64,
}

read_limits :: proc() -> (limits: []Limit, is_read: bool) {
	data, error := os.read_entire_file(LIMITS, context.allocator)
	if error != nil || json.unmarshal(data, &limits) != nil || len(limits) == 0 {
		fmt.eprintfln("could not read %s", LIMITS)
		return nil, false
	}
	is_read = true
	for limit in limits {
		_, has_workspace := find_workspace(limit.workspace)
		_, has_scenario := find_scenario(limit.scenario)
		if !has_workspace || !has_scenario {
			fmt.eprintfln("%s: there is no benchmark called %s on %s", LIMITS, limit.scenario, limit.workspace)
			is_read = false
		}
	}
	return
}

add_misses :: proc(misses: ^[dynamic]string, result: Result, limits: []Limit) {
	for limit in limits {
		if limit.workspace != result.workspace || limit.scenario != result.scenario {
			continue
		}
		measured, is_known := measure_of(result, limit.measure)
		if !is_known {
			append(misses, fmt.aprintf("%s: %s: there is no measure called %s", limit.workspace, limit.scenario, limit.measure))
		} else if measured > limit.most {
			append(misses, fmt.aprintf("%s: %s: %s is %.3f, more than %.3f", limit.workspace, limit.scenario, limit.measure, measured, limit.most))
		}
	}
}

@(private = "file")
measure_of :: proc(result: Result, name: string) -> (measured: f64, is_known: bool) {
	switch name {
	case "p99_ms":
		return result.p99_ms, true
	case "longest_owner_turn_ms":
		return result.longest_owner_turn_ms, true
	case "peak_memory_mib":
		return result.peak_memory_mib, true
	case "serving_calls_per_run":
		return result.serving_calls_per_run, true
	case "lists_per_run":
		return result.lists_per_run, true
	}
	return 0, false
}
