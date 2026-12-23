package sema

import "core:math"
import "core:odin/tokenizer"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

@(private)
parse_integer :: proc(text: string) -> Value {
	number, ok := strconv.parse_i128(text)
	if ok {
		return number
	}
	return nil
}

@(private)
parse_float :: proc(text: string) -> Value {
	number, ok := strconv.parse_f64(text)
	if ok {
		return number
	}
	return nil
}

@(private)
parse_rune :: proc(text: string) -> Value {
	if len(text) < 3 {
		return nil
	}
	inner := text[1:len(text) - 1]
	if inner[0] == '\\' {
		character, _, _, problem := strconv.unquote_char(inner, '\'')
		if problem == nil {
			return i128(character)
		}
		if inner == `\'` {
			return i128('\'')
		}
		return nil
	}
	character, _ := utf8.decode_rune_in_string(inner)
	return i128(character)
}

@(private)
parse_text :: proc(c: ^Program, text: string) -> Value {
	if len(text) < 2 {
		return ""
	}
	inner := text[1:len(text) - 1]
	if text[0] == '`' || strings.index_byte(inner, '\\') < 0 {
		return inner
	}
	unquoted, _, problem := strconv.unquote_string(text, c.owner.allocator)
	return unquoted if problem == nil else inner
}

@(private)
fold_unary :: proc(c: ^Program, kind: tokenizer.Token_Kind, value: Value, type: ^Type) -> Value {
	#partial switch number in value {
	case i128:
		#partial switch kind {
		case .Sub:
			return -number
		case .Add:
			return number
		case .Xor:
			return truncated(c, ~number, type)
		}
	case f64:
		return -number if kind == .Sub else number
	}
	return nil
}

@(private)
truncated :: proc(c: ^Program, number: i128, type: ^Type) -> i128 {
	families := families_of(type)
	size := size_in_bytes_of_basic(c, type)
	if size <= 0 || size >= 16 {
		return number
	}
	mask := i128(1) << uint(size * 8) - 1
	bits := number & mask
	if .Unsigned not_in families && bits >> uint(size * 8 - 1) != 0 {
		return bits - mask - 1
	}
	return bits
}

@(private = "file")
size_in_bytes_of_basic :: proc(c: ^Program, type: ^Type) -> int {
	found := core_type(type)
	if found == nil {
		return 0
	}
	#partial switch variant in found.variant {
	case Basic:
		size, _ := size_of_type(c, found)
		return int(size) if variant.size == POINTER_SIZED else variant.size
	}
	return 0
}

@(private)
as_float :: proc(value: Value) -> (number: f64, ok: bool) {
	#partial switch found in value {
	case f64:
		return found, true
	case i128:
		return f64(found), true
	}
	return
}

@(private = "file")
compare :: proc(kind: tokenizer.Token_Kind, order: int) -> bool {
	#partial switch kind {
	case .Cmp_Eq:
		return order == 0
	case .Not_Eq:
		return order != 0
	case .Lt:
		return order < 0
	case .Gt:
		return order > 0
	case .Lt_Eq:
		return order <= 0
	case .Gt_Eq:
		return order >= 0
	}
	return false
}

@(private = "file")
order_of :: proc(a, b: $T) -> int {
	return -1 if a < b else 1 if a > b else 0
}

@(private)
fold_binary :: proc(kind: tokenizer.Token_Kind, left, right: Value, type: ^Type) -> Value {
	is_compared := is_comparison(kind)
	#partial switch a in left {
	case bool:
		b, same := right.(bool)
		if !same {
			return nil
		}
		#partial switch kind {
		case .Cmp_Eq:
			return a == b
		case .Not_Eq, .Xor:
			return a != b
		case .And:
			return a && b
		case .Or:
			return a || b
		}
		return nil
	case string:
		b, same := right.(string)
		if same && is_compared {
			return compare(kind, strings.compare(a, b))
		}
		return nil
	case i128:
		if b, same := right.(i128); same {
			if is_compared {
				return compare(kind, order_of(a, b))
			}
			if .Float in families_of(type) {
				return fold_floats(kind, f64(a), f64(b))
			}
			return fold_integers(kind, a, b)
		}
	}
	a, is_left := as_float(left)
	b, is_right := as_float(right)
	if !is_left || !is_right {
		return nil
	}
	if is_compared {
		return compare(kind, order_of(a, b))
	}
	return fold_floats(kind, a, b)
}

@(private = "file")
fold_floats :: proc(kind: tokenizer.Token_Kind, a, b: f64) -> Value {
	#partial switch kind {
	case .Add:
		return a + b
	case .Sub:
		return a - b
	case .Mul:
		return a * b
	case .Quo:
		return a / b
	}
	return nil
}

@(private = "file")
fold_integers :: proc(kind: tokenizer.Token_Kind, a, b: i128) -> Value {
	#partial switch kind {
	case .Add:
		return a + b
	case .Sub:
		return a - b
	case .Mul:
		return a * b
	case .Quo:
		if b != 0 {
			return a / b
		}
	case .Mod:
		if b != 0 {
			return a % b
		}
	case .Mod_Mod:
		if b != 0 {
			return a %% b
		}
	case .And:
		return a & b
	case .Or:
		return a | b
	case .Xor:
		return a ~ b
	case .And_Not:
		return a &~ b
	case .Shl:
		if b >= 0 && b < 127 {
			return a << uint(b)
		}
	case .Shr:
		if b >= 0 && b < 127 {
			return a >> uint(b)
		}
	}
	return nil
}

@(private)
convert_constant :: proc(c: ^Program, value: Value, target: ^Type) -> Value {
	families := families_of(target)
	#partial switch number in value {
	case f64:
		if .Integer in families && number == math.trunc(number) && abs(number) < 1e30 {
			return truncated(c, i128(number), target)
		}
	case i128:
		if .Float in families {
			return f64(number)
		}
		if .Integer in families {
			return truncated(c, number, target)
		}
	}
	return value
}

@(private)
is_representable :: proc(c: ^Program, value: Value, target: ^Type) -> bool {
	families := families_of(target)
	#partial switch number in value {
	case bool:
		return .Boolean in families
	case string:
		return .String in families
	case i128:
		if .Integer in families {
			return .Untyped in families || truncated(c, number, target) == number
		}
		return families & {.Float, .Complex, .Quaternion} != {}
	case f64:
		if .Integer in families {
			return number == math.trunc(number) && abs(number) < 1e30 && truncated(c, i128(number), target) == i128(number)
		}
		return families & {.Float, .Complex, .Quaternion} != {}
	}
	return true
}
