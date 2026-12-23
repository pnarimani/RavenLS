package format

import "../syntax/parser"
import "core:hash"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:reflect"
import "core:strings"

keep_if_safe :: proc(code: string, edits: []Edit, tree: ^ast.File = nil) -> (safe: []Edit, ok: bool) {
	if len(edits) == 0 || means_the_same(code, apply(code, edits), tree) {
		return edits, true
	}
	return nil, false
}

@(private)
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

means_the_same :: proc(old_code, new_code: string, old_tree: ^ast.File = nil) -> bool {
	old_tokens, new_tokens := scan(old_code), scan(new_code)
	if differ_only_in_blanks(old_code, new_code, old_tokens, new_tokens) {
		return true
	}
	old_words := significant_words(old_code, old_tokens)
	new_words := significant_words(new_code, new_tokens)
	if len(old_words) != len(new_words) {
		return false
	}
	for old_word, i in old_words {
		if old_word.kind != new_words[i].kind || old_word.text != new_words[i].text {
			return false
		}
	}
	old_file := old_tree if old_tree != nil else parse(old_code)
	new_file := parse(new_code)
	return old_file.syntax_error_count == new_file.syntax_error_count && tree_shape(old_file, old_words) == tree_shape(new_file, new_words)
}

@(private)
differ_only_in_blanks :: proc(old_code, new_code: string, old_tokens, new_tokens: []Token) -> bool {
	if len(old_tokens) != len(new_tokens) {
		return false
	}
	for old_token, i in old_tokens {
		new_token := new_tokens[i]
		if old_token.kind != new_token.kind || old_token.ends_statement != new_token.ends_statement {
			return false
		}
		if old_code[old_token.start:old_token.end] != new_code[new_token.start:new_token.end] {
			return false
		}
		if old_token.kind != .EOF && !has_equal_line_breaks(old_token, new_token) {
			return false
		}
	}
	return true
}

@(private = "file")
has_equal_line_breaks :: proc(old_token, new_token: Token) -> bool {
	#partial switch old_token.kind {
	case .Open_Brace, .Else, .Where:
		return min(old_token.line_breaks, 2) == min(new_token.line_breaks, 2)
	}
	return min(old_token.line_breaks, 1) == min(new_token.line_breaks, 1)
}

@(private = "file")
Word :: struct {
	kind:   tokenizer.Token_Kind,
	text:   string,
	offset: int,
}

@(private = "file")
significant_words :: proc(code: string, tokens: []Token) -> []Word {
	words := make([dynamic]Word, 0, len(tokens) + len(tokens) / 4)
	has_ended := false
	for token, i in tokens {
		text := code[token.start:token.end]
		if token.kind == .Comment {
			append(&words, Word{.Comment, text, int(token.start)})
			continue
		}
		if token.kind == .Semicolon && (has_ended || is_unneeded_semicolon(tokens, i)) {
			has_ended = true
			continue
		}
		if token.kind == .Comma && is_closing(next_code_token(tokens, i).kind) {
			continue
		}
		if has_ended && needs_statement_end(token.kind) {
			append(&words, Word{.Semicolon, "", int(token.start)})
		}
		append(&words, Word{token.kind, text, int(token.start)})
		has_ended = token.ends_statement
	}
	return words[:]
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
parse :: proc(code: string) -> ^ast.File {
	file := new(ast.File)
	file.src = code
	state := parser.default_parser()
	state.err = nil
	state.warn = nil
	parser.parse_file(&state, file)
	return file
}

@(private = "file")
tree_shape :: proc(file: ^ast.File, words: []Word) -> u64 {
	Walk :: struct {
		hash:  u64,
		words: []Word,
	}

	walk := Walk{0xcbf29ce484222325, words}
	visitor := ast.Visitor {
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			walk := (^Walk)(visitor.data)
			facts: [2]int
			if node != nil {
				if _, is_comment := node.derived.(^ast.Comment_Group); is_comment {
					return nil
				}
				facts = {int(reflect.get_union_variant_raw_tag(node.derived)) + 1, word_at(walk.words, node.pos.offset)}
			}
			walk.hash = hash.fnv64a((cast([^]byte)&facts)[:size_of(facts)], walk.hash)
			return visitor if node != nil else nil
		},
		data  = &walk,
	}
	for declaration in file.decls {
		ast.walk(&visitor, declaration)
	}
	return walk.hash
}

@(private = "file")
word_at :: proc(words: []Word, offset: int) -> int {
	low, high := 0, len(words)
	for high - low > 1 {
		middle := low + (high - low) / 2
		if words[middle].offset <= offset {
			low = middle
		} else {
			high = middle
		}
	}
	return low
}
