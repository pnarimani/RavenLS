package testkit

import "../../src/request"
import "../../src/service"
import "../../src/services/indexing"
import "../probes/index_methods"
import "base:runtime"
import "core:fmt"
import "core:slice"
import "core:testing"
import "core:time"

INDEX_TIMEOUT :: 60 * time.Second

wait_for_index :: proc(client: ^Client, loc := #caller_location) {
	started := time.tick_now()
	for time.tick_since(started) < INDEX_TIMEOUT {
		if is_complete, _ := request_result(client, "test/isIndexComplete", struct {}{}, bool, loc); is_complete {
			return
		}
		time.sleep(5 * time.Millisecond)
	}
	report(client.t, loc, "the index was never completed")
}

@(private = "file")
SERVICES := []service.Service{indexing.SERVICE}

@(private = "file")
PROBES := []request.Feature{{methods = index_methods.METHODS}}

start_indexed_server :: proc(t: ^testing.T, source: string, config := "", odin_root := "", loc := #caller_location) -> ^Client {
	context.allocator = context.temp_allocator
	root := odin_root if odin_root != "" else fixture_root()
	files := slice.to_dynamic(parse_or_report(t, source, loc))
	settings := fmt.aprintf(`{{"odin_root": %q%s%s}}`, root, ", " if config != "" else "", config)
	append(&files, Project_File{"odinls.json", {text = settings}})
	options := default_options()
	options.features = slice.concatenate([][]request.Feature{options.features, PROBES}, runtime.heap_allocator())
	defer delete(options.features, runtime.heap_allocator())
	options.services = SERVICES
	client := start_in_process_server(t, files[:], options, loc)
	wait_for_index(client, loc)
	return client
}
