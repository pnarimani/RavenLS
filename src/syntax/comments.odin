package syntax

is_in_comment :: proc(file: ^File, offset: int) -> bool {
	groups := tree(file).comments[:]
	low, high := 0, len(groups)
	for low < high {
		middle := (low + high) / 2
		if groups[middle].pos.offset <= offset {
			low = middle + 1
		} else {
			high = middle
		}
	}
	if low == 0 {
		return false
	}
	for comment in groups[low - 1].list {
		if comment.pos.offset <= offset && offset <= comment.pos.offset + len(comment.text) {
			return true
		}
	}
	return false
}
