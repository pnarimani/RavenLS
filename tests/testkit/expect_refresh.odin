package testkit

import "core:time"

REFRESH_METHODS :: []string{"workspace/inlayHint/refresh", "workspace/semanticTokens/refresh"}

expect_refresh :: proc(client: ^Client, loc := #caller_location) {
	for method in REFRESH_METHODS {
		if _, asked := wait_for_call(client, .Request, method); !asked {
			report(client.t, loc, "the server never sent %s", method)
		}
	}
	expect_no_refresh(client, loc)
}

expect_no_refresh :: proc(client: ^Client, loc := #caller_location) {
	for method in REFRESH_METHODS {
		if _, asked := wait_for_call(client, .Request, method, 1500 * time.Millisecond); asked {
			report(client.t, loc, "the server sent %s", method)
		}
	}
}
