package ravenls

import "core:fmt"
import "core:os"
import "features"
import "server"
import "services"

main :: proc() {
	if len(os.args) > 1 && os.args[1] == "--version" {
		fmt.println("ravenls", server.VERSION)
		return
	}
	os.exit(server.run_stdio(features.ALL, services.ALL))
}
