package request

import "base:runtime"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:sync"

@(private = "file")
MAX_TOKEN_RESULTS :: 16

Token_Results :: struct {
	mutex:     sync.Mutex,
	allocator: runtime.Allocator,
	entries:   [dynamic]Token_Result,
	last_id:   u64,
}

@(private = "file")
Token_Result :: struct {
	id:   u64,
	uri:  string,
	data: []u32,
}

init_token_results :: proc(results: ^Token_Results, allocator := context.allocator) {
	results.allocator = allocator
	results.entries = make([dynamic]Token_Result, allocator)
}

destroy_token_results :: proc(results: ^Token_Results) {
	for entry in results.entries {
		forget_result(results, entry)
	}
	delete(results.entries)
}

remember_tokens :: proc(ctx: ^Context, uri: string, data: []u32) -> (result_id: string) {
	results := ctx.results
	if results == nil || is_cancelled(ctx) {
		return ""
	}
	sync.guard(&results.mutex)
	#reverse for entry, i in results.entries {
		if entry.uri == uri {
			forget_result(results, entry)
			ordered_remove(&results.entries, i)
		}
	}
	if len(results.entries) == MAX_TOKEN_RESULTS {
		forget_result(results, results.entries[0])
		ordered_remove(&results.entries, 0)
	}
	results.last_id += 1
	append(&results.entries, Token_Result{results.last_id, strings.clone(uri, results.allocator), slice.clone(data, results.allocator)})
	buffer := make([]byte, 20)
	return strconv.write_uint(buffer, results.last_id, 10)
}

recall_tokens :: proc(ctx: ^Context, uri, result_id: string) -> (data: []u32, ok: bool) {
	results := ctx.results
	if results == nil {
		return
	}
	id := strconv.parse_u64(result_id) or_return
	sync.guard(&results.mutex)
	for entry in results.entries {
		if entry.uri == uri && entry.id == id {
			return slice.clone(entry.data), true
		}
	}
	return
}

@(private = "file")
forget_result :: proc(results: ^Token_Results, entry: Token_Result) {
	delete(entry.uri, results.allocator)
	delete(entry.data, results.allocator)
}
