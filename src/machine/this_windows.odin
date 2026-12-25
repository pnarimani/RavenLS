package machine

import "core:sys/windows"

@(private)
read_this :: proc(data: rawptr) -> (reading: Reading) {
	status := windows.MEMORYSTATUSEX {
		dwLength = size_of(windows.MEMORYSTATUSEX),
	}
	if windows.GlobalMemoryStatusEx(&status) {
		reading.total_memory = int(status.ullTotalPhys)
		reading.pressure = pressure_of({int(status.ullTotalPhys), int(status.ullAvailPhys)})
	}
	power: windows.SYSTEM_POWER_STATUS
	if windows.GetSystemPowerStatus(&power) {
		#partial switch power.ACLineStatus {
		case .Offline:
			reading.power = .Battery
		case .Online:
			reading.power = .Plugged_In
		}
	}
	return
}
