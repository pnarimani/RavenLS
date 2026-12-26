package completion

import "../../syntax"
import "../../trace"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:strings"

@(private = "file")
STATEMENT_BONUS :: 45

@(private = "file")
Keyword :: struct {
	name:  string,
	block: string,
}

@(private = "file", rodata)
TOP_LEVEL := []Keyword{{"import", ""}, {"foreign", ""}, {"when", "when $1 {\n\t$0\n}"}, {"using", ""}}

@(private = "file", rodata)
PACKAGE := []Keyword{{"package", ""}}

@(private = "file", rodata)
STATEMENTS := []Keyword {
	{"if", "if $1 {\n\t$0\n}"},
	{"for", "for $1 {\n\t$0\n}"},
	{"switch", "switch $1 {\n$0\n}"},
	{"when", "when $1 {\n\t$0\n}"},
	{"return", ""},
	{"defer", ""},
	{"using", ""},
	{"context", ""},
	{"foreign", ""},
}

@(private = "file", rodata)
AFTER_ELSE := []Keyword{{"if", "if $1 {\n\t$0\n}"}, {"when", "when $1 {\n\t$0\n}"}, {"do", ""}}

@(private = "file", rodata)
EXPRESSIONS := []Keyword{{"context", ""}, {"proc", "proc($1) {\n\t$0\n}"}, {"cast", "cast($1)$0"}, {"transmute", "transmute($1)$0"}, {"auto_cast", ""}}

@(private = "file", rodata)
TYPES := []Keyword {
	{"struct", "struct {\n\t$0\n}"},
	{"union", "union {\n\t$0\n}"},
	{"enum", "enum {\n\t$0\n}"},
	{"bit_field", "bit_field ${1:u8} {\n\t$0\n}"},
	{"bit_set", "bit_set[$1]$0"},
	{"map", "map[$1]$0"},
	{"matrix", "matrix[${1:4}, ${2:4}]$0"},
	{"distinct", ""},
}

@(private = "file", rodata)
TYPES_IN_VALUES := []Keyword{{"map", "map[$1]$0"}, {"bit_set", "bit_set[$1]$0"}, {"matrix", "matrix[${1:4}, ${2:4}]$0"}, {"struct", ""}, {"union", ""}, {"enum", ""}}

@(private = "file", rodata)
PROCEDURE_TYPE := []Keyword{{"proc", "proc($1)$0"}}

@(private = "file", rodata)
OPERATORS := []Keyword{{"or_else", ""}, {"or_return", ""}, {"in", ""}, {"not_in", ""}, {"if", ""}, {"when", ""}}

@(private = "file", rodata)
LABELLED := []Keyword{{"for", "for $1 {\n\t$0\n}"}, {"switch", "switch $1 {\n$0\n}"}, {"if", "if $1 {\n\t$0\n}"}}

@(private = "file", rodata)
UNROLLED := []Keyword{{"for", "for $1 in $2 {\n\t$0\n}"}}

@(private = "file", rodata)
UNROLLED_ONCE := []Keyword{{"for", "for $1 {\n\t$0\n}"}}

@(private = "file", rodata)
IN_LOOPS := []Keyword{{"or_break", ""}, {"or_continue", ""}}

@(private = "file", rodata)
WHERE := []Keyword{{"where", ""}}

@(private = "file", rodata)
USING := []Keyword{{"using", ""}}

@(private = "file", rodata)
IMPORT := []Keyword{{"import", ""}}

@(private = "file", rodata)
DYNAMIC := []Keyword{{"dynamic", ""}}

@(private)
offer_keywords :: proc(c: ^Completer) {
	trace.zone("completion: offer keywords")
	switch c.slot {
	case .Top_Level:
		offer_words(c, TOP_LEVEL if has_package(c) else PACKAGE)
	case .Statement:
		offer_words(c, STATEMENTS, STATEMENT_BONUS)
		offer_jumps(c)
	case .Unrolled_Loop:
		offer_words(c, UNROLLED_ONCE if is_unrolled_once(&c.code) else UNROLLED, STATEMENT_BONUS)
	case .Else:
		offer_words(c, AFTER_ELSE)
	case .Definition:
		offer_words(c, TYPES)
		offer_words(c, EXPRESSIONS)
	case .Expression, .Argument, .Literal, .Case:
		offer_words(c, EXPRESSIONS)
		offer_words(c, TYPES_IN_VALUES)
		if kind_at(c, len(c.lexemes) - 1) == .Open_Bracket && innermost(c).bracket == .Count {
			offer_words(c, DYNAMIC)
		}
	case .Type:
		offer_words(c, TYPES)
		offer_words(c, PROCEDURE_TYPE)
		if innermost(c).bracket == .Block && kind_at(c, len(c.lexemes) - 1) == .Colon {
			offer_words(c, LABELLED)
		}
	case .Operator:
		offer_operators(c)
	case .Struct_Field, .Parameter:
		offer_words(c, USING)
	case .Foreign:
		if innermost(c).bracket == .Top && !has_libraries(c) {
			offer_words(c, IMPORT)
		}
	case .None, .Unroll_Count, .Unroll_Argument, .Unroll_Value, .Procedure_Name, .Break, .Continue, .Member, .Method, .Selector, .Directive, .Attribute, .Text:
	}
}

