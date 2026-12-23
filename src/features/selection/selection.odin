package selection

import "../../lsp"
import "../../request"
import "../../syntax"
import "core:odin/ast"
import "core:strings"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.selection_range_provider = true
	},
}

@(private)
METHODS := []request.Method{request.method("textDocument/selectionRange", select)}

@(private)
Steps :: struct {
	file:   ^syntax.File,
	offset: int,
	spans:  [dynamic][2]int,
}

@(private)
select :: proc(ctx: ^request.Context, params: lsp.Selection_Range_Params) -> []lsp.Selection_Range {
	selections := make([]lsp.Selection_Range, len(params.positions))
	for position, i in params.positions {
		if request.is_cancelled(ctx) {
			return nil
		}
		offset := request.offset_at(ctx, position)
		spans := grow_from(ctx.file, offset)
		parent: ^lsp.Selection_Range
		#reverse for span, step in spans {
			current := &selections[i] if step == 0 else new(lsp.Selection_Range)
			current^ = {request.range_of(ctx, ctx.file, span[0], span[1]), parent}
			parent = current
		}
	}
	return selections
}

@(private)
grow_from :: proc(file: ^syntax.File, offset: int) -> [][2]int {
	steps := Steps{file, offset, make([dynamic][2]int, 0, 32)}
	tree := syntax.tree(file)
	comment := comment_at(tree, offset)
	if comment != nil {
		add_comment(&steps, comment)
	}
	path := syntax.path_at(file, offset)
	#reverse for node in path {
		add_node(&steps, node)
	}
	if comment != nil {
		for declaration in tree.decls {
			if docs := docs_of(declaration); docs != nil && docs.pos.offset == comment.pos.offset {
				add(&steps, docs.pos.offset, syntax.last_offset(declaration))
			}
		}
	}
	if tree.pkg_decl != nil {
		start, end := tree.pkg_decl.token.pos.offset, tree.pkg_decl.end.offset
		if start <= offset && offset <= end {
			add_word(&steps, start, end)
			add(&steps, start, end)
		}
	}
	if len(steps.spans) == 0 || steps.spans[len(steps.spans) - 1] != {0, len(file.text)} {
		append(&steps.spans, [2]int{0, len(file.text)})
	}
	return steps.spans[:]
}

@(private)
add :: proc(steps: ^Steps, start, end: int) {
	start, end := start, end
	end = min(end, len(steps.file.text))
	if start > steps.offset || end < steps.offset || end <= start {
		return
	}
	if len(steps.spans) > 0 {
		inner := steps.spans[len(steps.spans) - 1]
		start, end = min(start, inner[0]), max(end, inner[1])
		if inner == {start, end} {
			return
		}
	}
	append(&steps.spans, [2]int{start, end})
}

@(private)
add_node :: proc(steps: ^Steps, node: ^ast.Node) {
	code := steps.file.text
	#partial switch value in node.derived {
	case ^ast.Basic_Lit:
		if value.tok.kind == .String && len(value.tok.text) >= 2 {
			add_quoted(steps, value.pos.offset, value.tok.text)
		}
	case ^ast.Import_Decl:
		if value.relpath.kind == .String && len(value.relpath.text) >= 2 {
			add_quoted(steps, value.relpath.pos.offset, value.relpath.text)
		}
		if value.name.kind == .Ident {
			add(steps, value.name.pos.offset, value.name.pos.offset + len(value.name.text))
		}
	case ^ast.Call_Expr:
		add_list(steps, value.args)
	case ^ast.Comp_Lit:
		add_list(steps, value.elems)
	case ^ast.Proc_Group:
		add_list(steps, value.args)
	case ^ast.Enum_Type:
		add_list(steps, value.fields)
	case ^ast.Union_Type:
		add_list(steps, value.variants)
	case ^ast.Bit_Field_Type:
		if count := len(value.fields); count > 0 {
			add(steps, start_with_docs(value.fields[0], value.fields[0].docs), value.fields[count - 1].end.offset)
		}
	case ^ast.Field_List:
		if count := len(value.list); count > 0 {
			add(steps, start_with_docs(value.list[0], value.list[0].docs), syntax.last_offset(value.list[count - 1]))
		}
		return
	case ^ast.Block_Stmt:
		first, last := braces_of(code, value)
		if first < last {
			start, end := trim(code, first + 1, last)
			add(steps, start, end)
			add(steps, first, last + 1)
		}
	case ^ast.Case_Clause:
		if count := len(value.body); count > 0 {
			add(steps, syntax.first_offset(value.body[0]), syntax.last_offset(value.body[count - 1]))
		}
	case ^ast.Value_Decl:
		add(steps, value.pos.offset, syntax.last_offset(node))
	}
	start, end := syntax.first_offset(node), syntax.last_offset(node)
	if end > start && end <= len(code) {
		end = start + len(strings.trim_right_space(code[start:end]))
	}
	add(steps, start, end)
	add(steps, start_with_docs(node, docs_of(node)), end)
}

