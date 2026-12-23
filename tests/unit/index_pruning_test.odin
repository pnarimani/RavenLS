package unit_tests

import "../../src/index"
import "core:fmt"
import "core:math/rand"
import "core:strings"
import "core:testing"

@(test)
a_limit_returns_the_first_of_all_results :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := strings.builder_make()
	strings.write_string(&code, "package main\n\n")
	first_letters := []byte{'a', 'b', 'A', 'B'}
	letters := []byte{'a', 'b', 'c', 'A', 'B', 'C', '_'}
	for i in 0 ..< 2_000 {
		strings.write_byte(&code, rand.choice(first_letters))
		for _ in 0 ..< rand.int_max(10) {
			strings.write_byte(&code, rand.choice(letters))
		}
		fmt.sbprintf(&code, "%d :: 1\n", i)
	}
	indexed := start_index(t, strings.to_string(code))
	defer stop_index(indexed)
	cut := 0
	for pattern in ([]string{"a", "b", "ab", "abc", "Bc", "a_b", "ab1", "cab2", "aa", "aaa", "AaA", "bcb", "abab", "aBcA", "cc", "a_a"}) {
		all := index.search(indexed.snapshot, {text = pattern})
		for limit in ([]int{20, 200, 600}) {
			first := index.search(indexed.snapshot, {text = pattern, limit = limit})
			testing.expect_value(t, len(first), min(limit, len(all)))
			cut += 1 if limit == 20 && len(all) > len(first) else 0
			for found, i in first {
				testing.expectf(t, found.name == all[i].name, "%s: number %d is %s instead of %s", pattern, i, found.name, all[i].name)
			}
		}
	}
	testing.expectf(t, cut >= 13, "the limit mattered for only %d patterns", cut)
}
