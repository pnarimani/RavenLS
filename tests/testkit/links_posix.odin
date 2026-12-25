#+build !windows
package testkit

import "core:os"

create_link :: proc(target, link: string) -> os.Error {
	return os.symlink(target, link)
}
