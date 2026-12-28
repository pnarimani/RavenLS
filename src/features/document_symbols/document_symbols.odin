package document_symbols

import "../../index"
import "../../lsp"
import "../../request"
import "../../syntax"
import "core:odin/ast"
import "core:strings"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.document_symbol_provider = true
	},
}

@(private)
METHODS := []request.Method{request.method("textDocument/documentSymbol", answer_symbols, replaces = true)}

@(private)
Symbols :: [dynamic]lsp.Document_Symbol

@(private)
answer_symbols :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> lsp.Document_Symbols {
	symbols := list_symbols(ctx)
	if ctx.client.capabilities.text_document.document_symbol.hierarchical {
		return symbols
	}
	flat := make([dynamic]lsp.Workspace_Symbol)
	flatten(ctx, &flat, symbols, "")
	return flat[:]
}

@(private)
flatten :: proc(ctx: ^request.Context, flat: ^[dynamic]lsp.Workspace_Symbol, symbols: []lsp.Document_Symbol, container: string) {
	for symbol in symbols {
		append(flat, lsp.Workspace_Symbol{symbol.name, symbol.kind, symbol.tags, container, {ctx.file.uri, symbol.range}})
		flatten(ctx, flat, symbol.children, symbol.name)
	}
}

@(private)
list_symbols :: proc(ctx: ^request.Context) -> []lsp.Document_Symbol {
	symbols := make(Symbols)
	for statement in syntax.tree(ctx.file).decls {
		if request.is_cancelled(ctx) {
			return nil
		}
		add_statement(ctx, &symbols, statement)
	}
	return symbols[:]
}

@(private)
add_statement :: proc(ctx: ^request.Context, symbols: ^Symbols, statement: ^ast.Stmt) {
	if statement == nil {
		return
	}
	#partial switch node in statement.derived {
	case ^ast.Value_Decl:
		add_values(ctx, symbols, node)
	case ^ast.Foreign_Import_Decl:
		if node.name != nil {
			paths := index.code_of(ctx.file.text, node)[node.import_tok.pos.offset - node.pos.offset:]
			detail := index.one_line(strings.concatenate({"foreign import ", paths[node.name.end.offset - node.import_tok.pos.offset:]}, context.temp_allocator))
			add_named(ctx, symbols, {kind = .Module, detail = detail}, node.name, node)
		}
	case ^ast.Foreign_Block_Decl:
		add_foreign_block(ctx, symbols, node)
	case ^ast.When_Stmt:
		add_branches(ctx, symbols, node)
	}
}

@(private)
add_values :: proc(ctx: ^request.Context, symbols: ^Symbols, node: ^ast.Value_Decl) {
	code := ctx.file.text
	flags := index.flags_of_attributes(node.attributes[:], {})
	for name, i in node.names {
		value := node.values[i] if i < len(node.values) else nil
		symbol: lsp.Document_Symbol
		if node.is_mutable {
			symbol.kind = .Variable
			symbol.detail = index.typed_value(code, node.type, value, " = ")
			symbol.children = members_of(ctx, node.type)
		} else if value == nil {
			symbol.kind = .Constant
		} else {
			reading := index.read_value(code, value)
			symbol.kind = request.symbol_kind_of(reading.kind)
			symbol.detail = reading.signature
			symbol.children = members_of(ctx, value)
		}
		if .Test in flags {
			symbol.detail = strings.concatenate({"@(test) ", symbol.detail})
		}
		if .Deprecated in flags {
			symbol.tags = DEPRECATED
		}
		add_named(ctx, symbols, symbol, name, node)
	}
}

@(private, rodata)
DEPRECATED := []lsp.Symbol_Tag{.Deprecated}

@(private)
members_of :: proc(ctx: ^request.Context, value: ^ast.Expr) -> []lsp.Document_Symbol {
	if value == nil {
		return nil
	}
	code := ctx.file.text
	members := make(Symbols)
	#partial switch node in value.derived {
	case ^ast.Proc_Lit:
		memory: syntax.Body_Memory
		add_local_declarations(ctx, &members, syntax.parse_body(ctx.file, node, &memory))
	case ^ast.Struct_Type:
		if node.fields == nil {
			return nil
		}
		for field in node.fields.list {
			add_fields(ctx, &members, field)
		}
	case ^ast.Bit_Field_Type:
		for field in node.fields {
			detail := strings.concatenate({index.code_of(code, field.type), " | ", index.code_of(code, field.bit_size)}, context.temp_allocator)
			add_named(ctx, &members, {kind = .Field, detail = index.one_line(detail)}, field.name, field)
		}
	case ^ast.Enum_Type:
		for field in node.fields {
			if pair, has_value := field.derived.(^ast.Field_Value); has_value {
				add_named(ctx, &members, {kind = .Enum_Member, detail = index.one_line(index.code_of(code, pair.value))}, pair.field, field)
			} else {
				add_named(ctx, &members, {kind = .Enum_Member}, field, field)
			}
		}
	case ^ast.Distinct_Type:
		return members_of(ctx, node.type)
	case ^ast.Pointer_Type:
		return members_of(ctx, node.elem)
	case ^ast.Array_Type:
		return members_of(ctx, node.elem)
	case ^ast.Dynamic_Array_Type:
		return members_of(ctx, node.elem)
	case ^ast.Map_Type:
		return members_of(ctx, node.value)
	}
	return members[:]
}

