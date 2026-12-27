package testkit

import "../../src/lsp"
import "../../src/request"
import "../../src/service"
import "../../src/services/indexing"
import "../probes/coroutine_warnings"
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

with_index :: proc(options: Options, others: []request.Feature = nil) -> Options {
	indexed := options
	indexed.services = SERVICES
	indexed.features = slice.concatenate([][]request.Feature{options.features, PROBES, others}, context.temp_allocator)
	return indexed
}

WARNING_PROBE := []request.Feature{{methods = coroutine_warnings.METHODS}}

start_coroutine_server :: proc(t: ^testing.T, source: string, settings := "", loc := #caller_location) -> ^Client {
	client := start_indexed_server(t, source, settings = settings, odin_root = ODIN_ROOT, features = WARNING_PROBE, loc = loc)
	client.probes_warnings = true
	return client
}

start_indexed_server :: proc(t: ^testing.T, source: string, settings := "", odin_root := "", features: []request.Feature = nil, support := lsp.Completion_Item_Support{}, editor := "", loc := #caller_location) -> ^Client {
	context.allocator = context.temp_allocator
	options := with_index(default_options(), features)
	options.odin_root = odin_root if odin_root != "" else fixture_root()
	options.settings = settings
	options.completion_items = support
	options.editor = editor
	client := start_in_process_server(t, parse_or_report(t, source, loc), options, loc)
	wait_for_index(client, loc)
	return client
}
