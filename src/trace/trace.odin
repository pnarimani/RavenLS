package trace

import "base:runtime"
@(require) import "core:fmt"
import "core:os"
import "core:prof/spall"
@(require) import "core:strconv"
import "core:sync"
@(require) import "core:time"

IS_ON :: #config(SPALL, false)

when IS_ON {
	Moment :: time.Tick
} else {
	Moment :: struct {}
}

@(private = "file")
BUFFER_SIZE :: 4 << 20

@(private = "file")
output: spall.Context

@(private = "file")
is_running: bool

@(private = "file", thread_local)
buffer: spall.Buffer

start :: proc(path := "") {
	when IS_ON {
		path := path
		if path == "" {
			path = os.get_env("RAVENLS_TRACE", context.temp_allocator)
		}
		if path == "" {
			directory, _ := os.temp_directory(context.temp_allocator)
			path, _ = os.join_path({directory, fmt.tprintf("ravenls-%d.spall", os.get_pid())}, context.temp_allocator)
		}
		frequency, is_precise := time.tsc_frequency(20 * time.Millisecond)
		is_precise &&= ODIN_ARCH == .amd64
		scale := 1_000_000_000 / f64(frequency) if is_precise else 1
		created: bool
		output, created = spall.context_create_with_scale(path, is_precise, scale)
		if !created {
			fmt.eprintfln("ravenls: could not write a trace to %s", path)
			return
		}
		fmt.eprintfln("ravenls: writing a trace to %s", path)
		runtime.add_thread_local_cleaner(finish_thread)
		is_running = true
		name_thread("main")
	}
}

finish :: proc() {
	when IS_ON {
		if !is_running {
			return
		}
		finish_thread()
		is_running = false
		spall.context_destroy(&output)
	}
}

@(deferred_none = end)
zone :: #force_inline proc(name: string, detail := "") {
	begin(name, detail)
}

begin :: #force_inline proc(name: string, detail := "") {
	when IS_ON {
		if is_running {
			spall._buffer_begin(&output, buffer_of_thread(), name, detail)
		}
	}
}

end :: #force_inline proc() {
	when IS_ON {
		if is_running {
			spall._buffer_end(&output, buffer_of_thread())
		}
	}
}

note :: #force_inline proc(name: string, count: int) {
	when IS_ON {
		digits: [32]byte
		begin(name, strconv.write_int(digits[:], i64(count), 10))
		end()
	}
}

now :: #force_inline proc() -> (moment: Moment) {
	when IS_ON {
		moment = time.tick_now()
	}
	return
}

note_since :: #force_inline proc(name: string, moment: Moment) {
	when IS_ON {
		if moment != {} {
			note(name, int(time.tick_since(moment) / time.Microsecond))
		}
	}
}

name_thread :: proc(name: string) {
	when IS_ON {
		if is_running {
			spall._buffer_name_thread(&output, buffer_of_thread(), name)
		}
	}
}

@(private = "file")
buffer_of_thread :: proc() -> ^spall.Buffer {
	if buffer.data == nil {
		data := make([]byte, BUFFER_SIZE, runtime.heap_allocator())
		buffer = spall.buffer_create(data, u32(sync.current_thread_id()), u32(os.get_pid()))
	}
	return &buffer
}

@(private = "file")
finish_thread :: proc "odin" () {
	if buffer.data != nil {
		data := buffer.data
		spall.buffer_destroy(&output, &buffer)
		delete(data, runtime.heap_allocator())
	}
}
