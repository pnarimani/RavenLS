package semantic_tokens

import "../../request"
import "../../sema"
import "../../syntax"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:slice"

@(private)
Token :: struct {
	start, end: int,
	kind:       Kind,
	modifiers:  Modifiers,
}

@(private = "file")
Collection :: struct {
	classifier: Classifier,
	reading:    sema.Reading,
	start, end: int,
	tokens:     [dynamic]Token,
}

@(private)
tokens_of_every_branch :: proc(ctx: ^request.Context, start, end: int) -> []Token {
	tokens := collect_tokens(ctx, start, end)
	branches := request.branches_elsewhere(ctx, start, end)
	if len(branches) == 0 {
		return tokens
	}
	merged := slice.clone_to_dynamic(tokens)
	for branch in branches {
		#reverse for token, i in merged {
			if token.start >= branch.start && token.start < branch.end {
				ordered_remove(&merged, i)
			}
		}
		for token in collect_tokens(branch.reader, max(start, branch.start), min(end, branch.end)) {
			if token.start >= branch.start && token.start < branch.end {
				append(&merged, token)
			}
		}
	}
	slice.sort_by(merged[:], proc(a, b: Token) -> bool {
		return a.start < b.start
	})
	return merged[:]
}

@(private = "file")
collect_tokens :: proc(ctx: ^request.Context, start, end: int) -> []Token {
	reading, ok := sema.read_span(&ctx.resolver, ctx.file, start, end)
	if !ok {
		return nil
	}
	collection := Collection {
		classifier = classifier_for(ctx),
		reading    = reading,
		start      = start,
		end        = end,
		tokens     = make([dynamic]Token, 0, (end - start) / 8),
	}
	add_package_name(&collection)
	visitor := ast.Visitor {
		data  = &collection,
		visit = visit_node,
	}
	sema.walk_span(reading, &visitor)
	add_punctuated(&collection)
	slice.sort_by(collection.tokens[:], proc(a, b: Token) -> bool {
		return a.start < b.start
	})
	return collection.tokens[:]
}

@(private = "file")
add :: proc(collection: ^Collection, start, end: int, kind: Kind, modifiers := Modifiers{}) {
	if start < end && end >= collection.start && start <= collection.end {
		append(&collection.tokens, Token{start, end, kind, modifiers})
	}
}

@(private = "file")
add_package_name :: proc(collection: ^Collection) {
	tree := syntax.tree(collection.reading.file)
	code := collection.reading.file.text
	after := tree.pkg_token.pos.offset + len(tree.pkg_token.text)
	for after < len(code) && (code[after] == ' ' || code[after] == '\t') {
		after += 1
	}
	end := after + len(tree.pkg_name)
	if tree.pkg_name != "" && end <= len(code) && code[after:end] == tree.pkg_name {
		add(collection, after, end, .Namespace, {.Declaration})
	}
}

@(private = "file")
visit_node :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	if node == nil {
		return nil
	}
	collection := (^Collection)(visitor.data)
	#partial switch value in node.derived {
	case ^ast.Ident:
		add_ident(collection, value)
	case ^ast.Import_Decl:
		if value.name.text != "" {
			start := value.name.pos.offset
			if symbol := sema.import_declared(collection.reading, value); symbol != nil {
				add(collection, start, start + len(value.name.text), .Namespace, {.Declaration} + library_modifiers(&collection.classifier, symbol))
			}
		}
	}
	return visitor
}

@(private = "file")
add_ident :: proc(collection: ^Collection, ident: ^ast.Ident) {
	if ident.name == "" || ident.name == "_" {
		return
	}
	start, end := ident.pos.offset, ident.end.offset
	if end > len(collection.reading.file.text) || collection.reading.file.text[start:end] != ident.name {
		return
	}
	symbol := sema.symbol_written(collection.reading, ident)
	if symbol == nil {
		return
	}
	if kind, modifiers, is_shown := classify(&collection.classifier, symbol); is_shown {
		if symbol.file == collection.reading.file && symbol.ident != nil && symbol.ident.pos.offset == start {
			modifiers += {.Declaration}
		}
		add(collection, start, end, kind, modifiers)
	}
}

@(private = "file")
add_punctuated :: proc(collection: ^Collection) {
	file := collection.reading.file
	from := 0
	for declaration in syntax.tree(file).decls {
		first, last := syntax.extent_of(declaration)
		if max(first, last) >= collection.start {
			break
		}
		from = min(max(first, last), len(file.text))
	}
	reader: tokenizer.Tokenizer
	tokenizer.init(&reader, file.text[from:], file.path, proc(pos: tokenizer.Pos, format: string, args: ..any) {})
	for {
		token := tokenizer.scan(&reader)
		offset := from + token.pos.offset
		if token.kind == .EOF || offset > collection.end {
			return
		}
		#partial switch token.kind {
		case .Hash:
			after := reader
			if name := tokenizer.scan(&after); is_word(name) && name.pos.offset == token.pos.offset + 1 {
				add(collection, offset, from + name.pos.offset + len(name.text), .Macro)
				reader = after
			}
		case .At:
			add_attribute_names(collection, &reader, from)
		}
	}
}

@(private = "file")
add_attribute_names :: proc(collection: ^Collection, reader: ^tokenizer.Tokenizer, from: int) {
	depth := 0
	expects_name := true
	for {
		token := tokenizer.scan(reader)
		#partial switch token.kind {
		case .EOF:
			return
		case .Open_Paren, .Open_Brace, .Open_Bracket:
			depth += 1
			continue
		case .Close_Paren, .Close_Brace, .Close_Bracket:
			depth -= 1
		case .Comma:
			expects_name = depth == 1
			continue
		case .Comment:
			continue
		case:
			if expects_name && is_word(token) {
				offset := from + token.pos.offset
				add(collection, offset, offset + len(token.text), .Decorator)
			}
		}
		if token.kind != .Semicolon {
			expects_name = false
		}
		if depth <= 0 {
			return
		}
	}
}

@(private = "file")
is_word :: proc(token: tokenizer.Token) -> bool {
	if token.text == "" {
		return false
	}
	letter := token.text[0]
	return letter == '_' || letter >= 'a' && letter <= 'z' || letter >= 'A' && letter <= 'Z'
}
