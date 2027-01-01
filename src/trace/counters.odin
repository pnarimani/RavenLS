package trace

@(require) import "core:sync"

COUNTS :: #config(COUNTS, false)

Counter :: enum {
	Stats,
	Reads,
	Lists,
	Longest_Owner_Turn,
	Calls_While_Serving,
}

@(private = "file")
counters: [Counter]i64

@(private = "file", thread_local)
serving: int

count :: #force_inline proc(counter: Counter) {
	when COUNTS {
		sync.atomic_add(&counters[counter], 1)
		if serving > 0 {
			sync.atomic_add(&counters[.Calls_While_Serving], 1)
		}
	}
}

begin_serving :: #force_inline proc() {
	when COUNTS {
		serving += 1
	}
}

end_serving :: #force_inline proc() {
	when COUNTS {
		serving -= 1
	}
}

record_longest :: #force_inline proc(counter: Counter, value: i64) {
	when COUNTS {
		known := sync.atomic_load(&counters[counter])
		for value > known {
			seen, is_exchanged := sync.atomic_compare_exchange_strong(&counters[counter], known, value)
			if is_exchanged {
				return
			}
			known = seen
		}
	}
}

counted :: proc(counter: Counter) -> i64 {
	when COUNTS {
		return sync.atomic_load(&counters[counter])
	} else {
		return 0
	}
}

reset_counts :: proc() {
	when COUNTS {
		for &counter in counters {
			sync.atomic_store(&counter, 0)
		}
	}
}
