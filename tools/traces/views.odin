package traces

import "core:fmt"
import "core:slice"

@(private)
show_frame :: proc(table: ^Table, hierarchy: ^Hierarchy, least: f64) {
	table.headers = slice.clone([]string{"zone", "total", "self", "ms", "self ms", "calls", "longest"})
	table.detail = "detail of the longest"
	for child in hierarchy.children {
		show_node(table, hierarchy, child, 0, least)
	}
}

@(private = "file")
show_node :: proc(table: ^Table, hierarchy: ^Hierarchy, node: ^Node, depth: int, least: f64) {
	total, own := part(node.total, hierarchy.duration), part(node.own, hierarchy.duration)
	switch {
	case is_count(node):
		add_row(table, depth, node.name, {"", "", "", "", fmt.tprint(node.calls), ""}, fmt.tprintf("= %d", node.count))
	case node.is_thread:
		add_row(table, depth, node.name, {percentage(total), percentage(own), milliseconds(node.total), milliseconds(node.own), "", ""})
	case:
		add_row(
			table,
			depth,
			node.name,
			{
				percentage(total),
				percentage(own),
				milliseconds(node.total),
				milliseconds(node.own),
				fmt.tprint(node.calls),
				milliseconds(node.longest),
			},
			node.longest_detail,
		)
	}
	small: i64
	small_count := 0
	for child in node.children {
		if !is_count(child) && part(child.total, hierarchy.duration) < least {
			small += child.total
			small_count += 1
			continue
		}
		show_node(table, hierarchy, child, depth + 1, least)
	}
	if small_count > 0 {
		add_row(table, depth + 1, smaller(small_count), {percentage(part(small, hierarchy.duration)), "", milliseconds(small), "", "", ""})
	}
}

@(private)
show_all_frames :: proc(table: ^Table, hierarchy: ^Hierarchy, least: f64) {
	table.headers = slice.clone([]string{"zone", "p50 ms", "p99 ms", "mean ms", "mean self", "calls"})
	table.detail = "detail of the longest"
	for child in hierarchy.children {
		show_node_of_all(table, hierarchy, child, 0, least)
	}
}

@(private = "file")
show_node_of_all :: proc(table: ^Table, hierarchy: ^Hierarchy, node: ^Node, depth: int, least: f64) {
	count := hierarchy.frame_count
	calls := "" if node.is_thread else fmt.tprintf("%.1f", f64(node.calls) / f64(count))
	if is_count(node) {
		add_row(table, depth, node.name, {"", "", "", "", calls}, fmt.tprintf("= %.1f per frame", f64(node.count) / f64(count)))
	} else {
		add_row(
			table,
			depth,
			node.name,
			{
				milliseconds(time_at(node, count, 50)),
				milliseconds(time_at(node, count, 99)),
				milliseconds(node.total / i64(count)),
				milliseconds(node.own / i64(count)),
				calls,
			},
			node.longest_detail,
		)
	}
	small: i64
	small_count := 0
	for child in node.children {
		if !is_count(child) && !is_large(child, hierarchy, least) {
			small += child.total
			small_count += 1
			continue
		}
		show_node_of_all(table, hierarchy, child, depth + 1, least)
	}
	if small_count > 0 {
		add_row(table, depth + 1, smaller(small_count), {"", "", milliseconds(small / i64(count)), "", ""})
	}
}

@(private)
compare_hierarchies :: proc(table: ^Table, mine, theirs: ^Hierarchy, least: f64, is_single: bool) {
	if is_single {
		table.headers = slice.clone([]string{"zone", "against", "ms", "change", "calls", "calls"})
		table.detail = "detail of the longest"
	} else {
		table.headers = slice.clone([]string{"zone", "p50 against", "p50 ms", "change", "p99 against", "p99 ms", "change"})
	}
	compare_children(table, mine, theirs, mine, theirs, 0, least, is_single)
}

@(private = "file")
compare_children :: proc(table: ^Table, mine, theirs: ^Hierarchy, ours, others: ^Node, depth: int, least: f64, is_single: bool) {
	Pair :: struct {
		mine, theirs: ^Node,
		size:         i64,
	}
	pairs := make([dynamic]Pair)
	if ours != nil {
		for child in ours.children {
			append(&pairs, Pair{child, find_child(others, child.name), child.total / i64(mine.frame_count)})
		}
	}
	if others != nil {
		for child in others.children {
			if find_child(ours, child.name) == nil {
				append(&pairs, Pair{nil, child, child.total / i64(theirs.frame_count)})
			}
		}
	}
	slice.stable_sort_by(pairs[:], proc(a, b: Pair) -> bool {
		return a.size > b.size
	})
	small_count := 0
	for pair in pairs {
		if !is_large(pair.mine, mine, least) && !is_large(pair.theirs, theirs, least) {
			small_count += 1
			continue
		}
		compare_nodes(table, mine, theirs, pair.mine, pair.theirs, depth, is_single)
		compare_children(table, mine, theirs, pair.mine, pair.theirs, depth + 1, least, is_single)
	}
	if small_count > 0 {
		add_row(table, depth, smaller(small_count), {})
	}
}

@(private = "file")
compare_nodes :: proc(table: ^Table, mine, theirs: ^Hierarchy, ours, others: ^Node, depth: int, is_single: bool) {
	either := ours if ours != nil else others
	if is_count(either) {
		add_row(table, depth, either.name, {}, fmt.tprintf("= %s -> %s", mean_count(others, theirs), mean_count(ours, mine)))
		return
	}
	middle, their_middle := time_at(ours, mine.frame_count, 50), time_at(others, theirs.frame_count, 50)
	if is_single {
		add_row(
			table,
			depth,
			either.name,
			{milliseconds(their_middle), milliseconds(middle), change(middle - their_middle), calls_of(others), calls_of(ours)},
			either.longest_detail,
		)
		return
	}
	slow, their_slow := time_at(ours, mine.frame_count, 99), time_at(others, theirs.frame_count, 99)
	add_row(
		table,
		depth,
		either.name,
		{
			milliseconds(their_middle),
			milliseconds(middle),
			change(middle - their_middle),
			milliseconds(their_slow),
			milliseconds(slow),
			change(slow - their_slow),
		},
	)
}

@(private = "file")
is_large :: proc(node: ^Node, hierarchy: ^Hierarchy, least: f64) -> bool {
	if node == nil {
		return false
	}
	if is_count(node) || part(node.total, hierarchy.duration) >= least {
		return true
	}
	return part(time_at(node, hierarchy.frame_count, 99) * i64(hierarchy.frame_count), hierarchy.duration) >= least
}

@(private = "file")
part :: proc(time, whole: i64) -> f64 {
	return 100 * f64(time) / f64(whole) if whole > 0 else 0
}

@(private = "file")
percentage :: proc(value: f64) -> string {
	return fmt.tprintf("%.1f%%", value)
}

@(private = "file")
change :: proc(nanoseconds: i64) -> string {
	return fmt.tprintf("%s%s", "+" if nanoseconds > 0 else "", milliseconds(nanoseconds))
}

@(private = "file")
calls_of :: proc(node: ^Node) -> string {
	return fmt.tprint(node.calls if node != nil else 0) if node == nil || !node.is_thread else ""
}

@(private = "file")
mean_count :: proc(node: ^Node, hierarchy: ^Hierarchy) -> string {
	mean := f64(node.count) / f64(hierarchy.frame_count) if node != nil else 0
	return fmt.tprintf("%.1f", mean)
}

@(private = "file")
smaller :: proc(count: int) -> string {
	return fmt.tprintf("%d smaller zone%s", count, "s" if count > 1 else "")
}
