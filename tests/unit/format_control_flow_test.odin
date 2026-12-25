package unit_tests

import "../../src/format"
import "core:testing"

@(test)
formatting_separates_control_flow_from_the_next_statement :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game

 main :: proc() {
 	if ready {
 		start()
 	} else if late {
 		wait()
 	} else {
 		stop()
 	}
+
 	for item in items {
 		use(item)
 	}
+
 	switch kind {
 	case .A:
 		if ready {
 			start()
 		}
+
 		stop()
 	case .B:
 		for {}
 	case:
 	}
+
 	when ODIN_DEBUG {
 		check()
 	}
+
 	defer close()
+
 	outer: for {
 		break outer
 	}
+
 	#partial switch kind {
 	}
+
 	#reverse for item in items {}
+
 	if ready do start()
+
 	defer {
 		stop()
 	}
+
 	done()
 }
=== ravenls.json
 {"format": {"blank_lines_after_control_flow": 1}}
`)
}

@(test)
formatting_keeps_together_what_does_not_leave_a_block :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
=== main.odin
package game

main :: proc() {
	defer close(a)
	// and then
	defer close(b)

	{
		scoped()
	}
	x := 1 if ready else 2
	return_early()
	if ready {
		return
	}
}

other :: proc() -> int {
	for {
		break
	}

	return 1 if ready else 2
}
=== ravenls.json
{"format": {"blank_lines_after_control_flow": 1}}
`)
}

@(test)
the_blank_line_goes_before_a_comment_and_stays_behind_one_on_the_same_line :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game

 main :: proc() {
 	if ready {
 		start()
 	} // started
+
 	// stop again
 	stop()
 	for {}
 	/* last */
 }

 other :: proc() {
 	for {}
 	// apart already

 	stop()
 }
=== ravenls.json
 {"format": {"blank_lines_after_control_flow": 1}}
`)
}

@(test)
blank_lines_after_control_flow_are_a_minimum_under_the_limit :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game

 main :: proc() {
 	for {}
+
+
 	a()
 	for {}


-
 	b()
 }
=== ravenls.json
 {"format": {"blank_lines_after_control_flow": 2}}
`)
	expect_no_formatting(t, `
=== main.odin
package game
main :: proc() {
	for {}
	a()
}
=== ravenls.json
{"format": {"blank_lines_after_control_flow": 1, "max_blank_lines": 0}}
`)
}

@(test)
blank_lines_after_control_flow_are_off_unless_set :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

main :: proc() {
	defer close()
	for {}
	a()
}
`)
}

@(test)
broken_and_turned_off_code_gets_no_blank_lines :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game

 broken :: proc() {
 	for {}
 	a( (
 }

 main :: proc() {
 	for {}
+
 	a()
 }

 // ravenls: format off
 off :: proc() {
 	for {}
 	a()
 }
 // ravenls: format on
=== ravenls.json
 {"format": {"blank_lines_after_control_flow": 1}}
`)
}

@(test)
typing_adds_no_blank_lines :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nmain :: proc() {\n\tfor {}\n\ta( ) ;\n}\n"
	style := format.DEFAULT_STYLE
	style.blank_lines_after_control_flow = 1
	offset := len("package game\n\nmain :: proc() {\n\tfor {}\n\ta( ) ;")
	typed := format.apply(code, format.edits_after_typing(code, ';', offset, style))
	testing.expect_value(t, typed, "package game\n\nmain :: proc() {\n\tfor {}\n\ta();\n}\n")
}
