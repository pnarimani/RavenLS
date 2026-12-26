package bench

import "../tests/testkit"
import "base:runtime"
import "core:testing"

@(test)
choosing_what_to_type_leaves_temporary_folders_unpredictable :: proc(t: ^testing.T) {
	context.random_generator = runtime.default_random_generator()
	context.allocator = context.temp_allocator
	first := folder_after_choosing_what_to_type()
	second := folder_after_choosing_what_to_type()
	testing.expect(t, first != second, first)
}

@(private = "file")
folder_after_choosing_what_to_type :: proc() -> string {
	_ = mixed_methods()
	directory := testkit.create_directory(nil)
	testkit.remove_directory(directory)
	return directory
}
