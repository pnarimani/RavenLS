package unit_tests

import "../../src/cancellation"
import "core:testing"

@(test)
the_first_reason_for_a_cancellation_stays :: proc(t: ^testing.T) {
	token: cancellation.Token
	cancellation.cancel(&token, .Cancelled)
	cancellation.cancel(&token, .Content_Modified)
	testing.expect_value(t, cancellation.reason_of(&token), cancellation.Reason.Cancelled)

	other: cancellation.Token
	cancellation.cancel(&other, .Content_Modified)
	cancellation.cancel(&other, .Cancelled)
	testing.expect_value(t, cancellation.reason_of(&other), cancellation.Reason.Content_Modified)
}
