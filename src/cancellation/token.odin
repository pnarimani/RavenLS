package cancellation

import "core:sync"

Reason :: enum {
	None,
	Cancelled,
	Content_Modified,
}

Token :: struct {
	reason: Reason,
}

cancel :: proc(token: ^Token, reason := Reason.Cancelled) {
	sync.atomic_compare_exchange_strong(&token.reason, Reason.None, reason)
}

is_cancelled :: proc(token: ^Token) -> bool {
	return sync.atomic_load_explicit(&token.reason, .Relaxed) != .None
}

reason_of :: proc(token: ^Token) -> Reason {
	return sync.atomic_load(&token.reason)
}
