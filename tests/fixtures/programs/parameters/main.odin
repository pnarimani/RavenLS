#+feature using-stmt
package main

import "core:fmt"
import "core:strings"

LIMIT :: 10
OFFSET: int = 3

Box :: struct {
	width, height: int,
	name:          string,
}

Shape :: struct {
	area: proc(box: Box) -> int,
}

counter: int

next :: proc() -> int {
	counter += 1
	fmt.println("next", counter)
	return counter
}

pair :: proc() -> (int, int) {
	return next(), next()
}

damage :: proc(base: int, unused_bonus: int) -> int {
	return base * 2
}

area :: proc(box: Box, scale: int, spare: string = "none") -> int {
	fmt.println("area", box.width * box.height, box.name)
	return box.width * box.height * scale + len(box.name)
}

sum :: proc(start: int, unused: int, values: ..int) -> int {
	total := start
	for value in values {
		total += value + LIMIT
	}
	return total
}

describe :: proc(a: int, b: f32 = 2, c := "c") {
	fmt.println(a * 3, b / 2, strings.to_upper(c, context.temp_allocator), OFFSET + 1)
}

where_from :: proc(a: int, ignored: int, loc := #caller_location) {
	fmt.println("from", a + 1, loc.procedure)
}

first_of :: proc(items: []$T, fallback: T, extra: int) -> T {
	if len(items) == 0 {
		return fallback
	}
	return items[len(items) - 1]
}

by_pointer :: proc(#by_ptr box: Box, depth: int) -> int {
	return box.width + box.height * 2
}

open_box :: proc(using box: ^Box, times: int) -> int {
	return width * times + height
}

named :: proc(a, b, c: int) -> (result: int) {
	result = a * 100 + c * 1 + b * 10
	return
}

int_member :: proc(x: int, unused: int) -> string {
	return fmt.tprint("int", x * 7)
}

float_member :: proc(x: f32) -> string {
	return fmt.tprint("float", x * 7)
}

either :: proc{int_member, float_member}

other_name :: damage

field_area :: proc(box: Box) -> int {
	return box.width - box.height
}

recurse :: proc(n: int, keep: int) -> int {
	if n <= 0 {
		return 0
	}
	return n + recurse(n - 1, keep)
}

main :: proc() {
	fmt.println(damage(10, 2), damage(base = next(), unused_bonus = 4))
	fmt.println(damage(unused_bonus = next(), base = next()))
	x := damage(3, next())
	fmt.println(x, other_name(4, 5))
	box := Box{2, 3, "crate"}
	fmt.println(area(box, 1), area(box, 2, "x"), area(scale = 3, box = box), area(Box{4, 5, "b"}, next()))
	fmt.println(sum(1, 2), sum(1, 2, 3, 4), sum(1, 2, ..[]int{5, 6}))
	fmt.println(sum(values = []int{7}, start = 2, unused = next()))
	describe(1)
	describe(2, 4)
	describe(c = "named", a = next())
	describe(3, c = "mixed")
	where_from(1, 2)
	where_from(next(), 3)
	fmt.println(first_of([]string{"a", "b"}, "z", 1), first_of([]int{}, 9, next()))
	fmt.println(by_pointer(box, 2), open_box(&box, 4))
	fmt.println(named(1, 2, 3), named(c = next(), a = next(), b = next()))
	fmt.println(named(next(), pair()))
	fmt.println(either(1, 2), either(2.5))
	shape := Shape{field_area}
	fmt.println(shape.area(box), recurse(4, OFFSET * 2))
	{
		defer fmt.println("deferred", damage(5, 6), OFFSET + 2)
		OFFSET = 4
	}
	for i in 0 ..< 3 {
		fmt.println(damage(i, i + 1), area(box, i + 1))
	}
}
