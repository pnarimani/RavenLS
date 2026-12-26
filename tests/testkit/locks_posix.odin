#+build !windows
package testkit

import "core:os"

Unreadable_File :: struct {
	path: string,
}

make_writable :: proc(path: string) -> os.Error {
	return os.chmod(path, {.Read_User, .Write_User})
}

make_unreadable :: proc(path: string) -> (lock: Unreadable_File, err: os.Error) {
	return {path = path}, os.chmod(path, {})
}

make_readable :: proc(lock: Unreadable_File) -> os.Error {
	return os.chmod(lock.path, os.Permissions_Read_Write_All)
}
