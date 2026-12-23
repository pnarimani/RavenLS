package server

import "../threads"
import "core:io"

Input :: struct {
	reader: io.Reader,
	data:   rawptr,
	wake:   proc(data: rawptr, reading: ^threads.Thread),
}
