package coroutines

import "core:slice"

@(private)
Trait :: enum u8 {
	Other,
	Temporary,
	Coroutine,
	Temporary_Allocator,
	Coroutine_Allocator,
	Local_Address,
}

@(private)
Traits :: bit_set[Trait;u8]

@(private)
Memory :: struct {
	variable:   int,
	traits:     Traits,
	parameters: bit_set[0 ..< MAX_PARAMETERS;u64],
	overdue:    bit_set[0 ..< MAX_PARAMETERS;u64],
	paused:     ^Pause,
	unasked:    ^Unasked,
}

@(private = "file")
Unasked :: struct {
	call:          ^Call,
	parameters:    bit_set[0 ..< MAX_PARAMETERS;u64],
	is_temporary:  bool,
	earlier, also: ^Unasked,
}

@(private)
State :: struct {
	is_reachable: bool,
	memories:     [dynamic]Memory,
}

@(private)
Frame :: struct {
	label:      string,
	loop:       ^Loop,
	is_open:    bool,
	depth:      int,
	exit, next: State,
}

@(private)
Pending :: struct {
	deferred: ^Deferred,
	guard:    ^Call,
}

@(private)
Flow :: struct {
	analysis: ^Analysis,
	body:     ^Body,
	summary:  ^Summary,
	state:    State,
	frames:   [dynamic]Frame,
	pending:  [dynamic]Pending,
	loops:    int,
	reports:  bool,
	reported: map[[2]int]bool,
}

@(private = "file")
MAX_REPEATED_LOOPS :: 4

@(private)
follow :: proc(analysis: ^Analysis, body: ^Body, summary: ^Summary, reports: bool) {
	flow := Flow {
		analysis = analysis,
		body     = body,
		summary  = summary,
		frames   = make([dynamic]Frame),
		pending  = make([dynamic]Pending),
		reports  = reports,
		reported = make(map[[2]int]bool),
	}
	flow.state.is_reachable = true
	flow.state.memories = make([dynamic]Memory)
	for variable, i in body.parameters {
		if i < MAX_PARAMETERS {
			append(&flow.state.memories, Memory{variable = variable, traits = {.Other}, parameters = {i}})
		}
	}
	run_block(&flow, body.steps)
}

@(private = "file")
copy_state :: proc(state: State) -> State {
	return {state.is_reachable, slice.clone_to_dynamic(state.memories[:])}
}

@(private = "file")
merge_state :: proc(into: ^State, from: State) {
	if !from.is_reachable {
		return
	}
	if !into.is_reachable {
		into^ = copy_state(from)
		return
	}
	for &known in into.memories {
		if memory_of(from.memories[:], known.variable) == nil {
			known.traits += {.Other}
		}
	}
	for memory in from.memories {
		known := memory_of(into.memories[:], memory.variable)
		if known == nil {
			added := memory
			added.traits += {.Other}
			append(&into.memories, added)
			continue
		}
		known.traits += memory.traits
		known.parameters += memory.parameters
		known.overdue += memory.overdue
		if known.paused == nil {
			known.paused = memory.paused
		}
		known.unasked = join(known.unasked, memory.unasked)
	}
}

@(private = "file")
join :: proc(first, second: ^Unasked) -> ^Unasked {
	if first == nil || first == second {
		return second
	}
	if second == nil {
		return first
	}
	joined := new(Unasked)
	joined^ = {earlier = first, also = second}
	return joined
}

@(private = "file")
memory_of :: proc(memories: []Memory, variable: int) -> ^Memory {
	for &memory in memories {
		if memory.variable == variable {
			return &memory
		}
	}
	return nil
}

