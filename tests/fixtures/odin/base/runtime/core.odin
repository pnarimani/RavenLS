package runtime

Allocator :: struct {
	procedure: rawptr,
	data:      rawptr,
}

Context :: struct {
	allocator:      Allocator,
	temp_allocator: Allocator,
}
