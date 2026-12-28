package request

import "../lsp"
import "../trace"
import "base:intrinsics"

Stale_Policy :: enum {
	Cancel,
	Cancel_For_Any_Document,
	Answer,
}

Speed :: enum {
	Quick,
	Slow,
	Large,
}

Follows :: enum {
	Nothing,
	File,
	Cursor,
	Branch,
}

Method :: struct {
	follows:        Follows,
	name:           string,
	stale:          Stale_Policy,
	speed:          Speed,
	needs_document: bool,
	replaces:       bool,
	has_range:      bool,
	run:            proc(ctx: ^Context, id: lsp.Request_Id, params: string) -> (response: string),
}

Feature :: struct {
	methods:      []Method,
	completion:   Completion_Provider,
	code_actions: Code_Action_Provider,
	commands:     []Command,
	advertise:    proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client),
}

Command :: struct {
	name: string,
	run:  proc(ctx: ^Context, id: lsp.Request_Id, params: string) -> (response: string),
}

command :: proc "contextless" (name: string, $handle: proc(ctx: ^Context, params: $P) -> $R) -> Command {
	return {name, method(name, handle).run}
}

method :: proc "contextless" (
	name: string,
	$handle: proc(ctx: ^Context, params: $P) -> $R,
	stale := Stale_Policy.Cancel,
	speed := Speed.Quick,
	follows := Follows.Nothing,
	replaces := false,
) -> Method {
	run :: proc(ctx: ^Context, id: lsp.Request_Id, raw_params: string) -> (response: string) {
		params: P
		trace.begin("request: decode")
		is_decoded := lsp.decode(raw_params, &params)
		trace.end()
		if !is_decoded {
			fail(ctx, .Invalid_Params, "the parameters do not fit this method")
			return ""
		}
		when intrinsics.type_has_field(P, "position") {
			follow_cursor(ctx, params.position)
		} else when intrinsics.type_has_field(P, "range") {
			follow_cursor(ctx, params.range.start)
		}
		trace.begin("request: handle")
		result := handle(ctx, params)
		trace.end()
		if is_cancelled(ctx) || ctx.failure.code != .None {
			return ""
		}
		trace.zone("request: encode")
		return lsp.encode_result(id, result)
	}
	return {follows, name, stale, speed, intrinsics.type_has_field(P, "text_document"), replaces, intrinsics.type_has_field(P, "range"), run}
}
