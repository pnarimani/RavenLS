package completion

import "../../documentation"
import "../../trace"
import "base:runtime"
import "core:reflect"
import "core:slice"
import "core:strings"

@(private = "file", rodata)
CONVENTIONS := []string{"odin", "contextless", "com", "c", "cdecl", "system", "stdcall", "std", "fastcall", "fast", "none", "naked", "win64", "sysv", "vectorcall", "preserve/none", "preserve/most", "preserve/all"}

@(private = "file", rodata)
VISIBILITIES := []string{"file", "package"}

@(private = "file", rodata)
LINKAGES := []string{"strong", "weak", "internal", "link_once"}

@(private = "file", rodata)
OPTIMIZATION_MODES := []string{"none", "favor_size"}

@(private = "file", rodata)
BUILD_EXTRAS := []string{"ignore", "darwin:ios", "linux:android"}

@(private)
offer_texts :: proc(c: ^Completer, is_triggered: bool) {
	trace.zone("completion: offer texts")
	last := len(c.lexemes) - 1
	if kind_at(c, last) == .File_Tag {
		offer_file_tag(c)
		return
	}
	if kind_at(c, last) != .String {
		return
	}
	if is_field_tag(c) {
		if !is_triggered {
			offer_field_tag(c)
		}
		return
	}
	#partial switch kind_at(c, last - 1) {
	case .Proc:
		add_values(c, CONVENTIONS)
	case .Eq:
		if innermost(c).bracket != .Attribute || kind_at(c, last - 2) != .Ident {
			return
		}
		switch text_of(c, c.lexemes[last - 2]) {
		case "private":
			add_values(c, VISIBILITIES)
		case "linkage":
			add_values(c, LINKAGES)
		case "optimization_mode":
			add_values(c, OPTIMIZATION_MODES)
		case "default_calling_convention":
			add_values(c, CONVENTIONS)
		}
	}
}

@(private = "file")
Tag_Position :: struct {
	key:              string,
	used:             map[string]bool,
	in_value:         bool,
	key_start, key_end: int,
	value_quote:      string,
	is_new_entry:     bool,
	has_value:        bool,
	has_colon:        bool,
}

@(private = "file")
is_field_tag :: proc(c: ^Completer) -> bool {
	level := innermost(c)
	return level.bracket == .Struct || level.bracket == .Bit_Field
}

@(private = "file")
tag_position :: proc(c: ^Completer) -> (position: Tag_Position, ok: bool) {
	last := len(c.lexemes) - 1
	if last < 0 || c.lexemes[last].kind != .String || !is_field_tag(c) {
		return
	}
	lexeme := c.lexemes[last]
	text := c.text[lexeme.start:lexeme.end]
	if len(text) < 1 || text[0] != '`' && text[0] != '"' {
		return
	}
	quote := text[0]
	position.value_quote = `"` if quote == '`' else `\"`
	content_start := lexeme.start + 1
	content_end := lexeme.end
	if len(text) >= 2 && text[len(text) - 1] == quote && (quote == '`' || !is_escaped(text, len(text) - 1)) {
		content_end = lexeme.end - 1
	}
	cursor := c.start + len(c.prefix)
	if cursor < content_start {
		cursor = content_start
	}
	if cursor > content_end {
		return
	}
	content := c.text[content_start:content_end]
	pos := cursor - content_start
	position.used = make(map[string]bool, context.temp_allocator)
	position.key_start = content_start + pos
	position.key_end = content_start + pos
	found := false
	offset := 0
	for offset < len(content) {
		for offset < len(content) && content[offset] == ' ' {
			offset += 1
		}
		found ||= pos < offset
		if offset >= len(content) {
			break
		}
		key_start := offset
		for offset < len(content) {
			ch := content[offset]
			if ch == ':' || ch == '"' || ch == '\\' && quote == '"' || ch < ' ' || ch == 0x7f {
				break
			}
			offset += 1
		}
		key := content[key_start:offset]
		is_at_key := !found && pos <= offset
		if is_at_key {
			found = true
			take_key(&position, content[offset:], key, pos == key_start)
			if !position.is_new_entry {
				position.key_start = content_start + key_start
				position.key_end = content_start + offset
			}
		}
		if offset >= len(content) || content[offset] != ':' || !strings.has_prefix(content[offset + 1:], position.value_quote) {
			break
		}
		value_start := offset + 1 + len(position.value_quote)
		offset = value_start
		for offset < len(content) && !strings.has_prefix(content[offset:], position.value_quote) {
			offset += 2 if content[offset] == '\\' else 1
		}
		value_end := min(offset, len(content))
		if !found && pos >= value_start && pos <= value_end {
			found = true
			position.key = key
			position.in_value = true
			position.key_start = content_start + value_start
			position.key_end = content_start + value_end
		} else if (!is_at_key || position.is_new_entry) && key != "" {
			position.used[key] = true
		}
		offset += len(position.value_quote)
	}
	return position, found || offset >= len(content)
}

