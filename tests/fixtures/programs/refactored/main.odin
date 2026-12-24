package main

import "core:fmt"
import "core:strings"

LIMIT :: 4 * 4
SCALE: u8 : 3

Color :: enum {
	Red,
	Green,
	Blue,
}

Point :: struct {
	x, y: int,
}

Shape :: union {
	Point,
	int,
}

Table :: struct {
	names:  [dynamic]string,
	counts: [3]int,
	origin: Point,
	next:   ^Table,
}

counter: int
history: [dynamic]int

next :: proc() -> int {
	counter += 1
	append(&history, counter)
	return counter
}

add :: proc(a, b: int) -> int {
	return a * 10 + b
}

level :: proc(value: u8, color: Color = .Blue) -> u8 {
	return value * 2 + u8(color)
}

area :: proc(point: Point) -> int {
	return point.x * point.y
}

pair :: proc() -> (int, bool) {
	return next(), true
}

describe :: proc(shape: Shape) -> string {
	switch value in shape {
	case Point:
		return "point"
	case int:
		return "number"
	}
	return "nothing"
}

checked :: proc(value: Maybe(int)) -> (result: int, ok: bool) {
	found := value.? or_return
	doubled := found * 2
	return doubled + counter, true
}

conditions :: proc(a, b: int) {
	total := 0
	if a + b > 3 {
		total += a * b
	} else if a - b > 0 {
		total += a - b
	} else {
		total -= 1
	}
	if a > 0 do total += a * b
	for i := 0; i < a + b; i += 1 {
		total += i * (a + b)
	}
	for i in 0 ..< min(a, 3) {
		total += i + LIMIT
	}
	for i := a * 2; i > a; i -= 1 {
		defer total += i * 2
		total += 1
	}
	switch a + b {
	case 1 + 2:
		total += next() * 2
	case:
		total += next() + next()
	}
	ok := a > 0 && b * 2 > a
	other := a > b ? a - b : b - a
	fmt.println(total, ok, other, counter)
}

values :: proc() {
	point := Point{3, 4}
	size := area(point) + point.x * point.y
	items := []int{point.x, point.y, size}
	items[0] = size * 2
	color := Color.Green
	byte_value := level(200, color)
	untouched := level(1, .Red)
	shape: Shape = point
	number: Shape = size + 1
	text := strings.concatenate({"a", "b"})
	defer delete(text)
	length := len(text) + len(items)
	fmt.println(point, size, items, byte_value, untouched, describe(shape), describe(number), text, length, SCALE * 2)
}

tables :: proc() {
	table := Table{origin = {1, 2}}
	defer delete(table.names)
	append(&table.names, "one", "two")
	table.counts[len(table.names) - 1] = table.origin.x + table.origin.y
	pointer := &table
	pointer.next = pointer
	pointer.next.origin.x += 5
	before := pointer.origin.x
	pointer.origin.x += 1
	after := pointer.origin.x
	copied := table.counts
	copied[0] = 100
	for &count in table.counts {
		count += before + after
	}
	for count, i in copied {
		fmt.println(i, count + copied[0])
	}
	fmt.println(table.names[:], table.counts, before, after, table.origin)
}

orders :: proc() {
	first := add(next(), next())
	second := add(counter, next())
	third := add(next(), counter)
	value, found := pair()
	if count := len(history); count > 2 && history[count - 1] > 0 {
		fmt.println(history[count - 1] * 2)
	}
	chosen := value if found else first
	result, _ := checked(chosen)
	other, ok := checked(nil)
	fmt.println(first, second, third, value, result, other, ok, history[:])
}

main :: proc() {
	conditions(1, 2)
	conditions(3, 1)
	conditions(0, 0)
	values()
	tables()
	orders()
}
