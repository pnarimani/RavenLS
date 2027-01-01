package workspace

import "core:encoding/json"
import "core:fmt"
import "core:slice"
import "core:strings"

Config_Edit :: enum {
	Added,
	Present,
	Unreadable,
	Unwritable,
}

EMPTY_CONFIG :: "{\n}\n"

@(private = "file")
COLLECTIONS :: "collections"

@(private = "file")
CUSTOM_ATTRIBUTES :: "custom_attributes"

@(private = "file")
Object :: struct {
	open, close:    int,
	last_key:       int,
	end_of_values:  int,
	trailing_comma: int,
}

@(private = "file")
Value :: struct {
	start, end: int,
	object:     Maybe(Object),
	list:       Maybe(Object),
}

@(private = "file")
Edit :: struct {
	start, end: int,
	text:       string,
}

add_collection :: proc(content: string, name, path: string, allocator := context.allocator) -> (edited: string, outcome: Config_Edit) {
	problems := make([dynamic]string, context.temp_allocator)
	config, is_readable := parse_config(transmute([]byte)content, &problems)
	if !is_readable {
		return "", .Unreadable
	}
	if name in config.collections {
		return "", .Present
	}
	top, collections, is_object := find_member(content, COLLECTIONS)
	if !is_object {
		return "", .Unreadable
	}
	member := fmt.tprintf("%s: %s", quoted(name), quoted(path))
	wrapped := fmt.tprintf("{{%s}}", member)
	value, has_collections := collections.?
	edits: [2]Edit
	switch {
	case !has_collections:
		edits = insert_member(content, top, fmt.tprintf("%s: %s", quoted(COLLECTIONS), wrapped))
	case value.object == nil:
		edits[0] = {value.start, value.end, wrapped}
	case:
		edits = insert_member(content, value.object.?, member)
	}
	edited = apply(content, edits, allocator)
	written, is_still_readable := parse_config(transmute([]byte)edited, &problems)
	if !is_still_readable || written.collections[name] != path {
		delete(edited, allocator)
		return "", .Unwritable
	}
	return edited, .Added
}

add_custom_attribute :: proc(content: string, name: string, allocator := context.allocator) -> (edited: string, outcome: Config_Edit) {
	problems := make([dynamic]string, context.temp_allocator)
	config, is_readable := parse_config(transmute([]byte)content, &problems)
	if !is_readable {
		return "", .Unreadable
	}
	if slice.contains(config.custom_attributes, name) {
		return "", .Present
	}
	top, attributes, is_object := find_member(content, CUSTOM_ATTRIBUTES)
	if !is_object {
		return "", .Unreadable
	}
	member := quoted(name)
	wrapped := fmt.tprintf("[%s]", member)
	value, has_attributes := attributes.?
	edits: [2]Edit
	switch {
	case !has_attributes:
		edits = insert_member(content, top, fmt.tprintf("%s: %s", quoted(CUSTOM_ATTRIBUTES), wrapped))
	case value.list == nil:
		edits[0] = {value.start, value.end, wrapped}
	case:
		edits = insert_member(content, value.list.?, member)
	}
	edited = apply(content, edits, allocator)
	written, is_still_readable := parse_config(transmute([]byte)edited, &problems)
	if !is_still_readable || !slice.contains(written.custom_attributes, name) {
		delete(edited, allocator)
		return "", .Unwritable
	}
	return edited, .Added
}

@(private = "file")
quoted :: proc(text: string) -> string {
	encoded, _ := json.marshal(text, allocator = context.temp_allocator)
	return string(encoded)
}

@(private = "file")
apply :: proc(content: string, edits: [2]Edit, allocator := context.allocator) -> string {
	result := strings.builder_make(0, len(content) + 128, allocator)
	copied := 0
	for edit in edits {
		if edit.text == "" {
			continue
		}
		strings.write_string(&result, content[copied:edit.start])
		strings.write_string(&result, edit.text)
		copied = edit.end
	}
	strings.write_string(&result, content[copied:])
	return strings.to_string(result)
}

@(private = "file")
find_member :: proc(content: string, name: string) -> (top: Object, member: Maybe(Value), ok: bool) {
	tokens := json.make_tokenizer(content, .JSON5)
	opening := next_token(&tokens)
	if opening.kind != .Open_Brace {
		return
	}
	top = {open = opening.offset, last_key = -1, trailing_comma = -1}
	for {
		key := next_token(&tokens)
		if key.kind == .Close_Brace {
			top.close = key.offset
			return top, member, true
		}
		next_token(&tokens)
		value := read_value(&tokens)
		if key_text(key) == name {
			member = value
		}
		top.last_key, top.end_of_values, top.trailing_comma = key.offset, value.end, -1
		separator := next_token(&tokens)
		if separator.kind != .Comma {
			top.close = separator.offset
			return top, member, separator.kind == .Close_Brace
		}
		top.trailing_comma = separator.offset
	}
}

