package syntax

Holds :: struct {
	files: [dynamic]^File,
}

adopt :: proc(holds: ^Holds, file: ^File) -> ^File {
	append(&holds.files, file)
	return file
}

keep :: proc(holds: ^Holds, file: ^File) -> ^File {
	return adopt(holds, retain(file))
}

drop_holds :: proc(holds: ^Holds) {
	for file in holds.files {
		release(file)
	}
	clear(&holds.files)
}
