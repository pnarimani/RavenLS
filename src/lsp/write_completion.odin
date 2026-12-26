package lsp

import "core:encoding/json"
import "core:strings"

@(private)
write_completion_list :: proc(output: ^strings.Builder, list: Completion_List) -> bool {
	EXPECTED_ITEM_LENGTH :: 192
	reserve(&output.buf, strings.builder_len(output^) + len(list.items) * EXPECTED_ITEM_LENGTH)
	strings.write_string(output, `{"isIncomplete":true,"items":[` if list.is_incomplete else `{"isIncomplete":false,"items":[`)
	for item, i in list.items {
		if i > 0 {
			strings.write_byte(output, ',')
		}
		write_completion_item(output, item) or_return
	}
	strings.write_string(output, `]}`)
	return true
}

@(private)
write_completion_item :: proc(output: ^strings.Builder, item: Completion_Item) -> bool {
	strings.write_string(output, `{"label":`)
	write_text(output, item.label)
	if details, has_details := item.label_details.?; has_details {
		strings.write_string(output, `,"labelDetails":{"detail":`)
		write_text(output, details.detail)
		write_optional_text(output, `,"description":`, details.description)
		strings.write_byte(output, '}')
	}
	if kind, has_kind := item.kind.?; has_kind {
		strings.write_string(output, `,"kind":`)
		strings.write_int(output, int(kind))
	}
	write_optional_text(output, `,"detail":`, item.detail)
	if is_deprecated, is_set := item.is_deprecated.?; is_set {
		strings.write_string(output, `,"deprecated":true` if is_deprecated else `,"deprecated":false`)
	}
	for tag, i in item.tags {
		strings.write_string(output, `,"tags":[` if i == 0 else `,`)
		strings.write_int(output, int(tag))
	}
	if len(item.tags) > 0 {
		strings.write_byte(output, ']')
	}
	if documentation, has_documentation := item.documentation.?; has_documentation {
		strings.write_string(output, `,"documentation":{"kind":`)
		write_text(output, documentation.kind)
		strings.write_string(output, `,"value":`)
		write_text(output, documentation.value)
		strings.write_byte(output, '}')
	}
	write_optional_text(output, `,"sortText":`, item.sort_text)
	write_optional_text(output, `,"filterText":`, item.filter_text)
	write_optional_text(output, `,"insertText":`, item.insert_text)
	if format, has_format := item.insert_text_format.?; has_format {
		strings.write_string(output, `,"insertTextFormat":`)
		strings.write_int(output, int(format))
	}
	if edit, has_edit := item.text_edit.?; has_edit {
		strings.write_string(output, `,"textEdit":`)
		write_edit(output, edit)
	}
	if len(item.additional_text_edits) > 0 {
		strings.write_string(output, `,"additionalTextEdits":`)
		write_edits(output, item.additional_text_edits)
	}
	for character, i in item.commit_characters {
		strings.write_string(output, `,"commitCharacters":[` if i == 0 else `,`)
		write_text(output, character)
	}
	if len(item.commit_characters) > 0 {
		strings.write_byte(output, ']')
	}
	if provider, is_tagged := item.provider.?; is_tagged {
		strings.write_string(output, `,"data":{"provider":`)
		strings.write_int(output, provider)
		if item.configuration != 0 {
			strings.write_string(output, `,"configuration":`)
			strings.write_int(output, item.configuration)
		}
		write_data(output, item.data) or_return
		strings.write_byte(output, '}')
	} else {
		write_data(output, item.data) or_return
	}
	strings.write_byte(output, '}')
	return true
}

@(private = "file")
write_data :: proc(output: ^strings.Builder, data: json.Value) -> bool {
	if data == nil {
		return true
	}
	strings.write_string(output, `,"data":`)
	if text, is_text := data.(json.String); is_text {
		write_text(output, text)
		return true
	}
	return write_value(output, data)
}

@(private)
write_edits :: proc(output: ^strings.Builder, edits: []Text_Edit) {
	EXPECTED_EDIT_LENGTH :: 112
	reserve(&output.buf, strings.builder_len(output^) + len(edits) * EXPECTED_EDIT_LENGTH)
	strings.write_byte(output, '[')
	for edit, i in edits {
		if i > 0 {
			strings.write_byte(output, ',')
		}
		write_edit(output, edit)
	}
	strings.write_byte(output, ']')
}

@(private)
write_edit :: proc(output: ^strings.Builder, edit: Text_Edit) {
	strings.write_string(output, `{"range":`)
	write_range(output, edit.range)
	strings.write_string(output, `,"newText":`)
	write_text(output, edit.new_text)
	strings.write_byte(output, '}')
}

@(private)
write_range :: proc(output: ^strings.Builder, range: Range) {
	strings.write_string(output, `{"start":`)
	write_position(output, range.start)
	strings.write_string(output, `,"end":`)
	write_position(output, range.end)
	strings.write_byte(output, '}')
}

@(private)
write_position :: proc(output: ^strings.Builder, position: Position) {
	strings.write_string(output, `{"line":`)
	write_number(output, position.line)
	strings.write_string(output, `,"character":`)
	write_number(output, position.character)
	strings.write_byte(output, '}')
}

@(private)
write_number :: proc(output: ^strings.Builder, number: u32) {
	digits: [10]byte
	first := len(digits)
	for rest := number; first == len(digits) || rest > 0; rest /= 10 {
		first -= 1
		digits[first] = byte('0' + rest % 10)
	}
	append(&output.buf, ..digits[first:])
}

@(private)
write_optional_text :: proc(output: ^strings.Builder, key, value: string) {
	if value != "" {
		strings.write_string(output, key)
		write_text(output, value)
	}
}

@(private)
write_text :: proc(output: ^strings.Builder, value: string) {
	start := strings.builder_len(output^)
	strings.write_byte(output, '"')
	written := 0
	for i in 0 ..< len(value) {
		escaped: string
		switch value[i] {
		case '"':
			escaped = `\"`
		case '\\':
			escaped = `\\`
		case '\n':
			escaped = `\n`
		case '\t':
			escaped = `\t`
		case 0 ..< ' ', 0x7f ..= 0xff:
			resize(&output.buf, start)
			write_value(output, value)
			return
		case:
			continue
		}
		strings.write_string(output, value[written:i])
		strings.write_string(output, escaped)
		written = i + 1
	}
	strings.write_string(output, value[written:])
	strings.write_byte(output, '"')
}
