package machine

@(private)
read_this :: proc(data: rawptr) -> Reading {
	computer := parse_memory_report(read_text("/proc", "meminfo"))
	memory := within_containers(computer, "/sys/fs/cgroup", read_text("/proc/self", "cgroup"))
	return {memory.total, pressure_of(memory), power_in("/sys/class/power_supply")}
}
