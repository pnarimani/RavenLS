package machine

import "core:sys/unix"

foreign import iokit "system:IOKit.framework"

@(private = "file")
foreign iokit {
	IOPSGetTimeRemainingEstimate :: proc "c" () -> f64 ---
}

@(private = "file")
UNLIMITED :: -2.0

@(private)
read_this :: proc(data: rawptr) -> (reading: Reading) {
	total: u64
	if unix.sysctlbyname("hw.memsize", &total) {
		reading.total_memory = int(total)
	}
	level: i32
	if unix.sysctlbyname("kern.memorystatus_vm_pressure_level", &level) {
		switch level {
		case 1:
			reading.pressure = .Plenty
		case 2:
			reading.pressure = .Low
		case 4:
			reading.pressure = .Critical
		}
	}
	reading.power = .Plugged_In if IOPSGetTimeRemainingEstimate() == UNLIMITED else .Battery
	return
}