@(private = "file")
has_package :: proc(c: ^Completer) -> bool {
	declaration := syntax.tree(c.ctx.file).pkg_decl
	return declaration != nil && declaration.pos.offset < c.start
}

@(private = "file")
has_libraries :: proc(c: ^Completer) -> bool {
	return c.prefix != "" && len(c.candidates) > 0
}

@(private = "file")
offer_words :: proc(c: ^Completer, keywords: []Keyword, bonus: i32 = 0) {
	can_expand := c.ctx.client.capabilities.text_document.completion.completion_item.snippets && is_line_done(c)
	for keyword in keywords {
		is_block := keyword.block != "" && can_expand
		offer(c, {
			label   = keyword.name,
			kind    = .Snippet if is_block else .Keyword,
			insert  = keyword.block if is_block else keyword.name,
			snippet = is_block,
		}, bonus)
	}
}

@(private)
offer_word :: proc(c: ^Completer, name: string) {
	offer(c, {label = name, kind = .Keyword}, STATEMENT_BONUS)
}

@(private)
is_line_done :: proc(c: ^Completer) -> bool {
	rest := c.text[c.end:]
	line_end := strings.index_byte(rest, '\n')
	return strings.trim(rest[:line_end if line_end >= 0 else len(rest)], " \t\r)},;") == ""
}

@(private = "file")
offer_operators :: proc(c: ^Completer) {
	last := len(c.lexemes) - 1
	if c.lexemes[last].bracket == .Parameters {
		offer_words(c, WHERE)
		return
	}
	offer_words(c, OPERATORS)
	if is_in_loop(c) {
		offer_words(c, IN_LOOPS)
	}
	if is_in_ternary(c) {
		offer_word(c, "else")
	}
	if level := innermost(c); level.header != .Invalid && is_block(level.bracket) {
		offer_word(c, "do")
	}
}

@(private = "file")
is_in_ternary :: proc(c: ^Completer) -> bool {
	#reverse for lexeme, i in c.lexemes {
		if lexeme.start <= innermost(c).statement || lexeme.kind == .Else {
			return false
		}
		if lexeme.kind == .If || lexeme.kind == .When {
			return ends_operand(c, i - 1)
		}
	}
	return false
}

@(private = "file")
offer_jumps :: proc(c: ^Completer) {
	last := c.lexemes[len(c.lexemes) - 1]
	if last.kind == .Close_Brace && last.bracket == .Block && strings.index_byte(c.text[last.end:c.start], '\n') < 0 {
		offer_word(c, "else")
	}
	if owner := innermost(c).owner; owner == .Switch {
		offer_word(c, "case")
		if last := len(c.lexemes) - 1; c.lexemes[last].bracket != .Block || c.lexemes[last].kind != .Open_Brace {
			offer_word(c, "fallthrough")
		}
	}
	if is_in_loop(c) {
		offer_word(c, "break")
		offer_word(c, "continue")
	} else if is_in(c, .Switch) {
		offer_word(c, "break")
	}
}

@(private = "file")
is_in_loop :: proc(c: ^Completer) -> bool {
	return is_in(c, .For)
}

@(private = "file")
is_in :: proc(c: ^Completer, owner: tokenizer.Token_Kind) -> bool {
	#reverse for lexeme in c.lexemes {
		if lexeme.start < innermost(c).statement {
			break
		}
		if lexeme.kind == owner {
			return true
		}
	}
	#reverse for level in c.levels {
		if level.owner == owner {
			return true
		}
		if level.owner == .Proc {
			return false
		}
	}
	return false
}

@(private)
offer_labels :: proc(c: ^Completer) {
	trace.zone("completion: offer labels")
	path := syntax.path_at(c.ctx.file, c.lexemes[len(c.lexemes) - 1].start, context.temp_allocator)
	order: i32
	#reverse for node in path {
		label: ^ast.Expr
		is_loop := false
		#partial switch statement in node.derived {
		case ^ast.Proc_Lit:
			return
		case ^ast.For_Stmt:
			label, is_loop = statement.label, true
		case ^ast.Range_Stmt:
			label, is_loop = statement.label, true
		case ^ast.Switch_Stmt:
			label = statement.label
		case ^ast.Type_Switch_Stmt:
			label = statement.label
		case ^ast.If_Stmt:
			label = statement.label
		case ^ast.Block_Stmt:
			label = statement.label
		}
		if label == nil || c.slot == .Continue && !is_loop {
			continue
		}
		if ident, is_ident := label.derived.(^ast.Ident); is_ident {
			offer(c, {label = ident.name, kind = .Reference, order = order})
			order += 1
		}
	}
}
