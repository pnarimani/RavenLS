package request

import "../lsp"
import "base:intrinsics"

Stale_Policy :: enum {
	Cancel,
	Cancel_For_Any_Document,
	Answer,
}

Speed :: enum {
	Quick,
	Slow,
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
) -> Method {
	run :: proc(ctx: ^Context, id: lsp.Request_Id, raw_params: string) -> (response: string) {
		params: P
		if !lsp.decode(raw_params, &params) {
			fail(ctx, .Invalid_Params, "the parameters do not fit this method")
			return ""
		}
		when intrinsics.type_has_field(P, "position") {
			follow_cursor(ctx, params.position)
		} else when intrinsics.type_has_field(P, "range") {
			follow_cursor(ctx, params.range.start)
		}
		result := handle(ctx, params)
		if is_cancelled(ctx) || ctx.failure.code != .None {
			return ""
		}
		return lsp.encode_result(id, result)
	}
	return {follows, name, stale, speed, intrinsics.type_has_field(P, "text_document"), run}
}
