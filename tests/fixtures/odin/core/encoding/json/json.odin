package json

Value :: union {
	i64,
	string,
}

@(private)
is_space :: proc(character: byte) -> bool {
	return character == ' '
}
