package syntax

import "core:odin/ast"

has_attribute :: proc(attributes: []^ast.Attribute, name: string) -> bool {
	for attribute in attributes {
		for element in attribute.elems {
			named := element
			if pair, is_pair := element.derived.(^ast.Field_Value); is_pair {
				named = pair.field
			}
			if ident, is_ident := named.derived.(^ast.Ident); is_ident && ident.name == name {
				return true
			}
		}
	}
	return false
}
