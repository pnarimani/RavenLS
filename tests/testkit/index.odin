package testkit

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
