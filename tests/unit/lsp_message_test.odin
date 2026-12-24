package unit_tests

import "../../src/lsp"
import "base:runtime"
import "core:encoding/json"
import "core:reflect"
import "core:strings"
import "core:testing"

@(test)
a_request_keeps_its_id_and_raw_params :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	message, problem := lsp.parse_message(`{"jsonrpc":"2.0","id":7,"method":"textDocument/hover","params":{"a":[1,"}"]}}`)
	testing.expect_value(t, problem, nil)
	testing.expect_value(t, message.kind, lsp.Message_Kind.Request)
	testing.expect_value(t, message.id, lsp.Request_Id(i64(7)))
	testing.expect_value(t, message.method, "textDocument/hover")
	testing.expect_value(t, message.params, `{"a":[1,"}"]}`)
}

@(test)
text_ids_and_any_key_order_are_accepted :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	message, problem := lsp.parse_message(`{ "params" : null , "method" : "shut\u0064own", "id" : "a\"b" }`)
	testing.expect_value(t, problem, nil)
	testing.expect_value(t, message.kind, lsp.Message_Kind.Request)
	testing.expect_value(t, message.id, lsp.Request_Id(`a"b`))
	testing.expect_value(t, message.method, "shutdown")
}

@(test)
a_request_with_the_id_null_is_still_a_request :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	message, problem := lsp.parse_message(`{"id":null,"method":"shutdown"}`)
	testing.expect_value(t, problem, nil)
	testing.expect_value(t, message.kind, lsp.Message_Kind.Request)
}

@(test)
messages_without_an_id_are_notifications :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	message, problem := lsp.parse_message(`{"method":"initialized"}`)
	testing.expect_value(t, problem, nil)
	testing.expect_value(t, message.kind, lsp.Message_Kind.Notification)
	testing.expect_value(t, message.params, "")
}

@(test)
messages_without_a_method_are_responses :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	message, problem := lsp.parse_message(`{"id":1,"result":[1,2]}`)
	testing.expect_value(t, problem, nil)
	testing.expect_value(t, message.kind, lsp.Message_Kind.Response)
	testing.expect_value(t, message.result, "[1,2]")

	failure, failure_problem := lsp.parse_message(`{"id":1,"error":{"code":-32601,"message":"no"}}`)
	testing.expect_value(t, failure_problem, nil)
	testing.expect_value(t, failure.kind, lsp.Message_Kind.Response)
	testing.expect_value(t, failure.error, `{"code":-32601,"message":"no"}`)
}

@(test)
broken_messages_name_the_json_rpc_error :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	cases := []struct {body: string, code: lsp.Error_Code}{
		{`{"id":1,`, .Parse_Error},
		{``, .Parse_Error},
		{`{"id":1,"method":"a"} trailing`, .Parse_Error},
		{`{"id":1,"method":"a","params":{"x":tru}}`, .Parse_Error},
		{`[1,2]`, .Invalid_Request},
		{`"text"`, .Invalid_Request},
		{`{"id":1,"method":2}`, .Invalid_Request},
		{`{"id":{},"method":"a"}`, .Invalid_Request},
		{`{"id":1.5,"method":"a"}`, .Invalid_Request},
		{`{}`, .Invalid_Request},
	}
	for c in cases {
		_, problem := lsp.parse_message(c.body)
		testing.expectf(t, problem == c.code, "%s: expected %v, got %v", c.body, c.code, problem)
	}
}

@(test)
params_decode_into_typed_values :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	params: lsp.Did_Change_Params
	ok := lsp.decode(`{
		"textDocument": {"uri": "file:///a.odin", "version": 3, "unknown": [{}]},
		"contentChanges": [
			{"range": {"start": {"line": 1, "character": 2}, "end": {"line": 3, "character": 4}}, "text": "a\nb"},
			{"text": "whole"}
		]
	}`, &params)
	testing.expect(t, ok)
	testing.expect_value(t, params.text_document.uri, "file:///a.odin")
	testing.expect_value(t, params.text_document.version, 3)
	testing.expect_value(t, len(params.content_changes), 2)
	testing.expect_value(t, params.content_changes[0].range.?, lsp.Range{{1, 2}, {3, 4}})
	testing.expect_value(t, params.content_changes[0].text, "a\nb")
	testing.expect_value(t, params.content_changes[1].range, nil)
}

