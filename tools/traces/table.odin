package traces

import "core:fmt"
import "core:strings"
import "core:unicode/utf8"

@(private)
Row :: struct {
	depth:  int,
	name:   string,
	cells:  []string,
	detail: string,
}

@(private)
Table :: struct {
	headers: []string,
	detail:  string,
	rows:    [dynamic]Row,
}

@(private)
add_row :: proc(table: ^Table, depth: int, name: string, cells: []string, detail := "") {
	kept := make([]string, len(cells))
	copy(kept, cells)
	append(&table.rows, Row{depth, name, kept, detail})
}

@(private)
write_table :: proc(builder: ^strings.Builder, table: Table) {
	widths := make([]int, len(table.headers))
	for header, i in table.headers {
		widths[i] = utf8.rune_count_in_string(header)
	}
	for row in table.rows {
		widths[0] = max(widths[0], 2 * row.depth + utf8.rune_count_in_string(row.name))
		for cell, i in row.cells {
			widths[i + 1] = max(widths[i + 1], utf8.rune_count_in_string(cell))
		}
	}
	write_row(builder, {name = table.headers[0], cells = table.headers[1:], detail = table.detail}, widths)
	for row in table.rows {
		write_row(builder, row, widths)
	}
}

@(private = "file")
write_row :: proc(builder: ^strings.Builder, row: Row, widths: []int) {
	line := strings.builder_make()
	write_spaces(&line, 2 * row.depth)
	strings.write_string(&line, row.name)
	write_spaces(&line, widths[0] - 2 * row.depth - utf8.rune_count_in_string(row.name))
	for cell, i in row.cells {
		write_spaces(&line, 2 + widths[i + 1] - utf8.rune_count_in_string(cell))
		strings.write_string(&line, cell)
	}
	if row.detail != "" {
		fmt.sbprintf(&line, "  %s", row.detail)
	}
	strings.write_string(builder, strings.trim_right_space(strings.to_string(line)))
	strings.write_string(builder, "\n")
}

@(private = "file")
write_spaces :: proc(builder: ^strings.Builder, count: int) {
	for _ in 0 ..< count {
		strings.write_byte(builder, ' ')
	}
}

@(private)
milliseconds :: proc(nanoseconds: i64) -> string {
	return fmt.tprintf("%.3f", f64(nanoseconds) / 1e6)
}