@(private = "file")
read_value :: proc(tokens: ^json.Tokenizer) -> (value: Value) {
	token := next_token(tokens)
	value = {start = token.offset, end = token.offset + len(token.text)}
	if token.kind != .Open_Brace && token.kind != .Open_Bracket {
		return
	}
	object := Object{open = token.offset, last_key = -1, trailing_comma = -1}
	depth := 1
	previous, before_previous: json.Token
	expects_key := true
	for depth > 0 {
		inner := next_token(tokens)
		#partial switch inner.kind {
		case .EOF, .Invalid:
			return
		case .Open_Brace, .Open_Bracket:
			depth += 1
		case .Close_Brace, .Close_Bracket:
			depth -= 1
		}
		if depth == 0 {
			object.close = inner.offset
			value.end = inner.offset + len(inner.text)
			if previous.kind == .Comma {
				object.trailing_comma = previous.offset
				object.end_of_values = before_previous.offset + len(before_previous.text)
			} else {
				object.end_of_values = previous.offset + len(previous.text)
			}
			if token.kind == .Open_Brace {
				value.object = object
			} else {
				value.list = object
			}
			return
		}
		if depth == 1 && expects_key && inner.kind != .Close_Brace && inner.kind != .Close_Bracket {
			object.last_key = inner.offset
		}
		expects_key = depth == 1 && inner.kind == .Comma
		before_previous, previous = previous, inner
	}
	return
}

@(private = "file")
next_token :: proc(tokens: ^json.Tokenizer) -> json.Token {
	token, _ := json.get_token(tokens)
	return token
}

@(private = "file")
key_text :: proc(key: json.Token) -> string {
	if key.kind != .String {
		return key.text
	}
	text, _ := json.unquote_string(key, .JSON5, context.temp_allocator)
	return text
}

@(private = "file")
insert_member :: proc(content: string, object: Object, member: string) -> (edits: [2]Edit) {
	is_empty := object.last_key < 0
	if !strings.contains_rune(content[object.open:object.close], '\n') {
		switch {
		case is_empty:
			edits[0] = {object.open + 1, object.open + 1, member}
		case object.trailing_comma >= 0:
			after := object.trailing_comma + 1
			edits[0] = {after, after, fmt.tprintf(" %s,", member)}
		case:
			edits[0] = {object.end_of_values, object.end_of_values, fmt.tprintf(", %s", member)}
		}
		return
	}
	newline := "\r\n" if is_crlf(content) else "\n"
	if is_empty {
		if start := line_start(content, object.close); is_blank(content[start:object.close]) {
			indent := strings.concatenate({indent_of(content, object.open), indent_unit(content)}, context.temp_allocator)
			edits[0] = {start, start, fmt.tprintf("%s%s%s", indent, member, newline)}
		} else {
			indent := strings.concatenate({indent_of(content, object.close), indent_unit(content)}, context.temp_allocator)
			edits[0] = {object.close, object.close, fmt.tprintf("%s%s%s%s%s", newline, indent, member, newline, indent_of(content, object.open))}
		}
		return
	}
	indent := indent_of(content, object.last_key)
	if !is_blank(content[line_start(content, object.last_key):object.last_key]) {
		indent = strings.concatenate({indent_of(content, object.close), indent_unit(content)}, context.temp_allocator)
	}
	after := object.trailing_comma + 1 if object.trailing_comma >= 0 else object.end_of_values
	insertion := past_comments(content, after)
	comma := "," if object.trailing_comma >= 0 else ""
	line := fmt.tprintf("%s%s%s%s", newline, indent, member, comma)
	switch {
	case object.trailing_comma >= 0:
		edits[0] = {insertion, insertion, line}
	case insertion == object.end_of_values:
		edits[0] = {insertion, insertion, strings.concatenate({",", line}, context.temp_allocator)}
	case:
		edits[0] = {object.end_of_values, object.end_of_values, ","}
		edits[1] = {insertion, insertion, line}
	}
	return
}

@(private = "file")
past_comments :: proc(content: string, after: int) -> int {
	end := after
	for {
		next := end
		for next < len(content) && (content[next] == ' ' || content[next] == '\t') {
			next += 1
		}
		rest := content[next:]
		switch {
		case strings.has_prefix(rest, "//"):
			return next + line_length(rest)
		case strings.has_prefix(rest, "/*"):
			length := strings.index(rest[2:], "*/")
			end = next + length + 4
		case rest == "" || rest[0] == '\r' || rest[0] == '\n':
			return next
		case:
			return end
		}
	}
}

@(private = "file")
line_length :: proc(text: string) -> int {
	for character, i in text {
		switch character {
		case '\n', '\r', '\u2028', '\u2029':
			return i
		}
	}
	return len(text)
}

@(private = "file")
is_crlf :: proc(content: string) -> bool {
	first := strings.index_byte(content, '\n')
	return first > 0 && content[first - 1] == '\r'
}

@(private = "file")
line_start :: proc(content: string, offset: int) -> int {
	return strings.last_index_byte(content[:offset], '\n') + 1
}

@(private = "file")
indent_of :: proc(content: string, offset: int) -> string {
	line := content[line_start(content, offset):]
	line = strings.trim_prefix(line, "\ufeff")
	return line[:len(line) - len(strings.trim_left(line, " \t"))]
}

@(private = "file")
is_blank :: proc(text: string) -> bool {
	return strings.trim_left(strings.trim_prefix(text, "\ufeff"), " \t") == ""
}

@(private = "file")
indent_unit :: proc(content: string) -> string {
	tokens := json.make_tokenizer(content, .JSON5)
	next_token(&tokens)
	first := next_token(&tokens)
	if first.kind != .Close_Brace && is_blank(content[line_start(content, first.offset):first.offset]) {
		if indent := indent_of(content, first.offset); indent != "" {
			return indent
		}
	}
	return "\t"
}
