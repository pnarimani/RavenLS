package inlay_hints

import "../../lsp"
import "../../request"
import "../../sema"
import "../../syntax"
import "../../text"
import "core:odin/ast"
import "core:slice"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.inlay_hint_provider = true
	},
}

@(private = "file")
METHODS := []request.Method{request.method("textDocument/inlayHint", hints_of_range, follows = .File)}

@(private)
Hinting :: struct {
	ctx:        ^request.Context,
	reading:    sema.Reading,
	start, end: int,
	hints:      [dynamic]lsp.Inlay_Hint,
	procedures: [dynamic]^ast.Proc_Lit,
}

@(private = "file")
hints_of_range :: proc(ctx: ^request.Context, params: lsp.Inlay_Hint_Params) -> []lsp.Inlay_Hint {
	settings := ctx.view.settings
	if settings.hints == {} {
		return {}
	}
	if !request.take_turn(ctx, .Decoration) {
		return nil
	}
	start := request.offset_at(ctx, params.range.start)
	end := max(start, request.offset_at(ctx, params.range.end))
	hints := hints_between(ctx, start, end)
	for branch in request.branches_elsewhere(ctx, start, end) {
		#reverse for hint, i in hints {
			if is_in(ctx, hint.position, branch.start, branch.end) {
				ordered_remove(&hints, i)
			}
		}
		for hint in hints_between(branch.reader, max(start, branch.start), min(end, branch.end)) {
			if is_in(ctx, hint.position, branch.start, branch.end) {
				append(&hints, hint)
			}
		}
	}
	slice.stable_sort_by(hints[:], proc(a, b: lsp.Inlay_Hint) -> bool {
		return a.position.line < b.position.line || a.position.line == b.position.line && a.position.character < b.position.character
	})
	return hints[:]
}

@(private = "file")
is_in :: proc(ctx: ^request.Context, position: lsp.Position, start, end: int) -> bool {
	offset := request.offset_at(ctx, position)
	return offset >= start && offset < end
}

@(private = "file")
hints_between :: proc(ctx: ^request.Context, start, end: int) -> [dynamic]lsp.Inlay_Hint {
	reading, ok := sema.read_span(&ctx.resolver, ctx.file, start, end)
	if !ok {
		return nil
	}
	hinting := Hinting{ctx, reading, start, end, make([dynamic]lsp.Inlay_Hint), make([dynamic]^ast.Proc_Lit)}
	visitor := ast.Visitor {
		data  = &hinting,
		visit = visit_node,
	}
	sema.walk_span(reading, &visitor)
	return hinting.hints
}

@(private = "file")
visit_node :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	if node == nil {
		return nil
	}
	hinting := (^Hinting)(visitor.data)
	if request.is_cancelled(hinting.ctx) {
		return nil
	}
	hints := hinting.ctx.view.settings.hints
	#partial switch value in node.derived {
	case ^ast.Value_Decl:
		if value.is_mutable {
			hint_declaration(hinting, value)
		} else if .Constant_Values in hints {
			hint_constants(hinting, value)
		}
	case ^ast.Range_Stmt:
		if .Loop_Types in hints {
			hint_loop(hinting, value.vals, value.expr)
		}
	case ^ast.Unroll_Range_Stmt:
		if .Loop_Types in hints {
			hint_loop(hinting, {value.val0, value.val1}, value.expr)
		}
	case ^ast.Call_Expr:
		if hints & {.Parameter_Names, .Literal_Parameter_Names} != {} {
			hint_arguments(hinting, value)
		}
	case ^ast.Proc_Lit:
		if .Return_Names in hints {
			append(&hinting.procedures, value)
		}
	case ^ast.Return_Stmt:
		if .Return_Names in hints {
			hint_return(hinting, value)
		}
	case ^ast.Enum_Type:
		if .Enum_Values in hints {
			hint_enum(hinting, value)
		}
	}
	return visitor
}

@(private)
position_of :: proc(hinting: ^Hinting, offset: int) -> (position: lsp.Position, is_wanted: bool) {
	if offset < hinting.start || offset > hinting.end {
		return
	}
	file := hinting.ctx.file
	return text.position_at(file.text, file.lines, offset, hinting.ctx.client.encoding), true
}

@(private)
location_of_symbol :: proc(hinting: ^Hinting, symbol: ^sema.Symbol) -> Maybe(lsp.Location) {
	site, is_found := sema.declaration_of(&hinting.ctx.resolver, symbol)
	if !is_found || syntax.is_parsed(site.file) == false {
		return nil
	}
	return request.location_of(hinting.ctx, site.file, site.start, site.end)
}
