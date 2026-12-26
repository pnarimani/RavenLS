package completion

import "../../sema"
import "../../trace"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private = "file")
PARAMETER_BONUS :: 30

@(private)
offer_parameters :: proc(c: ^Completer) {
	trace.zone("completion: offer parameters")
	call := sema.call_at(c.session, c.ctx.file, c.start)
	if call.node == nil || call.node.open.offset != c.lexemes[innermost(c).opening].start {
		return
	}
	given := make([dynamic]string, context.temp_allocator)
	position := int(call.has_receiver)
	for argument in call.node.args {
		if argument.pos.offset <= c.start && c.start <= argument.end.offset {
			continue
		}
		if pair, is_pair := argument.derived.(^ast.Field_Value); is_pair {
			if ident, is_ident := pair.field.derived.(^ast.Ident); is_ident {
				append(&given, ident.name)
			}
		} else if argument.pos.offset < c.start {
			position += 1
		} else {
			return
		}
	}
	offered := make([dynamic]string, context.temp_allocator)
	is_any_fitting := false
	for candidate in call.candidates {
		is_any_fitting ||= candidate.suitability != .Mismatch
	}
	for candidate in call.candidates {
		if is_any_fitting && candidate.suitability == .Mismatch {
			continue
		}
		base := sema.base_type(candidate.type)
		if base == nil {
			continue
		}
		procedure := base.variant.(sema.Procedure) or_continue
		first := position
		for parameter, i in procedure.parameters {
			if .Variadic in parameter.flags {
				first = min(first, i + 1)
			}
		}
		for parameter, i in procedure.parameters {
			name := parameter.name
			if i < first || name == "" || name == "_" || slice.contains(given[:], name) || slice.contains(offered[:], name) {
				continue
			}
			append(&offered, name)
			offer(c, {
				label  = strings.concatenate({name, " ="}),
				filter = name,
				insert = named_value(c, name),
				kind   = .Variable,
				symbol = parameter,
				order  = i32(i),
			}, PARAMETER_BONUS)
		}
	}
}
