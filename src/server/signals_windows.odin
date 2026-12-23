package server

import "../threads"
import "core:os"
import "core:sys/windows"
import "core:time"

foreign import kernel32 "system:Kernel32.lib"

@(default_calling_convention = "system", private = "file")
foreign kernel32 {
	CancelSynchronousIo :: proc(thread: windows.HANDLE) -> windows.BOOL ---
}

@(private)
end_on_signals :: proc() {}

@(private)
standard_input :: proc() -> Input {
	return {reader = os.to_reader(os.stdin), wake = proc(data: rawptr, reading: ^threads.Thread) {
		for !threads.is_done(reading) {
			CancelSynchronousIo(reading.win32_thread)
			time.sleep(time.Millisecond)
		}
	}}
}
