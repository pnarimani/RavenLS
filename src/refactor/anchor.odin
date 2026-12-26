package refactor

import "../index"
import "../syntax"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:strings"

Anchor_Kind :: enum u8 {
	Line,
	Do,
	Else,
	Defer,
}

Anchor :: struct {
	kind:          Anchor_Kind,
	statement:     ^ast.Node,
	at:            int,
	holder:        ^ast.Node,
	is_file_level: bool,
}

anchor_of :: proc(path: []^ast.Node, at: int) -> (anchor: Anchor, reason: string) {
	for i := at; i >= 0; i -= 1 {
		node := path[i]
		if i == 0 {
			anchor = {kind = .Line, statement = node, at = i}
			break
		}
		kind, is_anchor := anchor_in(path[i - 1], node)
		if is_anchor {
			anchor = {kind = kind, statement = node, at = i, holder = path[i - 1]}
			break
		}
	}
	anchor.is_file_level = true
	for node, i in path[:anchor.at] {
		#partial switch holder in node.derived {
		case ^ast.Proc_Lit:
			if holder.body != nil && path[i + 1].pos.offset == holder.body.pos.offset {
				anchor.is_file_level = false
			}
		case ^ast.Foreign_Block_Decl:
			reason = "the code is in a foreign block"
		}
	}
	return
}

@(private = "file")
anchor_in :: proc(parent, node: ^ast.Node) -> (kind: Anchor_Kind, ok: bool) {
	#partial switch value in parent.derived {
	case ^ast.Block_Stmt:
		if _, is_case := node.derived.(^ast.Case_Clause); is_case {
			return
		}
		for statement in value.stmts {
			if statement == node {
				return .Do if value.uses_do else .Line, true
			}
		}
	case ^ast.Case_Clause:
		for statement in value.body {
			if statement == node {
				return .Line, true
			}
		}
	case ^ast.Defer_Stmt:
		if value.stmt == node {
			_, is_block := node.derived.(^ast.Block_Stmt)
			return .Defer, !is_block
		}
	case ^ast.If_Stmt:
		if value.else_stmt == node {
			_, is_chained := node.derived.(^ast.If_Stmt)
			return .Else, is_chained
		}
	}
	return
}

Evaluation :: struct {
	is_repeated:    bool,
	repeated:       ^ast.Node,
	is_post:        bool,
	is_conditional: bool,
	needs_constant: bool,
	is_case_value:  bool,
}

is_one_of :: proc(expressions: []^ast.Expr, node: ^ast.Node) -> bool {
	for expression in expressions {
		if expression == node {
			return true
		}
	}
	return false
}

evaluation_of :: proc(path: []^ast.Node, anchor: Anchor, at: int) -> (evaluation: Evaluation) {
	evaluation.needs_constant = anchor.is_file_level
	for i in anchor.at ..< at {
		child := path[i + 1]
		#partial switch parent in path[i].derived {
		case ^ast.For_Stmt:
			evaluation.needs_constant ||= is_one_of(parent.unroll_args, child)
			if parent.cond == child || parent.post == child {
				evaluation.is_repeated = true
				evaluation.repeated = parent
				evaluation.is_post = parent.post == child
			}
		case ^ast.Range_Stmt:
			is_unrolled_whole := parent.unroll && len(parent.unroll_args) == 0 && parent.expr == child
			evaluation.needs_constant ||= is_unrolled_whole || is_one_of(parent.unroll_args, child)
			if !is_unrolled_whole && parent.expr == child && i + 2 <= at {
				if bounds, is_range := child.derived.(^ast.Binary_Expr); is_range && is_range_operator(bounds.op.kind) {
					if bounds.right == path[i + 2] {
						evaluation.is_repeated = true
						evaluation.repeated = parent
					}
				}
			}
		case ^ast.Binary_Expr:
			evaluation.is_conditional ||= parent.right == child && (parent.op.kind == .Cmp_And || parent.op.kind == .Cmp_Or)
		case ^ast.Value_Decl:
			evaluation.needs_constant ||= !parent.is_mutable || is_kept_between_calls(parent)
		case ^ast.Ternary_If_Expr:
			evaluation.is_conditional ||= parent.cond != child
		case ^ast.Ternary_When_Expr:
			evaluation.needs_constant ||= parent.cond == child
			evaluation.is_conditional ||= parent.cond != child
		case ^ast.Or_Else_Expr:
			evaluation.is_conditional ||= parent.y == child
		case ^ast.When_Stmt:
			evaluation.needs_constant ||= parent.cond == child
		case ^ast.Case_Clause:
			evaluation.is_conditional = true
			evaluation.is_case_value = true
		case ^ast.Array_Type, ^ast.Fixed_Capacity_Dynamic_Array_Type, ^ast.Matrix_Type, ^ast.Bit_Set_Type, ^ast.Enum_Type, ^ast.Attribute, ^ast.Proc_Type, ^ast.Struct_Type, ^ast.Union_Type, ^ast.Bit_Field_Type:
			evaluation.needs_constant = true
		}
	}
	return
}

