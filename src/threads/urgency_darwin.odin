package threads

foreign import system "system:System"

@(private = "file")
Quality_Of_Service :: enum u32 {
	Unspecified      = 0x00,
	Utility          = 0x11,
	User_Initiated   = 0x19,
	User_Interactive = 0x21,
}

@(private = "file")
foreign system {
	qos_class_self :: proc "c" () -> Quality_Of_Service ---
	pthread_set_qos_class_self_np :: proc "c" (class: Quality_Of_Service, relative_priority: i32) -> i32 ---
}

set_urgency :: proc(urgency: Urgency) {
	switch urgency {
	case .Unspecified:
	case .Background:
		pthread_set_qos_class_self_np(.Utility, 0)
	case .Requested:
		pthread_set_qos_class_self_np(.User_Initiated, 0)
	case .Interactive:
		pthread_set_qos_class_self_np(.User_Interactive, 0)
	}
}

current_urgency :: proc() -> Urgency {
	switch qos_class_self() {
	case .Utility:
		return .Background
	case .User_Initiated:
		return .Requested
	case .User_Interactive:
		return .Interactive
	case .Unspecified:
	}
	return .Unspecified
}
