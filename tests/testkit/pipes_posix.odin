#+build !windows
#+private
package testkit

import "core:os"

keep_private_end :: proc(file: ^os.File) {}
