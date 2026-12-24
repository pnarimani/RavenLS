package format

import "../syntax/parser"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:reflect"
import "core:strings"

keep_if_safe :: proc(code: string, edits: []Edit) -> (safe: []Edit, ok: bool) {
	return keep_if_words_stay(code, edits, significant_words(code, scan(code)), nil)
}

@(private)
keep_if_words_stay :: proc(code: string, edits: []Edit, words: []Word, tree: ^ast.File) -> (safe: []Edit, ok: bool) {
	if len(edits) == 0 || words_mean_the_same(code, apply(code, edits), words, tree) {
		return edits, true
	}
	return nil, false
}

apply :: proc(code: string, edits: []Edit) -> string {
	result := strings.builder_make(0, len(code) + len(code) / 8)
	written := 0
	for edit in edits {
		strings.write_string(&result, code[written:edit.start])
		strings.write_string(&result, edit.new_text)
		written = edit.end
	}
	strings.write_string(&result, code[written:])
	return strings.to_string(result)
}

means_the_same :: proc(old_code, new_code: string) -> bool {
	return words_mean_the_same(old_code, new_code, significant_words(old_code, scan(old_code)), nil)
}

@(private)
words_mean_the_same :: proc(old_code, new_code: string, old_words: []Word, old_tree: ^ast.File) -> bool {
	new_words := significant_words(new_code, scan(new_code))
	if len(old_words) != len(new_words) {
		return false
	}
	for old_word, i in old_words {
		new_word := new_words[i]
		if old_word.kind != new_word.kind || old_code[old_word.start:old_word.end] != new_code[new_word.start:new_word.end] {
			return false
		}
	}

	changed := make([dynamic]Word_Range)
	for start := 0; start < len(old_words); {
		end, has_changed := next_declaration(old_words, new_words, start)
		if has_changed {
			add_changed_parts(&changed, old_words, new_words, start, end)
		}
		start = end
	}
	if len(changed) == 0 {
		return true
	}
	new_shape := shape_of(excerpt_of(new_code, new_words, changed[:]))
	if new_shape.has_skipped_parts {
		return false
	}
	if old_tree != nil && old_tree.syntax_error_count == 0 {
		return new_shape == shape_of_tree(old_tree, old_words, changed[:])
	}
	return new_shape == shape_of(excerpt_of(old_code, old_words, changed[:]))
}

@(private)
refused_parts :: proc(code: string, edits: []Edit, words: []Word) -> []Range {
	new_code := apply(code, edits)
	refused := make([dynamic]Range)
	applied, shift := 0, 0
	moved :: proc(edits: []Edit, offset: int, applied, shift: ^int) -> int {
		for applied^ < len(edits) && edits[applied^].end <= offset {
			shift^ += len(edits[applied^].new_text) - (edits[applied^].end - edits[applied^].start)
			applied^ += 1
		}
		return offset + shift^
	}

	from := Range{}
	for start := 0; start < len(words); {
		end, _ := next_declaration(words, words, start)
		to := len(code) if end == len(words) else int(words[end].start)
		new_to := len(new_code) if end == len(words) else moved(edits, to, &applied, &shift)
		is_joined := end < len(words) && !starts_its_line(new_code, new_to)
		if is_joined || !means_the_same(code[from.start:to], new_code[from.end:new_to]) {
			append(&refused, Range{from.start, to})
		}
		from = {to, new_to}
		start = end
	}
	return refused[:]
}

@(private = "file")
starts_its_line :: proc(code: string, offset: int) -> bool {
	before := strings.trim_right(code[:offset], " \t\r")
	return before == "" || before[len(before) - 1] == '\n'
}

@(private)
Word :: struct {
	kind:       tokenizer.Token_Kind,
	form:       Form,
	start, end: i32,
}

@(private = "file")
Form :: struct {
	line_breaks:     u8,
	ends_statement:  bool,
	follows_dropped: bool,
}

@(private = "file")
next_declaration :: proc(old_words, new_words: []Word, start: int) -> (end: int, has_changed: bool) {
	depth := 0
	for word, i in old_words[start:] {
		index := start + i
		if index > start && depth == 0 && starts_declaration(old_words, index) && starts_declaration(new_words, index) {
			return index, has_changed
		}
		has_changed ||= word.form != new_words[index].form
		if is_opening(word.kind) {
			depth += 1
		} else if is_closing(word.kind) {
			depth -= 1
		}
	}
	return len(old_words), has_changed
}