@(private)
add_fields :: proc(ctx: ^request.Context, members: ^Symbols, field: ^ast.Field) {
	detail: string
	if field.type != nil {
		if _, is_missing := field.type.derived.(^ast.Bad_Expr); !is_missing {
			detail = index.read_value(ctx.file.text, field.type).signature
		}
	}
	if .Using in field.flags {
		detail = strings.concatenate({"using ", detail})
	}
	for name in field.names {
		add_named(ctx, members, {kind = .Field, detail = detail, children = members_of(ctx, field.type)}, name, field)
	}
}

@(private)
add_local_declarations :: proc(ctx: ^request.Context, members: ^Symbols, body: ^ast.Stmt) {
	if body == nil {
		return
	}
	block, is_block := body.derived.(^ast.Block_Stmt)
	if !is_block {
		return
	}
	for statement in block.stmts {
		declaration := statement.derived.(^ast.Value_Decl) or_continue
		if declaration.is_mutable || len(declaration.values) == 0 {
			continue
		}
		#partial switch _ in declaration.values[0].derived {
		case ^ast.Proc_Lit, ^ast.Struct_Type, ^ast.Union_Type, ^ast.Enum_Type, ^ast.Bit_Field_Type, ^ast.Bit_Set_Type, ^ast.Distinct_Type:
			add_values(ctx, members, declaration)
		}
	}
}

@(private)
add_foreign_block :: proc(ctx: ^request.Context, symbols: ^Symbols, node: ^ast.Foreign_Block_Decl) {
	symbol := lsp.Document_Symbol {
		name     = "foreign",
		kind     = .Namespace,
		children = symbols_in(ctx, node.body),
	}
	name_start, name_end := node.tok.pos.offset, node.tok.pos.offset + len(node.tok.text)
	if node.foreign_library != nil {
		if library, is_ident := node.foreign_library.derived.(^ast.Ident); is_ident && library.name != "_" {
			symbol.name = strings.concatenate({"foreign ", library.name})
			name_start, name_end = library.pos.offset, library.end.offset
		}
	}
	add_at(ctx, symbols, symbol, name_start, name_end, node)
}

@(private)
add_branches :: proc(ctx: ^request.Context, symbols: ^Symbols, first: ^ast.When_Stmt) {
	code := ctx.file.text
	start := first.when_pos.offset
	keyword := "when"
	for node := first; node != nil && node.body != nil; {
		condition := index.one_line(index.code_of(code, node.cond))
		is_first := node == first
		symbol := lsp.Document_Symbol {
			name            = strings.concatenate({"when " if is_first else "else when ", condition}),
			kind            = .Namespace,
			range           = request.range_of(ctx, ctx.file, start, node.body.end.offset),
			selection_range = request.range_of(ctx, ctx.file, start, start + len(keyword)),
			children        = symbols_in(ctx, node.body),
		}
		append(symbols, symbol)
		if node.else_stmt == nil {
			return
		}
		end_of_body := node.body.end.offset
		other := node.else_stmt
		keyword = "else"
		start = end_of_body + max(strings.last_index(code[end_of_body:max(end_of_body, other.pos.offset)], keyword), 0)
		next, has_condition := other.derived.(^ast.When_Stmt)
		if !has_condition {
			append(symbols, lsp.Document_Symbol {
				name            = keyword,
				kind            = .Namespace,
				range           = request.range_of(ctx, ctx.file, start, max(other.end.offset, start + len(keyword))),
				selection_range = request.range_of(ctx, ctx.file, start, start + len(keyword)),
				children        = symbols_in(ctx, other),
			})
		}
		node = next
	}
}

@(private)
symbols_in :: proc(ctx: ^request.Context, body: ^ast.Stmt) -> []lsp.Document_Symbol {
	symbols := make(Symbols)
	if body == nil {
		return nil
	}
	if block, is_block := body.derived.(^ast.Block_Stmt); is_block {
		for statement in block.stmts {
			add_statement(ctx, &symbols, statement)
		}
	}
	return symbols[:]
}

@(private)
add_named :: proc(ctx: ^request.Context, symbols: ^Symbols, symbol: lsp.Document_Symbol, name: ^ast.Expr, whole: ^ast.Node) {
	if name == nil {
		return
	}
	ident, is_ident := name.derived.(^ast.Ident)
	if !is_ident || ident.name == "" || ident.name == "_" {
		return
	}
	symbol := symbol
	symbol.name = ident.name
	add_at(ctx, symbols, symbol, ident.pos.offset, ident.pos.offset + len(ident.name), whole)
}

@(private)
add_at :: proc(ctx: ^request.Context, symbols: ^Symbols, symbol: lsp.Document_Symbol, name_start, name_end: int, whole: ^ast.Node) {
	symbol := symbol
	symbol.range = request.range_of(ctx, ctx.file, min(syntax.first_offset(whole), name_start), max(syntax.last_offset(whole), name_end))
	symbol.selection_range = request.range_of(ctx, ctx.file, name_start, name_end)
	append(symbols, symbol)
}