@(test)
params_of_the_wrong_shape_are_refused :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	params: lsp.Did_Change_Params
	testing.expect(t, !lsp.decode(`{"textDocument": 3}`, &params))
	testing.expect(t, !lsp.decode(`[1]`, &params))
}

@(test)
results_and_errors_are_written_as_json_rpc :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	locations := []lsp.Location{{uri = "file:///a.odin", range = {{1, 2}, {3, 4}}}}
	testing.expect_value(
		t,
		lsp.encode_result(i64(1), locations),
		`{"jsonrpc":"2.0","id":1,"result":[{"uri":"file:///a.odin","range":{"start":{"line":1,"character":2},"end":{"line":3,"character":4}}}]}`,
	)
	testing.expect_value(t, lsp.encode_result("x\"y", Maybe(lsp.Hover){}), `{"jsonrpc":"2.0","id":"x\"y","result":null}`)
	testing.expect_value(t, lsp.encode_result(i64(1), []lsp.Location{}), `{"jsonrpc":"2.0","id":1,"result":[]}`)
	testing.expect_value(
		t,
		lsp.encode_error(nil, .Parse_Error, "bad \"json\""),
		`{"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"bad \"json\""}}`,
	)
}

@(test)
notifications_and_requests_are_written_as_json_rpc :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	message := lsp.Show_Message_Params{.Warning, "careful"}
	testing.expect_value(
		t,
		lsp.encode_notification("window/showMessage", message),
		`{"jsonrpc":"2.0","method":"window/showMessage","params":{"type":2,"message":"careful"}}`,
	)
	testing.expect_value(
		t,
		lsp.encode_request(i64(4), "window/showMessage", message),
		`{"jsonrpc":"2.0","id":4,"method":"window/showMessage","params":{"type":2,"message":"careful"}}`,
	)
}

@(test)
unset_optional_fields_are_left_out :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	testing.expect_value(
		t,
		lsp.encode_result(i64(1), lsp.Completion_Item{label = "push", kind = .Function}),
		`{"jsonrpc":"2.0","id":1,"result":{"label":"push","kind":3}}`,
	)
}

@(test)
unset_kinds_are_left_out_instead_of_sent_as_zero :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	testing.expect_value(t, lsp.encode_result(i64(1), lsp.Completion_Item{label = "push"}), `{"jsonrpc":"2.0","id":1,"result":{"label":"push"}}`)
	diagnostic := lsp.encode_result(i64(1), lsp.Diagnostic{message = "odd"})
	testing.expect(t, !strings.contains(diagnostic, "severity"), diagnostic)
}

@(test)
completion_lists_are_written_exactly_like_other_values :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	edit := lsp.Text_Edit{{{0, 4_294_967_295}, {120, 7}}, "say(\"hi\")\n\t"}
	data, _ := json.parse_string(`{"id": 7, "path": "a/b"}`)
	items := []lsp.Completion_Item{
		{},
		{label = "größe 𝄞 \u2028 <b> \x01 \\ / \x7f"},
		{
			label = "push",
			label_details = lsp.Completion_Label_Details{detail = "(a, b)", description = "core:fmt"},
			kind = .Function,
			detail = "proc()",
			is_deprecated = true,
			tags = {.Deprecated},
			documentation = lsp.Markup_Content{lsp.MARKDOWN, "# push\n`x`"},
			sort_text = "0001",
			filter_text = "push",
			insert_text = "push($1)",
			insert_text_format = .Snippet,
			text_edit = edit,
			additional_text_edits = {edit, {new_text = "import \"core:fmt\"\n"}},
			commit_characters = {".", "("},
			data = data,
		},
		{label = "pop", data = json.String("12:/a b/ä.odin")},
	}
	for list in ([]lsp.Completion_List{{}, {items = items}, {is_incomplete = true, items = items}}) {
		written, error := json.marshal(list, {spec = .JSON, sort_maps_by_key = true})
		testing.expect(t, error == nil)
		expected := strings.concatenate({`{"jsonrpc":"2.0","id":1,"result":`, string(written), `}`})
		testing.expect_value(t, lsp.encode_result(i64(1), list), expected)
	}
}