@(private = "file")
add_changed_parts :: proc(changed: ^[dynamic]Word_Range, old_words, new_words: []Word, start, end: int) {
	body, has_body := body_of(old_words, start, end)
	if !has_body || has_other_forms(old_words, new_words, start, body.start) || has_other_forms(old_words, new_words, body.end, end) {
		append(changed, Word_Range{start, end, false, has_code(old_words[start:end])})
		return
	}
	depth := 0
	statement := body.start
	for index in body.start ..= body.end {
		is_boundary := index == body.end || depth == 0 && starts_statement(old_words, index) && starts_statement(new_words, index)
		if is_boundary {
			if has_other_forms(old_words, new_words, statement, index) {
				append(changed, Word_Range{statement, index, true, has_code(old_words[statement:index])})
			}
			statement = index
		}
		if is_opening(old_words[index].kind) {
			depth += 1
		} else if is_closing(old_words[index].kind) {
			depth -= 1
		}
	}
}

@(private = "file")
has_code :: proc(words: []Word) -> bool {
	for word, i in words {
		#partial switch word.kind {
		case .Comment, .File_Tag, .Package, .Semicolon, .EOF:
		case:
			if i == 0 || words[i - 1].kind != .Package {
				return true
			}
		}
	}
	return false
}

@(private = "file")
has_other_forms :: proc(old_words, new_words: []Word, start, end: int) -> bool {
	for index in start ..< end {
		if old_words[index].form != new_words[index].form {
			return true
		}
	}
	return false
}

@(private = "file")
body_of :: proc(words: []Word, start, end: int) -> (body: Word_Range, ok: bool) {
	index := start
	skipping: for index + 1 < end {
		#partial switch words[index].kind {
		case .Comment:
			index += 1
		case .At:
			index = after_brackets(words, index + 1, end) if words[index + 1].kind == .Open_Paren else index + 2
		case:
			break skipping
		}
	}
	if index + 3 >= end || words[index].kind != .Ident || words[index + 1].kind != .Colon || words[index + 2].kind != .Colon {
		return
	}
	is_procedure := false
	for index += 3; index < end; {
		#partial switch words[index].kind {
		case .Proc:
			is_procedure = true
			index += 1
		case .Open_Brace:
			after := after_brackets(words, index, end)
			for word in words[after:end] {
				if word.kind != .Comment {
					return
				}
			}
			return {start = index + 1, end = after - 1}, is_procedure
		case .Open_Paren, .Open_Bracket:
			index = after_brackets(words, index, end)
		case:
			index += 1
		}
	}
	return
}

@(private = "file")
after_brackets :: proc(words: []Word, opener, end: int) -> int {
	depth := 0
	for index in opener ..< end {
		if is_opening(words[index].kind) {
			depth += 1
		} else if is_closing(words[index].kind) {
			depth -= 1
			if depth == 0 {
				return index + 1
			}
		}
	}
	return end
}

@(private = "file")
starts_statement :: proc(words: []Word, index: int) -> bool {
	#partial switch words[index].kind {
	case .Else, .Where, .Open_Brace, .Close_Brace, .Close_Paren, .Close_Bracket:
		return false
	}
	return words[index].form.line_breaks > 0 && (words[index - 1].form.ends_statement || words[index].form.follows_dropped) && !follows_attribute(words, index)
}

@(private = "file")
follows_attribute :: proc(words: []Word, index: int) -> bool {
	before := code_word_before(words, index)
	if words[before].kind == .Close_Paren {
		depth := 0
		for ; before > 0; before -= 1 {
			if is_closing(words[before].kind) {
				depth += 1
			} else if is_opening(words[before].kind) {
				depth -= 1
				if depth == 0 {
					break
				}
			}
		}
	}
	return before > 0 && words[code_word_before(words, before)].kind == .At
}