@(private)
braces_of :: proc(code: string, block: ^ast.Block_Stmt) -> (first, last: int) {
	first, last = block.pos.offset, block.end.offset - 1
	if block.label != nil {
		first = max(first, block.open.offset)
	}
	if first < 0 || last >= len(code) || first >= last || code[first] != '{' || code[last] != '}' {
		return 0, 0
	}
	return
}

@(private)
add_list :: proc(steps: ^Steps, list: []^ast.Expr) {
	if count := len(list); count > 0 {
		add(steps, syntax.first_offset(list[0]), syntax.last_offset(list[count - 1]))
	}
}

@(private)
add_quoted :: proc(steps: ^Steps, start: int, text: string) {
	end := start + len(text)
	if start < steps.offset && steps.offset < end {
		add_word(steps, start + 1, end - 1)
		add(steps, start + 1, end - 1)
	}
	add(steps, start, end)
}

@(private)
add_word :: proc(steps: ^Steps, first, last: int) {
	code := steps.file.text
	start, end := steps.offset, steps.offset
	for start > first && is_word_byte(code[start - 1]) {
		start -= 1
	}
	for end < last && is_word_byte(code[end]) {
		end += 1
	}
	add(steps, start, end)
}

@(private)
add_comment :: proc(steps: ^Steps, comment: ^ast.Comment_Group) {
	for token in comment.list {
		start, end := token.pos.offset, token.pos.offset + len(token.text)
		if start <= steps.offset && steps.offset <= end {
			add_word(steps, start, end)
			add(steps, start, end)
			break
		}
	}
	add(steps, comment.pos.offset, comment.end.offset)
}

@(private)
comment_at :: proc(tree: ^ast.File, offset: int) -> ^ast.Comment_Group {
	for comment in tree.comments {
		if comment.pos.offset <= offset && offset <= comment.end.offset {
			return comment
		}
	}
	return nil
}

@(private)
docs_of :: proc(node: ^ast.Node) -> ^ast.Comment_Group {
	#partial switch value in node.derived {
	case ^ast.Value_Decl:
		return value.docs
	case ^ast.Import_Decl:
		return value.docs
	case ^ast.Foreign_Block_Decl:
		return value.docs
	case ^ast.Foreign_Import_Decl:
		return value.docs
	case ^ast.Field:
		return value.docs
	case ^ast.Bit_Field_Field:
		return value.docs
	}
	return nil
}

@(private)
start_with_docs :: proc(node: ^ast.Node, docs: ^ast.Comment_Group) -> int {
	start := syntax.first_offset(node)
	return start if docs == nil else min(start, docs.pos.offset)
}

@(private)
trim :: proc(code: string, start, end: int) -> (trimmed_start, trimmed_end: int) {
	inside := strings.trim_left_space(code[start:end])
	trimmed_start = end - len(inside)
	return trimmed_start, trimmed_start + len(strings.trim_right_space(inside))
}

@(private)
is_word_byte :: proc(character: byte) -> bool {
	switch character {
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', 0x80 ..= 0xff:
		return true
	}
	return false
}