@(test)
edits_are_written_exactly_like_other_values :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for edits in ([][]lsp.Text_Edit{{}, {{{{0, 4_294_967_295}, {120, 7}}, "say(\"hi\")\n\t"}, {new_text = "größe 𝄞"}}}) {
		written, error := json.marshal(edits, {spec = .JSON})
		testing.expect(t, error == nil)
		expected := strings.concatenate({`{"jsonrpc":"2.0","id":1,"result":`, string(written), `}`})
		testing.expect_value(t, lsp.encode_result(i64(1), edits), expected)
	}
}

@(test)
only_values_that_can_be_empty_are_marked_as_optional :: proc(t: ^testing.T) {
	seen := 0
	for type in runtime.type_table {
		if type == nil {
			continue
		}
		if named, is_named := type.variant.(^runtime.Type_Info_Named); is_named && named.pkg == "lsp" {
			seen += 1
			expect_real_options(t, named.name, named.base)
		}
	}
	testing.expect(t, seen > 50, "the message types were not found")
}

@(private = "file")
expect_real_options :: proc(t: ^testing.T, name: string, type: ^runtime.Type_Info) {
	info, is_struct := type.variant.(^runtime.Type_Info_Struct)
	if !is_struct {
		return
	}
	for i in 0 ..< int(info.field_count) {
		tag := reflect.struct_tag_get(reflect.Struct_Tag(info.tags[i]), "json")
		if strings.contains(tag, ",omitempty") {
			testing.expectf(t, can_be_empty(info.types[i]), "%s.%s is always written, so it needs a Maybe", name, info.names[i])
		}
		expect_real_options(t, name, info.types[i])
	}
}

@(private = "file")
can_be_empty :: proc(type: ^runtime.Type_Info) -> bool {
	#partial switch _ in runtime.type_info_base(type).variant {
	case ^runtime.Type_Info_Union, ^runtime.Type_Info_String, ^runtime.Type_Info_Slice, ^runtime.Type_Info_Dynamic_Array, ^runtime.Type_Info_Map:
		return true
	}
	return false
}

@(test)
outlines_and_folds_are_written_exactly_like_other_values :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	leaf := lsp.Document_Symbol{name = "größe \"x\"", detail = "", kind = .Field, range = {{1, 2}, {3, 40}}, selection_range = {{1, 2}, {1, 3}}}
	root := leaf
	root.detail = "proc()\n"
	root.tags = {.Deprecated}
	root.children = {leaf, leaf}
	for symbols in ([][]lsp.Document_Symbol{{}, {leaf}, {root, leaf}}) {
		expect_written_like_other_values(t, lsp.Document_Symbols(symbols))
	}
	expect_written_like_other_values(t, lsp.Document_Symbols([]lsp.Workspace_Symbol{{name = "heal", kind = .Function, container_name = "game"}}))
	exact := lsp.Folding_Range{1, 0, 20, 345, lsp.FOLD_COMMENT}
	for folds in ([][]lsp.Folding_Range{{}, {exact}, {{start_line = 1, end_line = 2}, exact}}) {
		expect_written_like_other_values(t, folds)
	}
}

@(private = "file")
expect_written_like_other_values :: proc(t: ^testing.T, value: any, loc := #caller_location) {
	written, error := json.marshal(value, {spec = .JSON, sort_maps_by_key = true})
	testing.expect(t, error == nil, loc = loc)
	expected := strings.concatenate({`{"jsonrpc":"2.0","id":1,"result":`, string(written), `}`})
	testing.expect_value(t, lsp.encode_result(i64(1), value), expected, loc = loc)
}
