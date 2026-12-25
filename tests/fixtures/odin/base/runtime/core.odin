package runtime

Allocator :: struct {
	procedure: rawptr,
	data:      rawptr,
}

Context :: struct {
	allocator:      Allocator,
	temp_allocator: Allocator,
}

@(builtin)
ODIN_PLATFORM_SUBTARGET_IOS :: ODIN_PLATFORM_SUBTARGET == .iPhone || ODIN_PLATFORM_SUBTARGET == .iPhoneSimulator
