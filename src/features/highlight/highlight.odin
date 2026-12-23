package highlight

import "../../lsp"
import "../../request"
import "../../sema"
import "../../syntax"
import "core:odin/ast"
import "core:strings"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.document_highlight_provider = true
	},
}

@(private = "file")
METHODS := []request.Method{request.method("textDocument/documentHighlight", find_highlights)}

@(private = "file")
find_highlights :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> []lsp.Document_Highlight {
	session := &ctx.resolver
	file := ctx.file
	offset := request.offset_at(ctx, params.position)
	target, symbol := declaration_at(session, file, offset)
	if target == {} {
		return nil
	}
	ident := syntax.ident_at(file, offset)
	name := ident.name if ident != nil else symbol.name
	if name == "" {
		return nil
	}

	highlights := make([dynamic]lsp.Document_Highlight)
	if symbol.kind == .Import && target.file == file {
		if start := strings.last_index(file.text[target.start:target.end], name); start >= 0 {
			append(&highlights, highlight_of(ctx, target.start + start, name, .Text))
		}
	}
	is_value := is_value_kind(symbol.kind) && .Enum_Value not_in symbol.flags
	for use in sema.uses_at(session, file, name, places_to_check(file, symbol, target, name)) {
		found, _ := sema.declaration_of(session, use.symbol)
		if found != target {
			continue
		}
		kind := lsp.Document_Highlight_Kind.Text
		if is_value {
			is_declaration := target.file == file && target.start == use.start
			kind = .Write if is_declaration || is_written(use.path, symbol) else .Read
		}
		append(&highlights, highlight_of(ctx, use.start, name, kind))
	}
	return highlights[:]
}

@(private = "file")
highlight_of :: proc(ctx: ^request.Context, start: int, name: string, kind: lsp.Document_Highlight_Kind) -> lsp.Document_Highlight {
	return {request.range_of(ctx, ctx.file, start, start + len(name)), kind}
}

@(private = "file")
places_to_check :: proc(file: ^syntax.File, symbol: ^sema.Symbol, target: sema.Site, name: string) -> []int {
	home_start, home_end := 0, len(file.text)
	if target.file == file && symbol.kind != .Field {
		path := syntax.path_at(file, target.start)
		for node in path {
			#partial switch _ in node.derived {
			case ^ast.Proc_Lit, ^ast.Proc_Type:
				home_start, home_end = syntax.extent_of(path[0])
			}
		}
	}
	places := make([dynamic]int)
	for start := next_occurrence(file.text, name, 0); start >= 0; start = next_occurrence(file.text, name, start + len(name)) {
		is_at_home := home_start <= start && start <= home_end
		if is_at_home || symbol.kind == .Parameter && is_followed_by_value(file.text[start + len(name):]) {
			append(&places, start)
		}
	}
	return places[:]
}

@(private = "file")
is_followed_by_value :: proc(rest: string) -> bool {
	next := strings.trim_left_space(rest)
	return strings.has_prefix(next, "=") && !strings.has_prefix(next, "==")
}

@(private = "file")
declaration_at :: proc(session: ^sema.Session, file: ^syntax.File, offset: int) -> (sema.Site, ^sema.Symbol) {
	symbol := sema.group_at(session, file, offset)
	if symbol == nil {
		symbol = sema.symbol_at(session, file, offset)
	}
	site, _ := sema.declaration_of(session, symbol)
	return site, symbol
}

@(private = "file")
is_value_kind :: proc(kind: sema.Symbol_Kind) -> bool {
	#partial switch kind {
	case .Variable, .Parameter, .Field, .Constant:
		return true
	}
	return false
}

@(private = "file")
next_occurrence :: proc(text, name: string, from: int) -> int {
	start := from
	for start < len(text) {
		found := strings.index(text[start:], name)
		if found < 0 {
			return -1
		}
		start += found
		end := start + len(name)
		if (start == 0 || !is_letter(text[start - 1])) && (end == len(text) || !is_letter(text[end])) {
			return start
		}
		start = end
	}
	return -1
}

@(private = "file")
is_letter :: proc(letter: byte) -> bool {
	switch letter {
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', 0x80 ..= 0xff:
		return true
	}
	return false
}

@(private = "file")
is_written :: proc(path: []^ast.Node, symbol: ^sema.Symbol) -> bool {
	inner := path[len(path) - 1]
	#reverse for node in path[:len(path) - 1] {
		#partial switch parent in node.derived {
		case ^ast.Selector_Expr:
			if parent.field != inner {
				return false
			}
		case ^ast.Index_Expr:
			if parent.expr != inner {
				return false
			}
		case ^ast.Matrix_Index_Expr:
			if parent.expr != inner {
				return false
			}
		case ^ast.Paren_Expr:
		case ^ast.Unary_Expr:
			return parent.op.kind == .And
		case ^ast.Field_Value:
			return parent.field == inner && (symbol.kind == .Field || symbol.kind == .Parameter)
		case ^ast.Assign_Stmt:
			for target in parent.lhs {
				if target == inner {
					return true
				}
			}
			return false
		case ^ast.Range_Stmt:
			for value in parent.vals {
				if value == inner {
					return true
				}
			}
			return false
		case:
			return false
		}
		inner = node
	}
	return false
}
