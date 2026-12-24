package switch_cases

import "../../refactor"
import "../../sema"
import "../../syntax"
import "core:odin/ast"
import "core:strings"

@(private)
plan_partial :: proc(plan: ^refactor.Plan, target: ^Target) {
	refactor.replace(plan, target.file, target.switch_at, target.switch_at, "#partial ")
}

@(private)
plan_fill :: proc(plan: ^refactor.Plan, target: ^Target) {
	code := target.file.text
	close := target.body.close.offset
	newline := syntax.newline_of(target.file)
	switch_indent := refactor.indentation(code, line_start(code, target.switch_at))
	case_indent := indent_of_cases(target, switch_indent)
	before, after_indent := close, switch_indent
	if at := default_clause(target.clauses); at >= 0 && !(at > 0 && falls_through(target.clauses[at - 1])) {
		before, after_indent = with_comment_above(target.file, target.clauses[at].case_pos.offset, len(case_indent)), case_indent
	}
	start := before
	for start > target.body.open.offset + 1 && is_blank(code[start - 1]) {
		start -= 1
	}
	is_on_own_line := strings.contains_rune(code[start:before], '\n')
	text := refactor.begin_text(plan, target.file, start, start if is_on_own_line else before)
	for member in target.members {
		refactor.write(&text, newline, case_indent, "case .")
		if declared, is_declared := sema.target_of(target.session, member); is_declared {
			refactor.refer(&text, member.name, declared)
		} else {
			refactor.write(&text, member.name)
		}
		refactor.write(&text, ":")
	}
	for variant in target.variants {
		refactor.write(&text, newline, case_indent, "case ")
		if reason, is_refused := refactor.write_type(&text, target.session, target.file, variant, close).?; is_refused {
			refactor.refuse(plan, reason)
			return
		}
		refactor.write(&text, ":")
	}
	if !is_on_own_line {
		refactor.write(&text, newline, after_indent)
	}
	refactor.finish_text(&text)
	if target.is_partial {
		remove_directive(plan, target)
	}
}

@(private = "file")
remove_directive :: proc(plan: ^refactor.Plan, target: ^Target) {
	code := target.file.text
	places := [2]int{target.switch_at, target.label.pos.offset if target.label != nil else target.switch_at}
	for place in places {
		before := strings.trim_right_space(code[:place])
		for strings.has_suffix(before, "*/") {
			before = strings.trim_right_space(before[:max(strings.last_index(before, "/*"), 0)])
		}
		if !strings.has_suffix(before, "#partial") {
			continue
		}
		end := len(before)
		for end < len(code) && (code[end] == ' ' || code[end] == '\t') {
			end += 1
		}
		refactor.replace(plan, target.file, len(before) - len("#partial"), end, "")
		return
	}
	refactor.refuse(plan, "the #partial of the switch cannot be found")
}

@(private = "file")
default_clause :: proc(clauses: []^ast.Case_Clause) -> int {
	for clause, i in clauses {
		if len(clause.list) == 0 {
			return i
		}
	}
	return -1
}

@(private = "file")
falls_through :: proc(clause: ^ast.Case_Clause) -> bool {
	return len(clause.body) > 0 && ends_in_fallthrough(clause.body[len(clause.body) - 1])
}

@(private = "file")
ends_in_fallthrough :: proc(statement: ^ast.Stmt) -> bool {
	if statement == nil {
		return false
	}
	#partial switch node in statement.derived {
	case ^ast.Branch_Stmt:
		return node.tok.kind == .Fallthrough
	case ^ast.When_Stmt:
		return ends_in_fallthrough(node.body) || ends_in_fallthrough(node.else_stmt)
	case ^ast.Block_Stmt:
		return len(node.stmts) > 0 && ends_in_fallthrough(node.stmts[len(node.stmts) - 1])
	}
	return false
}

@(private = "file")
indent_of_cases :: proc(target: ^Target, otherwise: string) -> string {
	code := target.file.text
	for clause in target.clauses {
		start := line_start(code, clause.case_pos.offset)
		if strings.trim_left(code[start:clause.case_pos.offset], " \t") == "" {
			return code[start:clause.case_pos.offset]
		}
	}
	return otherwise
}

@(private = "file")
with_comment_above :: proc(file: ^syntax.File, offset, indent: int) -> int {
	code := file.text
	if strings.trim_left(code[line_start(code, offset):offset], " \t") != "" {
		return offset
	}
	for group in syntax.tree(file).comments {
		start, end := group.pos.offset, group.end.offset
		if end > offset || strings.trim_space(code[end:offset]) != "" || strings.count(code[end:offset], "\n") != 1 {
			continue
		}
		head := code[line_start(code, start):start]
		if strings.trim_left(head, " \t") == "" && len(head) <= indent {
			return start
		}
	}
	return offset
}

@(private = "file")
line_start :: proc(code: string, offset: int) -> int {
	return strings.last_index_byte(code[:offset], '\n') + 1
}

@(private = "file")
is_blank :: proc(character: byte) -> bool {
	return character == ' ' || character == '\t' || character == '\r' || character == '\n'
}
