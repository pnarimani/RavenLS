package machine

import "core:os"
import "core:strings"

power_in :: proc(directory: string) -> Power {
	supplies, _ := os.read_all_directory_by_path(directory, context.temp_allocator)
	is_discharging := false
	for supply in supplies {
		folder := strings.concatenate({directory, "/", supply.name}, context.temp_allocator)
		switch read_text(folder, "type") {
		case "Mains", "USB":
			if read_text(folder, "online") == "1" {
				return .Plugged_In
			}
		case "Battery":
			is_discharging ||= read_text(folder, "scope") != "Device" && read_text(folder, "status") == "Discharging"
		}
	}
	return .Battery if is_discharging else .Plugged_In
}
