package coroutines

import "core:fmt"

@(private = "file")
MAX_CAUSES :: 6

@(private = "file")
report :: proc(flow: ^Flow, rule: Rule, start, end: int, message: string, causes: []Cause = nil) {
	if !flow.reports || flow.reported[{int(rule), start}] {
		return
	}
	flow.reported[{int(rule), start}] = true
	append(&flow.analysis.findings, Finding{rule, rule in HINTS, start, end, message, causes})
}

@(private = "file")
causes_of :: proc(pause: ^Pause, text := "The coroutine can pause here") -> []Cause {
	causes := make([dynamic]Cause)
	for step := pause; step != nil && step.path != "" && len(causes) < MAX_CAUSES; step = step.next {
		message := text
		if step != pause {
			message = fmt.aprintf("'%s' can pause here", step.inside) if step.inside != "" else "The procedure can pause here"
		}
		append(&causes, Cause{step.path, step.start, step.end, message})
	}
	return causes[:]
}

@(private = "file")
causes_of_use :: proc(use: ^Pause) -> []Cause {
	causes := make([]Cause, 1)
	causes[0] = {use.path, use.start, use.end, fmt.aprintf("'%s' uses it here", use.inside) if use.inside != "" else "The coroutine uses it here"}
	return causes
}

@(private)
inspect :: proc(analysis: ^Analysis, body: ^Body) {
	first := len(analysis.findings)
	follow(analysis, body, nil, true)
	inspect_loops(analysis, body)
	kept := first
	for finding in analysis.findings[first:] {
		if finding.rule == .Pending_Defer && releases_wrongly(analysis.findings[first:], finding) {
			continue
		}
		analysis.findings[kept] = finding
		kept += 1
	}
	resize(&analysis.findings, kept)
}

@(private = "file")
releases_wrongly :: proc(findings: []Finding, deferred: Finding) -> bool {
	for finding in findings {
		if finding.rule == .Wrong_Release && deferred.start <= finding.start && finding.end <= deferred.end {
			return true
		}
	}
	return false
}

@(private = "file")
is_main :: proc(body: ^Body) -> bool {
	return body.procedure.name == "main"
}

@(private)
report_reused :: proc(flow: ^Flow, use: Use, pause: ^Pause) {
	if flow.body.sets_temporary || !flow.reports || flow.reported[{-1, use.variable}] || is_main(flow.body) {
		return
	}
	flow.reported[{-1, use.variable}] = true
	name := fmt.aprintf("'%s'", use.name) if use.name != "" else "This"
	report(flow, .Reused_Memory, use.start, use.end, fmt.aprintf("%s is in temporary memory, which may be reused while the coroutine is paused", name), causes_of(pause))
}

@(private)
would_report_pause :: proc(flow: ^Flow) -> bool {
	if !flow.reports {
		return false
	}
	if is_main(flow.body) {
		return true
	}
	for pending in flow.pending {
		rule, start := Rule.Pending_Defer, 0
		if pending.guard != nil {
			rule, start = .Pending_Guard, pending.guard.start
		} else {
			start = pending.deferred.start
		}
		if !flow.reported[{int(rule), start}] {
			return true
		}
	}
	return false
}

@(private)
inspect_pause :: proc(flow: ^Flow, call: ^Call, pause: ^Pause) {
	if !flow.reports {
		return
	}
	if is_main(flow.body) {
		report(flow, .Impossible_Pause, call.start, call.end, "'main' is not a coroutine, so it cannot pause", causes_of(pause.next))
		return
	}
	for pending in flow.pending {
		if pending.guard != nil {
			report(flow, .Pending_Guard, pending.guard.start, pending.guard.end, "This stays in effect while the coroutine is paused, and is never undone if the coroutine is stopped", causes_of(pause))
		} else {
			report(flow, .Pending_Defer, pending.deferred.start, pending.deferred.end, "This is skipped if the coroutine is stopped while it is paused", causes_of(pause))
		}
	}
}

@(private)
inspect_call :: proc(flow: ^Flow, call: ^Call) {
	for argument in call.arguments {
		inspect_argument(flow, call, argument)
	}
	if !flow.reports {
		return
	}
	#partial switch call.role {
	case .Release:
		inspect_release(flow, call)
	case .On_Exit:
		inspect_cleanup(flow, call)
	}
	if call.allocator != nil && resolve(flow, call.allocator.origin).traits == {.Coroutine_Allocator} {
		for frame in flow.frames {
			if frame.loop != nil && frame.loop.is_endless && !frame.loop.is_released {
				report(flow, .Growing_Memory, call.allocator.start, call.allocator.end, "This memory is only freed when the coroutine ends, but the loop never ends")
			}
		}
	}
}