@(private = "file")
take_key :: proc(position: ^Tag_Position, after: string, key: string, is_at_start: bool) {
	if !strings.has_prefix(after, ":") {
		return
	}
	switch {
	case is_at_start && key != "":
		position.is_new_entry = true
	case strings.has_prefix(after[1:], position.value_quote):
		position.has_value = true
	case:
		position.has_colon = true
	}
}

@(private = "file")
offer_field_tag :: proc(c: ^Completer) {
	position, ok := tag_position(c)
	if !ok {
		return
	}
	if position.in_value {
		if position.key == "json" && takes_omitempty(c, position) {
			offer(c, {label = "omitempty", kind = .Value})
		}
		return
	}
	expands := c.ctx.client.capabilities.text_document.completion.completion_item.snippets
	for word, i in documentation.words_of(.Struct_Tag) {
		if position.used[word.name] {
			continue
		}
		quote := position.value_quote
		if expands {
			quote = snippet_text(quote)
		}
		separator := " " if position.is_new_entry else ""
		insert := word.name if position.has_value else strings.concatenate({word.name, ":", quote, "$1" if expands else "", quote, separator})
		offer(c, {
			label   = word.name,
			kind    = .Property,
			insert  = insert,
			snippet = expands && !position.has_value,
			order   = i32(i),
			start   = position.key_start,
			end     = position.key_end + int(position.has_colon),
		})
	}
}

@(private = "file")
takes_omitempty :: proc(c: ^Completer, position: Tag_Position) -> bool {
	before := c.text[position.key_start:c.start]
	if !strings.contains_rune(before, ',') {
		return false
	}
	options := strings.concatenate({before, c.text[c.end:max(c.end, position.key_end)]}, context.temp_allocator)
	_, _ = strings.split_iterator(&options, ",")
	for option in strings.split_iterator(&options, ",") {
		if option == "omitempty" {
			return false
		}
	}
	return true
}

@(private = "file")
offer_file_tag :: proc(c: ^Completer) {
	start := c.lexemes[len(c.lexemes) - 1].start + len("#+")
	if c.start < start {
		return
	}
	words := strings.fields(c.text[start:c.start], context.temp_allocator)
	if len(words) == 0 {
		add_words(c, .File_Tag)
		return
	}
	given := make([dynamic]string, context.temp_allocator)
	for word in words[1:] {
		append(&given, strings.trim(word, "!,"))
	}
	switch words[0] {
	case "build":
		add_values(c, BUILD_EXTRAS, given[:])
		add_targets(c, reflect.enum_field_names(runtime.Odin_OS_Type), given[:])
		add_targets(c, reflect.enum_field_names(runtime.Odin_Arch_Type), given[:])
	case "feature":
		add_words(c, .Feature, given[:])
	case "vet":
		add_words(c, .Vet_Flag, given[:])
	case "private":
		add_values(c, VISIBILITIES if len(given) == 0 else nil)
	case "analysis":
		add_words(c, .Analysis, given[:])
	}
}

@(private = "file")
add_targets :: proc(c: ^Completer, names, given: []string) {
	for name in names {
		if lower := strings.to_lower(name); lower != "unknown" && !slice.contains(given, lower) {
			offer(c, {label = lower, kind = .Value})
		}
	}
}

@(private = "file")
add_words :: proc(c: ^Completer, kind: documentation.Word_Kind, given: []string = nil) {
	words := documentation.words_of(kind)
	values := make([]string, len(words), context.temp_allocator)
	for word, i in words {
		values[i] = word.name
	}
	add_values(c, values, given)
}

@(private = "file")
add_values :: proc(c: ^Completer, values: []string, given: []string = nil) {
	for value, i in values {
		if !slice.contains(given, value) {
			offer(c, {label = value, kind = .Value, order = i32(i)})
		}
	}
}
