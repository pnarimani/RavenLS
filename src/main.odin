package odinls

import "core:fmt"
import "core:os"
import "features"
import "server"

main :: proc() {
	if len(os.args) > 1 && os.args[1] == "--version" {
		fmt.println("odinls", server.VERSION)
		return
	}
	os.exit(server.run_stdio(features.ALL))
}
