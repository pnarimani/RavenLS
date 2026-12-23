package testkit

import "../../src/lsp"
import "../../src/request"
import "../../src/service"
import "../../src/services/indexing"
import "../probes/index_methods"
import "core:slice"
import "core:testing"
import "core:time"

INDEX_TIMEOUT :: 3 * time.Minute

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

start_indexed_server :: proc(t: ^testing.T, source: string, settings := "", odin_root := "", features: []request.Feature = nil, support := lsp.Completion_Item_Support{}, loc := #caller_location) -> ^Client {
	context.allocator = context.temp_allocator
	options := default_options()
	options.features = slice.concatenate([][]request.Feature{options.features, PROBES, features})
	options.services = SERVICES
	options.odin_root = odin_root if odin_root != "" else fixture_root()
	options.settings = settings
	options.completion_items = support
	client := start_in_process_server(t, parse_or_report(t, source, loc), options, loc)
	wait_for_index(client, loc)
	return client
}