@(private = "file")
inspect_argument :: proc(flow: ^Flow, call: ^Call, argument: Argument) {
	callee: Procedure
	parameter := -1
	if call.role == .Start {
		if argument.parameter > 0 && call.given.has_body && argument.name != "owner" && argument.name != "on" {
			callee, parameter = call.given, argument.parameter - 1
		}
	} else if len(call.callees) == 1 {
		callee, parameter = call.callees[0], argument.parameter
	}
	if parameter < 0 {
		return
	}
	memory := resolve(flow, argument.origin)
	is_tracked := flow.summary != nil && memory.parameters != {}
	is_reused := flow.reports && .Temporary in memory.traits && !flow.body.sets_temporary
	is_outliving := flow.reports && call.role == .Start && memory.traits & {.Local_Address, .Coroutine} != {} && is_forgotten(flow, call)
	if !is_tracked && !is_reused && !is_outliving {
		return
	}
	used := use_after_pause(flow.analysis, callee, parameter)
	if used == nil {
		return
	}
	for tracked in memory.parameters {
		note_use(flow, tracked, argument.start, argument.end, used)
	}
	if !flow.reports {
		return
	}
	if is_reused {
		paused := fmt.aprintf("'%s'", callee.name) if callee.name != "" else "the coroutine"
		report(flow, .Reused_Memory, argument.start, argument.end, fmt.aprintf("This temporary memory may be reused while %s is paused", paused), causes_of_use(used))
	}
	if is_outliving {
		if .Local_Address in memory.traits {
			report(flow, .Outlived_Memory, argument.start, argument.end, "The started coroutine may outlive this local variable", causes_of_use(used))
		} else {
			report(flow, .Outlived_Memory, argument.start, argument.end, "The started coroutine may outlive this memory, which is freed when the current coroutine ends", causes_of_use(used))
		}
	}
}

@(private = "file")
is_forgotten :: proc(flow: ^Flow, call: ^Call) -> bool {
	if is_main(flow.body) || flow.body.runs_coroutines || call.has_owner {
		return false
	}
	switch call.handle {
	case .Kept:
		return false
	case .Dropped:
		return true
	case .In_Variable:
		return flow.body.reads[call.variable] == 0
	}
	return false
}

@(private = "file")
inspect_release :: proc(flow: ^Flow, call: ^Call) {
	if !call.releases_own || flow.body.sets_allocator {
		return
	}
	if resolve(flow, call.arguments[0].origin).traits == {.Coroutine} {
		report(flow, .Wrong_Release, call.start, call.end, fmt.aprintf("'%s' uses another allocator than this memory, which is freed when the coroutine ends", call.name))
	}
}

@(private = "file")
inspect_cleanup :: proc(flow: ^Flow, call: ^Call) {
	if pause := pause_in(flow.analysis, call.given); pause != nil {
		report(flow, .Impossible_Pause, call.given_start, call.given_end, "This cleanup cannot pause, because the coroutine has already ended", causes_of(pause, "It can pause here"))
	}
	for argument in call.arguments {
		if argument.parameter > 0 && .Local_Address in resolve(flow, argument.origin).traits {
			report(flow, .Lost_Variable, argument.start, argument.end, "This local variable no longer exists when the cleanup runs")
		}
	}
}

@(private)
inspect_escape :: proc(flow: ^Flow, escape: Escape) {
	if flow.reports && resolve(flow, escape.origin).traits == {.Coroutine} {
		report(flow, .Escaping_Memory, escape.start, escape.end, fmt.aprintf("This memory is freed when the coroutine ends, but '%s' may still hold it", escape.holder))
	}
}

@(private = "file")
inspect_loops :: proc(analysis: ^Analysis, body: ^Body) {
	if is_main(body) || !has_loop_without_end(body) || pause_in(analysis, body.procedure) == nil && !analysis.started[key_of(body.procedure)] {
		return
	}
	search: for loop in body.loops {
		if !loop.is_endless || loop.has_endless {
			continue
		}
		for call in body.calls[loop.first_call:loop.last_call] {
			if call.is_unknown || pause_of(analysis, body, call) != nil {
				continue search
			}
		}
		append(&analysis.findings, Finding{.Busy_Loop, true, loop.start, loop.end, "This loop never ends and never pauses, so nothing else can run", nil})
	}
}

@(private = "file")
has_loop_without_end :: proc(body: ^Body) -> bool {
	for loop in body.loops {
		if loop.is_endless && !loop.has_endless {
			return true
		}
	}
	return false
}
