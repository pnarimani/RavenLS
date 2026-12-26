#+private
package testkit

import "core:os"
import "core:sys/windows"

keep_private_end :: proc(file: ^os.File) {
	_ = windows.SetHandleInformation(transmute(windows.HANDLE)os.fd(file), windows.HANDLE_FLAG_INHERIT, 0)
}
