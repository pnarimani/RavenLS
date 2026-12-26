package bench

import "../src/machine"
import "../src/sema"
import "../src/workspace"
import "../tests/testkit"
import "core:time"

simulated := machine.Reading{32 << 30, .Plenty, .Plugged_In}

simulated_machine :: proc() -> machine.Reader {
	return {nil, proc(data: rawptr) -> machine.Reading {return simulated}, time.Second}
}

low_memory_machine :: proc() -> machine.Reader {
	return {nil, proc(data: rawptr) -> machine.Reading {return {simulated.total_memory, .Low, simulated.power}}, time.Second}
}

open_limited_resolver :: proc(directory: string) -> ^testkit.Resolver {
	resolver := testkit.open_resolver(directory)
	limit_resolver(resolver)
	return resolver
}

limit_resolver :: proc(resolver: ^testkit.Resolver, pressure := simulated.pressure) {
	limits := machine.limits_for(simulated.total_memory, pressure)
	sema.limit_cache(&resolver.cache, limits.packages, limits.tables, limits.programs)
	workspace.limit_sources(&resolver.sources, limits.files)
}