@(private = "file")
is_kept_between_calls :: proc(declaration: ^ast.Value_Decl) -> bool {
	for attribute in declaration.attributes {
		for element in attribute.elems {
			name := element
			if pair, is_pair := element.derived.(^ast.Field_Value); is_pair {
				name = pair.field
			}
			if ident, is_ident := name.derived.(^ast.Ident); is_ident && (ident.name == "static" || ident.name == "thread_local") {
				return true
			}
		}
	}
	return false
}

is_range_operator :: proc(kind: tokenizer.Token_Kind) -> bool {
	return kind == .Ellipsis || kind == .Range_Half || kind == .Range_Full
}

Line :: struct {
	using text: Text,
	file:       ^syntax.File,
	anchor:     Anchor,
	indent:     string,
	newline:    string,
	after:      string,
}

open_line :: proc(plan: ^Plan, file: ^syntax.File, anchor: Anchor) -> (line: Line, reason: string) {
	code := file.text
	start, _ := syntax.extent_of(anchor.statement)
	start = before_tags(code, start)
	if anchor.is_file_level {
		start = start_of_documentation(anchor.statement, start)
	}
	line.file = file
	line.anchor = anchor
	line.newline = syntax.newline_of(file)
	keyword: string
	switch anchor.kind {
	case .Line:
		line_start := strings.last_index_byte(code[:start], '\n') + 1
		if line_start == 0 && strings.has_prefix(code, "\ufeff") {
			line_start = len("\ufeff")
		}
		line.indent = indentation(code, line_start)
		if first, last := trimmed(file, line_start, start); first == last {
			line.text = begin_text(plan, file, line_start, line_start)
			write(&line.text, line.indent)
			line.after = line.newline
			if anchor.is_file_level && is_after_blank_line(code, line_start) {
				line.after = strings.concatenate({line.newline, line.newline})
			}
			return
		}
		before := strings.trim_right(code[:start], " \t")
		from := len(before)
		switch {
		case strings.has_prefix(code[line_start + len(line.indent):], "case"):
			line.indent = strings.concatenate({line.indent, "\t"})
		case strings.has_suffix(before, ";"):
			from = len(strings.trim_right(before[:from - 1], " \t"))
			if anchor.holder != nil && anchor.holder.pos.offset >= line_start {
				close_on_own_line(plan, file, anchor, start, line.indent, line.newline)
				line.indent = strings.concatenate({line.indent, "\t"})
			}
		case strings.has_suffix(before, "{"):
			close_on_own_line(plan, file, anchor, start, line.indent, line.newline)
			line.indent = strings.concatenate({line.indent, "\t"})
		}
		line.text = begin_text(plan, file, from, start)
		write(&line.text, line.newline, line.indent)
		line.after = strings.concatenate({line.newline, line.indent})
		return
	case .Do:
		keyword = "do"
	case .Else:
		keyword = "else"
	case .Defer:
		keyword = "defer"
	}
	before := strings.trim_right_space(code[:start])
	if !strings.has_suffix(before, keyword) {
		reason = strings.concatenate({"there is a comment behind '", keyword, "'"})
		return
	}
	at := len(before) - len(keyword)
	line.indent = indentation(code, strings.last_index_byte(code[:at], '\n') + 1)
	line.text = begin_text(plan, file, at if anchor.kind == .Do else len(before), start)
	inner := strings.concatenate({line.indent, "\t"})
	write(&line.text, "{" if anchor.kind == .Do else " {", line.newline, inner)
	line.after = strings.concatenate({line.newline, inner})
	return
}

