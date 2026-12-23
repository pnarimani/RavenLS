package completion

import "../../syntax"
import "../../syntax/parser"
import "../../text"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:strings"

@(private)
Bracket :: enum u8 {
	Top,
	Block,
	Literal,
	Struct,
	Union,
	Enum,
	Bit_Field,
	Procedure_Group,
	Foreign,
	Libraries,
	Parameters,
	Results,
	Call,
	Directive_Call,
	Attribute,
	Group,
	Cast,
	Assertion,
	Index,
	Count,
	Type,
}

@(private)
Lexeme :: struct {
	kind:       tokenizer.Token_Kind,
	start, end: int,
	bracket:    Bracket,
	partner:    int,
	begins:     bool,
	is_ternary: bool,
}

@(private)
Level :: struct {
	bracket:         Bracket,
	opening:         int,
	owner:           tokenizer.Token_Kind,
	header:          tokenizer.Token_Kind,
	declaring:       tokenizer.Token_Kind,
	statement:       int,
	colons:          int,
	questions:       int,
	commas:          int,
	is_case:         bool,
	has_named_parts: bool,
}

@(private)
Surroundings :: enum u8 {
	Code,
	Text,
	Nothing,
}

@(private)
Code :: struct {
	text:        string,
	lexemes:     [dynamic]Lexeme,
	levels:      [dynamic]Level,
	surrounding: Surroundings,
	start, end:  int,
}

@(private)
read_code :: proc(file: ^syntax.File, cursor: int) -> (code: Code) {
	code = {
		text    = file.text,
		lexemes = make([dynamic]Lexeme, 0, 256, context.temp_allocator),
		levels  = make([dynamic]Level, 0, 16, context.temp_allocator),
		start   = cursor,
		end     = cursor,
	}
	first := start_of_declaration(file, cursor)
	append(&code.levels, Level{opening = -1, statement = first})
	scanner := parser.Tokenizer {
		flags = {.Insert_Semicolon},
	}
	parser.init_tokenizer(&scanner, file.text[first:], file.path, nil)
	for {
		token := parser.scan(&scanner)
		start := token.pos.offset + first
		end := start + len(token.text) if token.text != "\n" else start
		if token.kind == .EOF || start > cursor || start == cursor && !is_word(token.kind) {
			return
		}
		#partial switch token.kind {
		case .Comment:
			is_open := !strings.has_prefix(token.text, "/*") || !strings.has_suffix(token.text, "*/")
			if cursor < end || cursor == end && is_open {
				code.surrounding = .Nothing
				return
			}
			continue
		case .String, .Rune, .File_Tag:
			is_closed := token.kind != .File_Tag && len(token.text) > 1 && token.text[len(token.text) - 1] == token.text[0]
			if cursor < end || cursor == end && !is_closed {
				code.surrounding = .Text if token.kind != .Rune else .Nothing
				code.start, code.end = start, end
				append(&code.lexemes, Lexeme{kind = token.kind, start = start, end = end})
				return
			}
		case .Integer, .Float, .Imag:
			if cursor <= end {
				code.surrounding = .Nothing
				return
			}
		case .Semicolon:
			if start == cursor {
				return
			}
		case:
			if is_word(token.kind) && cursor <= end {
				code.start, code.end = start, end
				if start == cursor && !follows_a_dot(&code) {
					code.end = cursor
				}
				return
			}
			if cursor < end {
				return
			}
		}
		add_lexeme(&code, {kind = token.kind, start = start, end = end})
	}
}

@(private)
is_word :: proc(kind: tokenizer.Token_Kind) -> bool {
	return kind == .Ident || kind > .B_Keyword_Begin && kind < .B_Keyword_End
}

@(private)
text_of :: proc(code: ^Code, lexeme: Lexeme) -> string {
	return code.text[lexeme.start:lexeme.end]
}

@(private)
kind_at :: proc(code: ^Code, index: int) -> tokenizer.Token_Kind {
	return code.lexemes[index].kind if index >= 0 && index < len(code.lexemes) else .Invalid
}

