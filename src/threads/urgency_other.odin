#+build !darwin
package threads

set_urgency :: proc(urgency: Urgency) {
}

current_urgency :: proc() -> Urgency {
	return .Unspecified
}