@(private)
resolve :: proc(flow: ^Flow, origin: Origin) -> (memory: Memory) {
	switch origin.kind {
	case .Other:
		memory.traits = {.Other}
	case .Variable:
		if known := memory_of(flow.state.memories[:], origin.variable); known != nil {
			return known^
		}
		memory.traits = {.Other}
	case .Temporary:
		memory.traits = {.Temporary}
	case .Temporary_Allocator:
		memory.traits = {.Temporary_Allocator}
	case .Coroutine_Allocator:
		memory.traits = {.Coroutine_Allocator}
	case .Local_Address:
		memory.traits = {.Local_Address}
	case .Allocated:
		switch resolve(flow, origin.with^).traits {
		case {.Temporary_Allocator}:
			memory.traits = {.Temporary}
		case {.Coroutine_Allocator}:
			memory.traits = {.Coroutine}
		case:
			memory.traits = {.Other}
		}
	}
	return
}

@(private = "file")
run_steps :: proc(flow: ^Flow, steps: []Step) {
	for step in steps {
		if !flow.state.is_reachable {
			return
		}
		switch value in step {
		case Use:
			run_use(flow, value)
		case Set:
			memory := resolve(flow, value.origin)
			memory.variable = value.variable
			if known := memory_of(flow.state.memories[:], value.variable); known != nil {
				known^ = memory
			} else {
				append(&flow.state.memories, memory)
			}
		case Escape:
			inspect_escape(flow, value)
		case ^Call:
			run_call(flow, value)
		case ^Branch:
			run_branch(flow, value)
		case ^Loop:
			run_loop(flow, value)
		case ^Block:
			if value.label == "" {
				run_block(flow, value.steps)
				continue
			}
			append(&flow.frames, Frame{label = value.label, is_open = true, depth = len(flow.pending)})
			run_block(flow, value.steps)
			frame := pop(&flow.frames)
			merge_state(&flow.state, frame.exit)
		case ^Deferred:
			append(&flow.pending, Pending{deferred = value})
		case Leave:
			run_leave(flow, value)
		}
	}
}

@(private = "file")
run_block :: proc(flow: ^Flow, steps: []Step) {
	depth := len(flow.pending)
	run_steps(flow, steps)
	run_pending(flow, depth)
	resize(&flow.pending, depth)
}

@(private = "file")
run_pending :: proc(flow: ^Flow, depth: int) {
	waiting := slice.clone(flow.pending[depth:])
	#reverse for pending, i in waiting {
		if !flow.state.is_reachable {
			break
		}
		resize(&flow.pending, depth + i)
		if pending.deferred != nil {
			run_block(flow, pending.deferred.steps)
		}
	}
	resize(&flow.pending, depth)
	append(&flow.pending, ..waiting)
}

@(private = "file")
run_branch :: proc(flow: ^Flow, branch: ^Branch) {
	entry := flow.state
	result, carried: State
	if branch.is_switch {
		append(&flow.frames, Frame{label = branch.label, depth = len(flow.pending)})
	}
	for alternative in branch.alternatives {
		flow.state = copy_state(entry)
		merge_state(&flow.state, carried)
		run_block(flow, alternative)
		merge_state(&result, flow.state)
		if branch.is_switch {
			frame := &flow.frames[len(flow.frames) - 1]
			carried = frame.next
			frame.next = {}
		}
	}
	if !branch.is_complete || len(branch.alternatives) == 0 {
		merge_state(&result, entry)
	}
	if branch.is_switch {
		frame := pop(&flow.frames)
		merge_state(&result, frame.exit)
	}
	flow.state = result
}

@(private = "file")
run_loop :: proc(flow: ^Flow, loop: ^Loop) {
	append(&flow.frames, Frame{label = loop.label, loop = loop, depth = len(flow.pending)})
	at := len(flow.frames) - 1
	flow.loops += 1
	rounds := 2 if flow.loops <= MAX_REPEATED_LOOPS else 1
	for _ in 0 ..< rounds {
		run_steps(flow, loop.head)
		if loop.can_end {
			merge_state(&flow.frames[at].exit, flow.state)
		}
		run_block(flow, loop.body)
		merge_state(&flow.state, flow.frames[at].next)
		flow.frames[at].next = {}
		run_steps(flow, loop.post)
	}
	if loop.can_end {
		merge_state(&flow.frames[at].exit, flow.state)
	}
	flow.loops -= 1
	frame := pop(&flow.frames)
	flow.state = frame.exit
}