@(private)
innermost :: proc(code: ^Code) -> ^Level {
	return &code.levels[len(code.levels) - 1]
}

@(private)
is_block :: proc(bracket: Bracket) -> bool {
	return bracket == .Block || bracket == .Top || bracket == .Foreign
}

@(private)
is_directive :: proc(code: ^Code, index: int) -> bool {
	return kind_at(code, index) == .Ident && kind_at(code, index - 1) == .Hash
}

@(private)
ends_operand :: proc(code: ^Code, index: int) -> bool {
	if index < 0 || code.lexemes[index].begins {
		return false
	}
	lexeme := code.lexemes[index]
	#partial switch lexeme.kind {
	case .Ident:
		if !is_directive(code, index) {
			return true
		}
		switch text_of(code, lexeme) {
		case "file", "line", "directory", "procedure", "caller_location", "branch_location":
			return true
		}
		return false
	case .Integer, .Float, .Imag, .Rune, .String, .Context, .Undef, .Typeid, .Or_Return, .Or_Break, .Or_Continue:
		return true
	case .Close_Paren:
		return lexeme.bracket != .Cast && lexeme.bracket != .Attribute
	case .Close_Bracket:
		return lexeme.bracket == .Index || kind_at(code, lexeme.partner - 1) == .Bit_Set
	case .Close_Brace:
		return true
	case .Pointer:
		return ends_operand(code, index - 1)
	case .Question:
		return kind_at(code, index - 1) == .Period
	}
	return false
}

@(private = "file")
start_of_declaration :: proc(file: ^syntax.File, cursor: int) -> int {
	declarations := syntax.tree(file).decls
	found: ^ast.Node
	#reverse for declaration in declarations {
		if start, _ := syntax.extent_of(declaration); start <= cursor {
			found = declaration
			break
		}
	}
	if found == nil {
		return 0
	}
	start, _ := syntax.extent_of(found)
	start = min(start, len(file.text))
	line_start := int(file.lines[text.line_at(file.lines, start)])
	return start if strings.contains(file.text[line_start:start], "*/") else line_start
}

@(private = "file")
follows_a_dot :: proc(code: ^Code) -> bool {
	kind := kind_at(code, len(code.lexemes) - 1)
	return kind == .Period || kind == .Arrow_Right
}

