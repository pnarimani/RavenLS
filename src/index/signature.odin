package index

import "core:odin/ast"
import "core:strings"
import "core:unicode/utf8"

MAX_SIGNATURE_LENGTH :: 256

@(private = "file")
CUT :: "..."

Reading :: struct {
	kind:      Kind,
	flags:     Flags,
	signature: string,
}

read_value :: proc(code: string, value: ^ast.Expr) -> (reading: Reading) {
	#partial switch node in value.derived {
	case ^ast.Proc_Lit:
		flags: Flags = {.Generic} if node.type.generic else {}
		if len(node.where_clauses) > 0 {
			flags += {.Constrained}
		}
		return {.Procedure, flags, one_line(code_of(code, node.type))}
	case ^ast.Proc_Group:
		return {.Procedure_Group, {}, one_line(code_of(code, node))}
	case ^ast.Struct_Type:
		return {.Struct, generic_if(node.poly_params), with_parameters(code, "struct", node.poly_params)}
	case ^ast.Union_Type:
		return {.Union, generic_if(node.poly_params), with_parameters(code, "union", node.poly_params)}
	case ^ast.Enum_Type:
		return {.Enum, {}, "enum" if node.base_type == nil else one_line(strings.concatenate({"enum ", code_of(code, node.base_type)}, context.temp_allocator))}
	case ^ast.Bit_Field_Type:
		return {.Bit_Field, {}, one_line(strings.concatenate({"bit_field ", code_of(code, node.backing_type)}, context.temp_allocator))}
	case ^ast.Bit_Set_Type:
		return {.Bit_Set, {}, one_line(code_of(code, node))}
	case ^ast.Distinct_Type:
		reading = read_value(code, node.type)
		if reading.kind == .Alias || reading.kind == .Constant {
			reading.kind = .Type
		}
		reading.flags += {.Distinct}
		reading.signature = strings.concatenate({"distinct ", reading.signature})
		return
	case ^ast.Pointer_Type, ^ast.Multi_Pointer_Type, ^ast.Array_Type, ^ast.Dynamic_Array_Type, ^ast.Fixed_Capacity_Dynamic_Array_Type, ^ast.Map_Type, ^ast.Matrix_Type, ^ast.Proc_Type, ^ast.Helper_Type, ^ast.Typeid_Type, ^ast.Relative_Type:
		return {.Type, {}, one_line(code_of(code, value))}
	case ^ast.Ident, ^ast.Selector_Expr:
		return {.Alias, {}, one_line(code_of(code, value))}
	}
	return {.Constant, {}, one_line(code_of(code, value))}
}

code_of :: proc(code: string, node: ^ast.Node) -> string {
	if node == nil {
		return ""
	}
	start := clamp(node.pos.offset, 0, len(code))
	return code[start:clamp(node.end.offset, start, len(code))]
}

one_line :: proc(code: string) -> string {
	buffer: [MAX_SIGNATURE_LENGTH]byte
	length := 0
	pending_space := false
	last_comma := -1
	for offset := 0; offset < len(code); {
		character := code[offset]
		width := 1
		switch {
		case character == ' ' || character == '\t' || character == '\n' || character == '\r':
			pending_space = true
			offset += 1
			continue
		case strings.has_prefix(code[offset:], "//"):
			end := strings.index_byte(code[offset:], '\n')
			offset = len(code) if end < 0 else offset + end
			continue
		case strings.has_prefix(code[offset:], "/*"):
			offset = end_of_comment(code, offset)
			pending_space = true
			continue
		case character == '"' || character == '\'' || character == '`':
			width = quoted_length(code[offset:])
		}
		if character == ')' || character == '}' || character == ']' {
			if last_comma >= 0 {
				length = last_comma
				pending_space = false
			}
			if character != '}' {
				pending_space = false
			}
		}
		if pending_space && length > 0 && buffer[length - 1] != '(' && buffer[length - 1] != '[' {
			if length == len(buffer) {
				return cut(buffer[:])
			}
			buffer[length] = ' '
			length += 1
		}
		pending_space = false
		last_comma = length if character == ',' else -1
		copied := copy(buffer[length:], code[offset:][:width])
		length += copied
		if copied < width {
			return cut(buffer[:])
		}
		offset += width
	}
	return strings.clone(string(buffer[:length]))
}

@(private = "file")
cut :: proc(buffer: []byte) -> string {
	end := len(buffer) - len(CUT)
	for end > 0 && !utf8.rune_start(buffer[end]) {
		end -= 1
	}
	return strings.concatenate({string(buffer[:end]), CUT})
}

@(private = "file")
end_of_comment :: proc(code: string, start: int) -> int {
	depth := 0
	for offset := start; offset < len(code); offset += 1 {
		switch {
		case strings.has_prefix(code[offset:], "/*"):
			depth += 1
			offset += 1
		case strings.has_prefix(code[offset:], "*/"):
			depth -= 1
			offset += 1
			if depth == 0 {
				return offset + 1
			}
		}
	}
	return len(code)
}

@(private = "file")
quoted_length :: proc(code: string) -> int {
	quote := code[0]
	for offset := 1; offset < len(code); offset += 1 {
		if code[offset] == '\\' && quote != '`' {
			offset += 1
		} else if code[offset] == quote {
			return offset + 1
		}
	}
	return len(code)
}

@(private = "file")
generic_if :: proc(parameters: ^ast.Field_List) -> Flags {
	return {.Generic} if parameters != nil else {}
}

@(private = "file")
with_parameters :: proc(code, keyword: string, parameters: ^ast.Field_List) -> string {
	if parameters == nil {
		return keyword
	}
	written := one_line(code_of(code, parameters))
	return strings.concatenate({keyword, written} if strings.has_prefix(written, "(") else {keyword, "(", written, ")"})
}
