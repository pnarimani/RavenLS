package syntax

import "../trace"
import "core:hash/xxhash"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:slice"

Fingerprint_Of :: enum {
	Declarations,
	Constants,
}

fingerprint_of :: proc(file: ^File, of: Fingerprint_Of) -> u64 {
	trace.zone("syntax: fingerprint", file.path)
	Skipping :: struct {
		of:      Fingerprint_Of,
		skipped: [dynamic][2]int,
	}
	skipping := Skipping{of, make([dynamic][2]int, context.temp_allocator)}
	visitor := ast.Visitor {
		data = &skipping,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			skipping := (^Skipping)(visitor.data)
			#partial switch value in node.derived {
			case ^ast.Value_Decl:
				if skipping.of == .Constants && declares_procedures(value) {
					start, end := extent_of(value)
					append(&skipping.skipped, [2]int{start, end})
					return nil
				}
			case ^ast.Proc_Lit:
				if value.body != nil {
					append(&skipping.skipped, [2]int{value.body.pos.offset, value.body.end.offset})
					return nil
				}
			}
			return visitor
		},
	}
	for declaration in tree(file).decls {
		ast.walk(&visitor, declaration)
	}
	slice.sort_by(skipping.skipped[:], proc(a, b: [2]int) -> bool {
		return a[0] < b[0]
	})
	state, _ := xxhash.XXH3_create_state(context.temp_allocator)
	read := 0
	for range in skipping.skipped {
		if range[0] >= read && range[1] <= len(file.text) {
			add_tokens(state, file.text[read:range[0]])
			read = range[1]
		}
	}
	add_tokens(state, file.text[read:])
	return u64(xxhash.XXH3_64_digest(state))
}

@(private = "file")
declares_procedures :: proc(declaration: ^ast.Value_Decl) -> bool {
	for value in declaration.values {
		#partial switch _ in value.derived {
		case ^ast.Proc_Lit, ^ast.Proc_Group:
		case:
			return false
		}
	}
	return len(declaration.values) > 0
}

@(private = "file")
add_tokens :: proc(state: ^xxhash.XXH3_state, code: string) {
	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, code, "", proc(pos: tokenizer.Pos, format: string, args: ..any) {})
	for {
		token := tokenizer.scan(&scanner)
		#partial switch token.kind {
		case .EOF:
			return
		case .Comment:
			continue
		case .Semicolon:
			token.text = ";"
		}
		xxhash.XXH3_64_update(state, transmute([]u8)token.text)
		xxhash.XXH3_64_update(state, {0})
	}
}
