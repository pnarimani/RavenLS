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
			append(&changed, Word_Range{start, end})
		}
		start = end
	}
	if len(changed) == 0 {
		return true
	}
	new_shape := shape_of(excerpt_of(new_code, new_words, changed[:]))
	if old_tree != nil && old_tree.syntax_error_count == 0 {
		return new_shape == shape_of_tree(old_tree, old_words, changed[:])
	}
	return new_shape == shape_of(excerpt_of(old_code, old_words, changed[:]))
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
starts_declaration :: proc(words: []Word, index: int) -> bool {
	if words[index].form.line_breaks == 0 || !(words[index - 1].form.ends_statement || words[index].form.follows_dropped) {
		return false
	}
	#partial switch words[index].kind {
	case .Comment, .Ident, .At, .Import, .Foreign, .When, .Hash:
		return true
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
			append(&words, Word{.Semicolon, {}, token.start, token.start})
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
	start, end: int,
}

@(private = "file")
Excerpt :: struct {
	code:      string,
	number_at: []i32,
}

@(private = "file")
excerpt_of :: proc(code: string, words: []Word, ranges: []Word_Range) -> Excerpt {
	HEADER :: "package changed\n"
	excerpt := strings.builder_make(0, len(code) + len(HEADER))
	number_at := make([]i32, len(code) + len(HEADER) + 1)
	if ranges[0].start > 0 {
		strings.write_string(&excerpt, HEADER)
	}
	for range in ranges {
		first := int(words[range.start].start)
		last := int(words[range.end].start) if range.end < len(words) else len(code)
		number_words(number_at, words, range, strings.builder_len(excerpt) - first)
		strings.write_string(&excerpt, code[first:last])
	}
	return {strings.to_string(excerpt), number_at}
}

@(private = "file")
number_words :: proc(number_at: []i32, words: []Word, range: Word_Range, shift: int) {
	for word, i in words[range.start:range.end] {
		number_at[int(word.start) + shift] = i32(range.start + i + 1)
	}
}

@(private = "file")
Shape :: struct {
	hash:        u64,
	error_count: int,
}

@(private = "file")
shape_of :: proc(excerpt: Excerpt) -> Shape {
	file, error_count := parse(excerpt.code)
	return {hash_of(file.decls[:], excerpt.number_at), error_count}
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
	changed := make([dynamic]^ast.Stmt)
	for declaration in tree.decls {
		if number_at[declaration.pos.offset] > 0 {
			append(&changed, declaration)
		}
	}
	return {hash_of(changed[:], number_at), 0}
}

@(private = "file")
hash_of :: proc(declarations: []^ast.Stmt, number_at: []i32) -> u64 {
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
	for declaration in declarations {
		ast.walk(&visitor, declaration)
	}
	return walk.hash
}