@(private = "file")
add_lexeme :: proc(code: ^Code, added: Lexeme) {
	lexeme := added
	last := len(code.lexemes) - 1
	index := last + 1
	level := innermost(code)
	starts_statement := last < 0 || code.lexemes[last].begins
	if starts_statement && is_block(level.bracket) && lexeme.kind != .Semicolon {
		level.statement = lexeme.start
		level.colons, level.questions, level.commas = 0, 0, 0
		level.declaring = .Invalid
	}
	#partial switch lexeme.kind {
	case .Open_Paren, .Open_Bracket, .Open_Brace:
		owner: tokenizer.Token_Kind
		#partial switch lexeme.kind {
		case .Open_Paren:
			lexeme.bracket = role_of_paren(code, last)
		case .Open_Bracket:
			lexeme.bracket = role_of_bracket(code, last)
		case .Open_Brace:
			lexeme.bracket = role_of_brace(code, last)
			if lexeme.bracket == .Block {
				owner = level.declaring if level.declaring == .Proc else level.header
				level.header = .Invalid
			}
			level.declaring = .Invalid
		}
		lexeme.begins = lexeme.bracket == .Block || lexeme.bracket == .Foreign
		append(&code.levels, Level{bracket = lexeme.bracket, owner = owner, opening = index, statement = lexeme.end})
	case .Close_Paren, .Close_Bracket, .Close_Brace:
		close_levels(code, lexeme.kind)
		if len(code.levels) > 1 {
			closed := pop(&code.levels)
			lexeme.bracket = closed.bracket
			lexeme.partner = closed.opening
		}
		lexeme.begins = lexeme.bracket == .Block || lexeme.bracket == .Foreign || lexeme.bracket == .Attribute
	case .Semicolon:
		is_newline := lexeme.start == lexeme.end
		if !is_block(level.bracket) {
			if is_newline {
				return
			}
			break
		}
		if is_newline {
			level.header = .Invalid
		}
		level.statement = lexeme.end
		level.colons, level.questions, level.commas = 0, 0, 0
		level.is_case = false
		lexeme.begins = level.header == .Invalid
	case .Comma:
		level.commas += 1
		if !is_block(level.bracket) {
			level.colons, level.questions = 0, 0
			level.declaring = .Invalid
		}
	case .Colon:
		switch {
		case level.questions > 0:
			level.questions -= 1
			lexeme.is_ternary = true
		case level.is_case:
			level.is_case = false
			lexeme.begins = true
		case:
			level.colons += 1
			level.has_named_parts = true
		}
	case .Question:
		level.questions += int(kind_at(code, last) != .Period && kind_at(code, last) != .Open_Bracket)
	case .Eq:
		level.declaring = .Invalid
	case .Case:
		level.is_case = true
	case .If, .When, .For, .Switch:
		if starts_statement || !ends_operand(code, last) {
			level.header = lexeme.kind
		}
	case .Do, .Defer:
		level.header = .Invalid
		lexeme.begins = true
	case .Struct, .Union, .Enum, .Bit_Field, .Proc, .Foreign:
		level.declaring = lexeme.kind
	case .Import:
		if level.declaring == .Foreign {
			level.declaring = .Import
		}
	}
	append(&code.lexemes, lexeme)
}

@(private = "file")
close_levels :: proc(code: ^Code, closing: tokenizer.Token_Kind) {
	#reverse for level, i in code.levels {
		if i == 0 {
			return
		}
		opened := code.lexemes[level.opening].kind
		is_match := opened == .Open_Paren && closing == .Close_Paren || opened == .Open_Bracket && closing == .Close_Bracket || opened == .Open_Brace && closing == .Close_Brace
		if is_match {
			resize(&code.levels, i + 1)
			return
		}
		if opened == .Open_Brace {
			return
		}
	}
}

@(private = "file")
role_of_paren :: proc(code: ^Code, last: int) -> Bracket {
	#partial switch kind_at(code, last) {
	case .Proc, .Struct, .Union:
		return .Parameters
	case .String:
		if kind_at(code, last - 1) == .Proc {
			return .Parameters
		}
	case .Arrow_Right:
		return .Results
	case .At:
		return .Attribute
	case .Cast, .Transmute:
		return .Cast
	case .Period:
		return .Assertion
	}
	if is_directive(code, last) {
		return .Directive_Call
	}
	return .Call if ends_operand(code, last) else .Group
}

@(private = "file")
role_of_bracket :: proc(code: ^Code, last: int) -> Bracket {
	#partial switch kind_at(code, last) {
	case .Map, .Bit_Set:
		return .Type
	case .Matrix:
		return .Count
	}
	return .Index if ends_operand(code, last) else .Count
}

@(private = "file")
role_of_brace :: proc(code: ^Code, last: int) -> Bracket {
	level := innermost(code)
	#partial switch kind_at(code, last) {
	case .Proc:
		return .Procedure_Group
	case .Else:
		return .Block
	}
	#partial switch level.declaring {
	case .Struct:
		return .Struct
	case .Union:
		return .Union
	case .Enum:
		return .Enum
	case .Bit_Field:
		return .Bit_Field
	case .Foreign:
		return .Foreign
	case .Import:
		return .Libraries
	case .Proc:
		return .Block
	}
	if level.header != .Invalid && is_block(level.bracket) {
		return .Block
	}
	is_statement := last < 0 || code.lexemes[last].begins || kind_at(code, last) == .Colon
	return .Block if is_statement && is_block(level.bracket) else .Literal
}
