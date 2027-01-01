package machine

import "core:sys/unix"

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
	return
}
