#+build darwin
package unit_tests

import "../../src/cancellation"
import "../../src/service"
import "../../src/tasks"
import "../../src/threads"
import "../testkit"
import "core:fmt"
import "core:slice"
import "core:sync"
import "core:testing"
import "core:time"

@(private = "file")
Urgency_Record :: struct {
	pool:   tasks.Pool,
	seen:   [dynamic]threads.Urgency,
	noted:  sync.Sema,
}

@(private = "file")
note_urgency :: proc(data: rawptr) {
	record := (^Urgency_Record)(data)
	append(&record.seen, threads.current_urgency())
	sync.post(&record.noted)
}

@(test)
a_worker_takes_the_urgency_of_what_it_runs :: proc(t: ^testing.T) {
	record: Urgency_Record
	record.seen = make([dynamic]threads.Urgency, 0, 8)
	defer delete(record.seen)
	tasks.start(&record.pool, 1)
	for lane in ([]tasks.Lane{.Interactive, .Background, .Interactive, .Slow, .Background, .Interactive}) {
		tasks.submit(&record.pool, lane, note_urgency, &record)
		testing.expect(t, sync.wait_with_timeout(&record.noted, 5 * time.Second))
	}
	tasks.stop(&record.pool)
	expected := []threads.Urgency{.Interactive, .Background, .Interactive, .Requested, .Background, .Interactive}
	testing.expectf(t, slice.equal(record.seen[:], expected), "got %v", record.seen)
}

@(private = "file")
urgent_worker := service.Service {
	name = "urgent worker",
	start = proc(host: ^service.Host) -> rawptr {
		service.submit(host, proc(host: ^service.Host, stop: ^cancellation.Token) {
			tell(host, "work", fmt.tprint(threads.current_urgency()))
		}, host, proc(host: ^service.Host) {}, .Requested)
		return host
	},
	stop = proc(data: rawptr) {},
}

@(test)
background_work_starts_with_the_urgency_it_asks_for :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", service_options({urgent_worker}))
	defer testkit.disconnect(client)
	expect_event(client, "work Requested")
}

@(private = "file")
urgency_reporter := service.Service {
	name = "urgency reporter",
	start = proc(host: ^service.Host) -> rawptr {
		tell(host, "owner", fmt.tprint(threads.current_urgency()))
		return host
	},
	stop = proc(data: rawptr) {},
}

@(test)
the_state_owner_is_as_urgent_as_a_request :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", service_options({urgency_reporter}))
	defer testkit.disconnect(client)
	expect_event(client, "owner Interactive")
}
