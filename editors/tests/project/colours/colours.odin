#+build !js
/* a block /* a nested one */ still a comment */
package colours

import "core:fmt"
import strings "core:strings"

@(private = "file")
Direction :: enum u8 {
	North,
	South,
}

turn :: #force_inline proc($T: typeid, facing: Direction) -> (result: bool, ok: bool) {
	for i in 0 ..< 0xFF_00 {
		speed: f32 = 1.5e-3
		step(i, speed) or_return
	}
	buffer: [4]u8 = ---
	fmt.println("line\n", `raw \n`, '\t', buffer)
	context.user_index = 1
	return true, true
}

step :: proc(count: int, speed: f32) -> bool {
	return f32(count) > speed && strings.has_prefix("a", "b")
}

trace :: proc(arguments: ..any) {
	quoted := """
first "inner" \x41
last quoted line
"""
	raw := ```
a ` tick
last raw line
```
	numbers := []int{1}
	fmt.println(..transmute([]any)arguments)
	fmt.println(quoted, raw, numbers)
}