@(private = "file")
code_word_before :: proc(words: []Word, index: int) -> int {
	before := index - 1
	for before > 0 && (words[before].kind == .Comment || words[before].kind == .Semicolon) {
		before -= 1
	}
	return before
}

@(private = "file")
starts_declaration :: proc(words: []Word, index: int) -> bool {
	#partial switch words[index].kind {
	case .Comment, .Ident, .At, .Import, .Foreign, .When, .Hash:
		return starts_statement(words, index)
	}
	return false
}

@(private)
significant_words :: proc(code: string, tokens: []Token) -> []Word {
	words := make([dynamic]Word, 0, len(tokens) + len(tokens) / 4)
	has_ended, has_dropped := false, false
	for token, i in tokens {
		form := Form{line_breaks_that_matter(token), token.ends_statement, has_dropped}
		if token.kind == .Comment {
			form.ends_statement = has_ended
			append(&words, Word{.Comment, form, token.start, token.end})
			continue
		}
		if token.kind == .Semicolon && (has_ended || is_unneeded_semicolon(tokens, i)) {
			has_ended = true
			has_dropped = true
			continue
		}
		if token.kind == .Comma && is_closing(next_code_token(tokens, i).kind) {
			has_dropped = true
			continue
		}
		if has_ended && needs_statement_end(token.kind) {
			append(&words, Word{.Semicolon, {ends_statement = true}, token.start, token.start})
		}
		append(&words, Word{token.kind, form, token.start, token.end})
		has_ended = token.ends_statement
		has_dropped = false
	}
	return words[:]
}

@(private = "file")
line_breaks_that_matter :: proc(token: Token) -> u8 {
	#partial switch token.kind {
	case .Open_Brace, .Else, .Where:
		return u8(min(token.line_breaks, 2))
	case .EOF:
		return 0
	}
	return u8(min(token.line_breaks, 1))
}

@(private = "file")
is_unneeded_semicolon :: proc(tokens: []Token, index: int) -> bool {
	next := next_code_token(tokens, index)
	return next.line_breaks > 0 || next.kind == .Close_Brace || next.kind == .EOF || tokens[index + 1].line_breaks > 0 || tokens[index + 1].kind == .Comment
}

@(private)
next_code_token :: proc(tokens: []Token, index: int) -> Token {
	next := index + 1
	for tokens[next].kind == .Comment {
		next += 1
	}
	return tokens[next]
}

@(private = "file")
needs_statement_end :: proc(kind: tokenizer.Token_Kind) -> bool {
	#partial switch kind {
	case .Close_Brace, .Close_Paren, .Close_Bracket, .Open_Brace, .Else, .Where, .EOF:
		return false
	}
	return true
}

@(private = "file")
Word_Range :: struct {
	start, end:   int,
	is_in_a_body: bool,
	has_code:     bool,
}

@(private = "file")
Excerpt :: struct {
	code:      string,
	number_at: []i32,
	ranges:    []Word_Range,
}

@(private = "file")
has_package_line :: proc(words: []Word) -> bool {
	for word in words {
		if word.kind == .Package {
			return true
		}
	}
	return false
}

@(private = "file")
excerpt_of :: proc(code: string, words: []Word, ranges: []Word_Range) -> Excerpt {
	HEADER :: "package changed\n"
	BODY_START :: "changed :: proc() {\n"
	BODY_END :: "\n}\n"
	excerpt := strings.builder_make(0, len(code) + len(HEADER))
	number_at := make([]i32, len(code) + len(HEADER) + len(ranges) * len(BODY_START + BODY_END) + 1)
	if ranges[0].start > 0 || !has_package_line(words) {
		strings.write_string(&excerpt, HEADER)
	}
	for range in ranges {
		first := indented_start(code, int(words[range.start].start))
		last := int(words[range.end].start) if range.end < len(words) else len(code)
		if range.is_in_a_body {
			strings.write_string(&excerpt, BODY_START)
		}
		number_words(number_at, words, range, strings.builder_len(excerpt) - first)
		strings.write_string(&excerpt, code[first:last])
		if range.is_in_a_body {
			strings.write_string(&excerpt, BODY_END)
		}
	}
	return {strings.to_string(excerpt), number_at, ranges}
}

