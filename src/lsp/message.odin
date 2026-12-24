package lsp

import "core:encoding/json"
import "core:strings"
import "core:unicode/utf8"

Request_Id :: union {
	i64,
	string,
}

Error_Code :: enum i32 {
	None                   = 0,
	Parse_Error            = -32700,
	Invalid_Request        = -32600,
	Method_Not_Found       = -32601,
	Invalid_Params         = -32602,
	Internal_Error         = -32603,
	Server_Not_Initialized = -32002,
	Request_Failed         = -32803,
	Content_Modified       = -32801,
	Request_Cancelled      = -32800,
}

Message_Kind :: enum {
	Request,
	Notification,
	Response,
}

Message :: struct {
	kind:   Message_Kind,
	id:     Request_Id,
	method: string,
	params: string,
	result: string,
	error:  string,
}

parse_message :: proc(body: string, allocator := context.allocator) -> (message: Message, problem: Error_Code) {
	body := body
	if !json.is_valid(transmute([]byte)body, .JSON, true) {
		body = replace_invalid_bytes(body, allocator)
		if !json.is_valid(transmute([]byte)body, .JSON, true) {
			return {}, .Parse_Error
		}
	}
	parser := json.make_parser(body, .JSON, true, allocator)
	if parser.curr_token.kind != .Open_Brace {
		return {}, .Invalid_Request
	}

	has_id: bool
	json.advance_token(&parser)
	for parser.curr_token.kind == .String {
		key := parser.curr_token
		json.advance_token(&parser)
		json.advance_token(&parser)
		value := parser.curr_token
		skip_valid_value(&parser)
		raw := body[value.offset:parser.prev_token.offset + len(parser.prev_token.text)]

		switch key.text {
		case `"id"`:
			has_id = true
			#partial switch value.kind {
			case .Integer:
				id: i64
				if json.unmarshal(transmute([]byte)value.text, &id, .JSON, allocator) != nil {
					problem = .Invalid_Request
				}
				message.id = id
			case .String:
				message.id, _ = json.unquote_string(value, .JSON, allocator)
			case .Null:
			case:
				problem = .Invalid_Request
			}
		case `"method"`:
			if value.kind != .String {
				problem = .Invalid_Request
				break
			}
			message.method, _ = json.unquote_string(value, .JSON, allocator)
		case `"params"`:
			message.params = "" if value.kind == .Null else raw
		case `"result"`:
			message.result = raw
		case `"error"`:
			message.error = raw
		}

		_ = json.allow_token(&parser, .Comma)
	}

	switch {
	case message.method != "":
		message.kind = .Request if has_id else .Notification
	case has_id:
		message.kind = .Response
	case:
		problem = .Invalid_Request
	}
	return
}

@(private = "file")
replace_invalid_bytes :: proc(body: string, allocator := context.allocator) -> string {
	if utf8.valid_string(body) {
		return body
	}
	repaired := make([]byte, len(body), allocator)
	copy(repaired, body)
	for offset := 0; offset < len(body); {
		character, width := utf8.decode_rune(body[offset:])
		if character == utf8.RUNE_ERROR && width <= 1 {
			repaired[offset] = '?'
			width = 1
		}
		offset += width
	}
	return string(repaired)
}

@(private = "file")
skip_valid_value :: proc(parser: ^json.Parser) {
	depth := 0
	for {
		#partial switch parser.curr_token.kind {
		case .Open_Brace, .Open_Bracket:
			depth += 1
		case .Close_Brace, .Close_Bracket:
			depth -= 1
		}
		json.advance_token(parser)
		if depth == 0 {
			return
		}
	}
}

decode :: proc(raw: string, value: ^$T, allocator := context.allocator) -> bool {
	if raw == "" {
		return true
	}
	return json.unmarshal_string(raw, value, .JSON, allocator, {.Skip_Validation}) == nil
}

encode_result :: proc(id: Request_Id, result: any, allocator := context.allocator) -> string {
	output := start_message(allocator)
	write_id(&output, id)
	strings.write_string(&output, `,"result":`)
	if !write_result(&output, result) {
		return encode_error(id, .Internal_Error, "the result could not be written as JSON", allocator)
	}
	return finish_message(&output)
}

encode_error :: proc(id: Request_Id, code: Error_Code, message: string, allocator := context.allocator) -> string {
	Error :: struct {
		code:    Error_Code,
		message: string,
	}
	output := start_message(allocator)
	write_id(&output, id)
	strings.write_string(&output, `,"error":`)
	write_value(&output, Error{code, message})
	return finish_message(&output)
}

encode_notification :: proc(method: string, params: any, allocator := context.allocator) -> string {
	output := start_message(allocator)
	write_call(&output, method, params)
	return finish_message(&output)
}

encode_request :: proc(id: Request_Id, method: string, params: any, allocator := context.allocator) -> string {
	output := start_message(allocator)
	write_id(&output, id)
	write_call(&output, method, params)
	return finish_message(&output)
}

@(private = "file")
write_result :: proc(output: ^strings.Builder, result: any) -> bool {
	switch typed in result {
	case Completion_List:
		return write_completion_list(output, typed)
	case Completion_Item:
		return write_completion_item(output, typed)
	case Document_Symbols:
		if symbols, is_outline := typed.([]Document_Symbol); is_outline {
			write_document_symbols(output, symbols)
			return true
		}
	case []Folding_Range:
		write_folding_ranges(output, typed)
		return true
	case []Selection_Range:
		write_selection_ranges(output, typed)
		return true
	case Semantic_Tokens:
		write_semantic_tokens(output, typed)
		return true
	case Semantic_Tokens_Answer:
		switch answer in typed {
		case Semantic_Tokens:
			write_semantic_tokens(output, answer)
		case Semantic_Tokens_Delta:
			write_semantic_tokens_delta(output, answer)
		case:
			strings.write_string(output, "null")
		}
		return true
	case []Text_Edit:
		write_edits(output, typed)
		return true
	}
	return write_value(output, result)
}

@(private = "file")
start_message :: proc(allocator := context.allocator) -> strings.Builder {
	output := strings.builder_make(0, 512, allocator)
	strings.write_string(&output, `{"jsonrpc":"2.0"`)
	return output
}

@(private = "file")
finish_message :: proc(output: ^strings.Builder) -> string {
	strings.write_byte(output, '}')
	return strings.to_string(output^)
}

@(private = "file")
write_id :: proc(output: ^strings.Builder, id: Request_Id) {
	strings.write_string(output, `,"id":`)
	write_value(output, id)
}

@(private = "file")
write_call :: proc(output: ^strings.Builder, method: string, params: any) {
	strings.write_string(output, `,"method":`)
	write_value(output, method)
	if params != nil {
		strings.write_string(output, `,"params":`)
		write_value(output, params)
	}
}

@(private)
write_value :: proc(output: ^strings.Builder, value: any) -> bool {
	start := strings.builder_len(output^)
	if json.marshal_to_builder(output, value, {spec = .JSON, sort_maps_by_key = true, non_finite_as_null = true}) != nil {
		resize(&output.buf, start)
		strings.write_string(output, "null")
		return false
	}
	return true
}
