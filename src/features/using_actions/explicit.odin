package using_actions

import "../../lsp"
import "../../request"
import "../../sema"
import "../../syntax"
import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private)
make_names_explicit :: proc(ctx: ^request.Context, target: Using) -> lsp.Code_Action {
	action := lsp.Code_Action {
		title = "Replace 'using' with explicit names",
		kind  = lsp.REFACTOR_REWRITE,
	}
	changes, names, problem := plan_changes(ctx, target)
	if problem == "" {
		problem = check_result(ctx, target, changes, names)
	}
	if problem != "" {
		action.disabled = lsp.Disabled_Reason{problem}
		return action
	}
	edits := make([]lsp.Text_Edit, len(changes))
	for change, i in changes {
		edits[i] = {request.range_of(ctx, ctx.file, change.start, change.end), change.text}
	}
	action.edit = edit_of(ctx, edits)
	return action
}

@(private)
Change :: struct {
	start, end: int,
	text:       string,
	copied:     int,
	shift:      int,
}

@(private = "file")
plan_changes :: proc(ctx: ^request.Context, target: Using) -> (changes: []Change, names: []sema.Written_Name, problem: string) {
	session := &ctx.resolver
	if target.is_only_statement {
		return nil, nil, "nothing would be left where a statement is needed"
	}
	for expression in target.expressions {
		written := syntax.source_of(ctx.file, expression)
		if !is_plain(expression) {
			return nil, nil, fmt.aprintf("'%s' would run again for every name", written)
		}
		brought, _ := sema.operand_between(session, ctx.file, expression.pos.offset, expression.end.offset)
		if !sema.brings_known_names(session, brought) {
			return nil, nil, fmt.aprintf("it is unknown which names '%s' brings", written)
		}
	}
	for name in target.names {
		symbol := sema.symbol_at(session, ctx.file, name.pos.offset)
		if symbol == nil || !sema.brings_known_names(session, {mode = .Variable, type = sema.type_of(session, symbol)}) {
			return nil, nil, fmt.aprintf("it is unknown which names '%s' brings", syntax.source_of(ctx.file, name))
		}
	}
	is_known: bool
	if names, is_known = sema.names_of_declaration(session, ctx.file, target.declaration); !is_known {
		return nil, nil, "the names could not be resolved"
	}
	found := make([dynamic]Change)
	append(&found, removal_of(ctx, target))
	for name in names {
		start := name.name.pos.offset
		if start < target.start {
			continue
		}
		if name.role == .Use && name.symbol == nil && name.is_active {
			return nil, nil, fmt.aprintf("'%s' is not declared, so its meaning is unknown", name.name.name)
		}
		prefix, copied := prefix_for(ctx.file, target, name)
		if prefix == "" {
			continue
		}
		switch {
		case prefix == "_":
			return nil, nil, "the value has no name"
		case name.role == .Probe:
			return nil, nil, fmt.aprintf("'#defined(%s)' would no longer find the name", name.name.name)
		case name.role == .Unclear:
			return nil, nil, fmt.aprintf("it is unknown what '%s' names here", name.name.name)
		case name.is_hidden:
			return nil, nil, fmt.aprintf("'%s' means something else where '%s' is used", prefix, name.name.name)
		}
		append(&found, Change{start = start, end = start, text = strings.concatenate({prefix, "."}), copied = copied})
	}
	slice.sort_by(found[:], proc(a, b: Change) -> bool {
		return a.start < b.start
	})
	shift := 0
	for &change in found {
		shift += len(change.text) - (change.end - change.start)
		change.shift = shift
	}
	return found[:], names, ""
}

@(private = "file")
prefix_for :: proc(file: ^syntax.File, target: Using, name: sema.Written_Name) -> (prefix: string, copied: int) {
	if !name.is_exposed {
		return
	}
	for expression in target.expressions {
		if name.expression != nil && expression.pos.offset == name.expression.pos.offset {
			return syntax.source_of(file, expression), expression.pos.offset
		}
	}
	if name.variable == nil || name.variable.ident == nil {
		return
	}
	for written in target.names {
		if written.pos.offset == name.variable.ident.pos.offset {
			return name.variable.name, written.pos.offset
		}
	}
	return
}

@(private = "file")
is_plain :: proc(expression: ^ast.Expr) -> bool {
	#partial switch node in expression.derived {
	case ^ast.Ident:
		return true
	case ^ast.Selector_Expr:
		return is_plain(node.expr)
	case ^ast.Paren_Expr:
		return is_plain(node.expr)
	case ^ast.Deref_Expr:
		return is_plain(node.expr)
	}
	return false
}

@(private = "file")
removal_of :: proc(ctx: ^request.Context, target: Using) -> Change {
	code := ctx.file.text
	if len(target.expressions) == 0 {
		return {start = target.start, end = target.keyword_end}
	}
	start, end := target.start, target.end
	for end < len(code) && (code[end] == ' ' || code[end] == '\t' || code[end] == ';') {
		end += 1
	}
	line_start := start
	for line_start > 0 && (code[line_start - 1] == ' ' || code[line_start - 1] == '\t') {
		line_start -= 1
	}
	is_alone := (line_start == 0 || code[line_start - 1] == '\n') && end < len(code) && (code[end] == '\n' || code[end] == '\r')
	if is_alone {
		start = line_start
		end += strings.index_byte(code[end:], '\n') + 1
	}
	return {start = start, end = end}
}