@(private = "file")
indented_start :: proc(code: string, start: int) -> int {
	line_start := len(strings.trim_right(code[:start], " \t"))
	return line_start if line_start == 0 || code[line_start - 1] == '\n' else start
}

@(private = "file")
number_words :: proc(number_at: []i32, words: []Word, range: Word_Range, shift: int) {
	for word, i in words[range.start:range.end] {
		if word.end > word.start {
			number_at[int(word.start) + shift] = i32(range.start + i + 1)
		}
	}
}

@(private = "file")
Shape :: struct {
	hash:              u64,
	error_count:       int,
	has_skipped_parts: bool,
}

@(private = "file")
shape_of :: proc(excerpt: Excerpt) -> Shape {
	file, error_count := parse(excerpt.code)
	hash, is_complete := hash_of(file.decls[:], excerpt.number_at, excerpt.ranges)
	return {hash, error_count, !is_complete}
}

@(private = "file")
parse :: proc(code: string) -> (file: ast.File, error_count: int) {
	file.src = code
	state := parser.default_parser()
	state.err = nil
	state.warn = nil
	parser.parse_file(&state, &file)
	return file, state.error_count + state.tok.error_count
}

@(private)
parses_without_errors :: proc(code: string) -> bool {
	_, error_count := parse(code)
	return error_count == 0
}

@(private = "file")
shape_of_tree :: proc(tree: ^ast.File, words: []Word, ranges: []Word_Range) -> Shape {
	number_at := make([]i32, len(tree.src) + 1)
	for range in ranges {
		number_words(number_at, words, range, 0)
	}
	hash, is_complete := hash_of(tree.decls[:], number_at, ranges)
	return {hash, 0, !is_complete}
}

@(private = "file")
hash_of :: proc(declarations: []^ast.Stmt, number_at: []i32, ranges: []Word_Range) -> (hash: u64, is_complete: bool) {
	Walk :: struct {
		hash:      u64,
		number_at: []i32,
	}

	walk := Walk{0xcbf29ce484222325, number_at}
	visitor := ast.Visitor {
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			walk := (^Walk)(visitor.data)
			fact: u64
			if node != nil {
				if _, is_comment := node.derived.(^ast.Comment_Group); is_comment {
					return nil
				}
				word := walk.number_at[clamp(node.pos.offset, 0, len(walk.number_at) - 1)]
				fact = u64(reflect.get_union_variant_raw_tag(node.derived)) + 1 | u64(word) << 32
			}
			walk.hash = (walk.hash ~ fact) * 0x9e3779b97f4a7c15
			walk.hash ~= walk.hash >> 32
			return visitor if node != nil else nil
		},
		data  = &walk,
	}
	unvisited := ranges
	for declaration in declarations {
		if number := int(number_at[declaration.pos.offset]); number > 0 {
			ast.walk(&visitor, declaration)
			unvisited = ranges_after(unvisited, number)
			continue
		}
		for statement in statements_of(declaration) {
			if number := int(number_at[statement.pos.offset]); number > 0 {
				ast.walk(&visitor, statement)
				unvisited = ranges_after(unvisited, number)
			}
		}
	}
	return walk.hash, len(ranges_with_code(unvisited)) == 0
}

@(private = "file")
ranges_after :: proc(ranges: []Word_Range, number: int) -> []Word_Range {
	unvisited := ranges_with_code(ranges)
	if len(unvisited) > 0 && number > unvisited[0].start && number <= unvisited[0].end {
		return unvisited[1:]
	}
	return unvisited
}

@(private = "file")
ranges_with_code :: proc(ranges: []Word_Range) -> []Word_Range {
	for range, i in ranges {
		if range.has_code {
			return ranges[i:]
		}
	}
	return nil
}

@(private = "file")
statements_of :: proc(declaration: ^ast.Stmt) -> []^ast.Stmt {
	value, is_value := declaration.derived.(^ast.Value_Decl)
	if !is_value || len(value.values) != 1 {
		return nil
	}
	procedure, is_procedure := value.values[0].derived.(^ast.Proc_Lit)
	if !is_procedure || procedure.body == nil {
		return nil
	}
	body, is_block := procedure.body.derived.(^ast.Block_Stmt)
	return body.stmts if is_block else nil
}
