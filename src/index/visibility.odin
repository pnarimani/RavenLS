package index

import "../syntax"
import "core:odin/ast"
import "core:odin/parser"

PAUSES_TAG :: "pauses"

is_tagged :: proc(attributes: []^ast.Attribute, tag: string) -> bool {
	for attribute in attributes {
		for element in attribute.elems {
			pair := element.derived.(^ast.Field_Value) or_continue
			ident := pair.field.derived.(^ast.Ident) or_continue
			if ident.name == "tag" && is_text(pair.value, tag) {
				return true
			}
		}
	}
	return false
}

flags_of_attributes :: proc(attributes: []^ast.Attribute, inherited: Flags) -> Flags {
	flags := inherited
	for attribute in attributes {
		for element in attribute.elems {
			name := element
			value: ^ast.Expr
			if pair, is_pair := element.derived.(^ast.Field_Value); is_pair {
				name, value = pair.field, pair.value
			}
			ident := name.derived.(^ast.Ident) or_continue
			switch ident.name {
			case "private":
				flags -= {.Package_Private, .File_Private}
				flags += {.File_Private if is_text(value, "file") else .Package_Private}
			case "deprecated":
				flags += {.Deprecated}
			case "test":
				flags += {.Test}
			case "builtin":
				flags += {.Builtin}
			case "enable_target_feature", "require_target_feature":
				flags += {.Needs_Target_Feature}
			}
		}
	}
	return flags
}

@(private)
flags_of_library :: proc(attributes: []^ast.Attribute, inherited: Flags) -> Flags {
	flags := inherited - {.Package_Private, .File_Private}
	for attribute in attributes {
		for element in attribute.elems {
			if ident, is_ident := element.derived.(^ast.Ident); is_ident && ident.name == "export" {
				return flags + {.Package_Private}
			}
		}
	}
	return flags + {.File_Private}
}

@(private)
flags_of_file :: proc(tags: parser.File_Tags) -> Flags {
	switch tags.private {
	case .Public:
	case .Package:
		return {.Package_Private}
	case .File:
		return {.File_Private}
	}
	return {}
}

@(private)
tags_of_file :: proc(file: ^syntax.File) -> parser.File_Tags {
	return parser.parse_file_tags(syntax.tree(file)^, context.temp_allocator)
}

@(private = "file")
is_text :: proc(value: ^ast.Expr, expected: string) -> bool {
	if value == nil {
		return false
	}
	literal, is_literal := value.derived.(^ast.Basic_Lit)
	return is_literal && len(literal.tok.text) >= 2 && literal.tok.text[1:len(literal.tok.text) - 1] == expected
}