@(private = "file")
close_on_own_line :: proc(plan: ^Plan, file: ^syntax.File, anchor: Anchor, start: int, indent, newline: string) {
	if anchor.holder == nil {
		return
	}
	block := anchor.holder.derived.(^ast.Block_Stmt) or_else nil
	if block == nil || block.close.offset < start || strings.index_byte(file.text[start:block.close.offset], '\n') >= 0 {
		return
	}
	last := len(strings.trim_right(file.text[:block.close.offset], " \t;"))
	add_edit(plan, file.path, {start = last, end = block.close.offset, text = strings.concatenate({newline, indent}), name_at = MOVES})
}

close_line :: proc(line: ^Line) {
	write(&line.text, line.after)
	file_start := line.text.end
	finish_text(&line.text)
	if line.anchor.kind == .Line {
		return
	}
	plan := line.text.plan
	_, end := syntax.extent_of(line.anchor.statement)
	if line.anchor.kind == .Else {
		indent_lines(plan, line.file, file_start, end)
	}
	add_edit(plan, line.text.path, {start = end, end = end, text = strings.concatenate({line.newline, line.indent, "}"}), name_at = MOVES})
}

@(private = "file")
indent_lines :: proc(plan: ^Plan, file: ^syntax.File, start, end: int) {
	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, file.text[start:end], "", proc(position: tokenizer.Pos, message: string, arguments: ..any) {})
	previous := 0
	for {
		token := tokenizer.scan(&scanner)
		limit := end - start if token.kind == .EOF else token.pos.offset
		for i in previous ..< limit {
			if file.text[start + i] == '\n' && start + i + 1 < end && file.text[start + i + 1] != '\n' && file.text[start + i + 1] != '\r' {
				at := start + i + 1
				add_edit(plan, file.path, {start = at, end = at, text = "\t", name_at = MOVES, is_indent = true})
			}
		}
		if token.kind == .EOF {
			return
		}
		previous = token.pos.offset + len(token.text)
		if strings.has_prefix(token.text, "/*") {
			previous = token.pos.offset
		}
	}
}

@(private)
before_tags :: proc(code: string, start: int) -> int {
	first := start
	for {
		if first > 0 && code[first - 1] == '#' {
			first -= 1
			continue
		}
		end := first
		for end > 0 && (code[end - 1] == ' ' || code[end - 1] == '\t' || code[end - 1] == '\r' || code[end - 1] == '\n') {
			end -= 1
		}
		if end > 0 && code[end - 1] == ')' {
			open := strings.last_index_byte(code[:end - 1], '(')
			end = max(open, 0)
		}
		word := end
		for word > 0 && index.is_word_byte(code[word - 1]) {
			word -= 1
		}
		if word == end || word == 0 || code[word - 1] != '#' {
			return first
		}
		first = word - 1
	}
}

indentation :: proc(code: string, line_start: int) -> string {
	end := line_start
	for end < len(code) && (code[end] == ' ' || code[end] == '\t') {
		end += 1
	}
	return code[line_start:end]
}

@(private = "file")
is_after_blank_line :: proc(code: string, line_start: int) -> bool {
	if line_start == 0 {
		return true
	}
	previous := strings.last_index_byte(code[:line_start - 1], '\n') + 1
	return strings.trim_space(code[previous:line_start]) == ""
}

start_of_documentation :: proc(node: ^ast.Node, start: int) -> int {
	if declaration, is_value := node.derived.(^ast.Value_Decl); is_value && declaration.docs != nil {
		return min(start, declaration.docs.pos.offset)
	}
	return start
}
