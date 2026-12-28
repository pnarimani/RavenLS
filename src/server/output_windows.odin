package server

import "core:os"

@(private)
write_to_standard_output :: proc(header, body: string) -> bool {
	_, header_error := os.write_string(os.stdout, header)
	_, body_error := os.write_string(os.stdout, body)
	return header_error == nil && body_error == nil
}