@(private = "file")
run_leave :: proc(flow: ^Flow, value: Leave) {
	defer flow.state.is_reachable = false
	switch value.kind {
	case .Never:
	case .Return:
		run_pending(flow, 0)
	case .Fallthrough:
		#reverse for &frame in flow.frames {
			if frame.loop == nil && !frame.is_open {
				merge_state(&frame.next, flow.state)
				break
			}
		}
	case .Break, .Continue:
		#reverse for frame, i in flow.frames {
			is_wanted := frame.label == value.label if value.label != "" else frame.loop != nil || value.kind == .Break && !frame.is_open
			if !is_wanted {
				continue
			}
			run_pending(flow, frame.depth)
			target := &flow.frames[i]
			merge_state(&target.exit if value.kind == .Break else &target.next, flow.state)
			break
		}
	}
}

@(private = "file")
run_use :: proc(flow: ^Flow, use: Use) {
	memory := memory_of(flow.state.memories[:], use.variable)
	if memory == nil {
		return
	}
	settle(flow, memory)
	if memory.paused != nil {
		report_reused(flow, use, memory.paused)
	}
	for parameter in memory.overdue {
		note_use(flow, parameter, use.start, use.end)
	}
}

@(private)
note_use :: proc(flow: ^Flow, parameter, start, end: int, inner: ^Pause = nil) {
	if flow.summary == nil || flow.summary.used[parameter] != nil {
		return
	}
	if inner != nil {
		flow.summary.used[parameter] = inner
		return
	}
	used := new(Pause)
	used^ = {flow.body.procedure.path, start, end, flow.body.procedure.name, nil}
	flow.summary.used[parameter] = used
}

@(private = "file")
run_call :: proc(flow: ^Flow, call: ^Call) {
	inspect_call(flow, call)
	if would_report_pause(flow) {
		if pause := pause_of(flow.analysis, flow.body, call); pause != nil {
			inspect_pause(flow, call, pause)
		}
	}
	remember_call(flow, call)
	if call.is_guard {
		append(&flow.pending, Pending{guard = call})
	}
}

@(private = "file")
remember_call :: proc(flow: ^Flow, call: ^Call) {
	can_reuse := flow.reports && !flow.body.sets_temporary
	for &memory in flow.state.memories {
		is_tracked := flow.summary != nil && !(memory.parameters <= memory.overdue)
		is_temporary := can_reuse && .Temporary in memory.traits && memory.paused == nil
		if !is_tracked && !is_temporary {
			continue
		}
		unasked := new(Unasked)
		unasked^ = {call = call, parameters = memory.parameters, is_temporary = is_temporary, earlier = memory.unasked}
		memory.unasked = unasked
	}
}

@(private = "file")
settle :: proc(flow: ^Flow, memory: ^Memory) {
	if memory.unasked == nil {
		return
	}
	asked := make(map[^Unasked]bool)
	ask(flow, memory, memory.unasked, &asked)
	memory.unasked = nil
}

@(private = "file")
ask :: proc(flow: ^Flow, memory: ^Memory, unasked: ^Unasked, asked: ^map[^Unasked]bool) {
	if unasked == nil || unasked in asked {
		return
	}
	asked[unasked] = true
	ask(flow, memory, unasked.earlier, asked)
	ask(flow, memory, unasked.also, asked)
	if unasked.call == nil {
		return
	}
	teaches_parameters := !(unasked.parameters <= memory.overdue)
	teaches_pause := unasked.is_temporary && memory.paused == nil
	if !teaches_parameters && !teaches_pause {
		return
	}
	if pause := pause_of(flow.analysis, flow.body, unasked.call); pause != nil {
		memory.overdue += unasked.parameters
		if unasked.is_temporary && memory.paused == nil {
			memory.paused = pause
		}
	}
}
