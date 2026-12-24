package semantics

import "core:fmt"
import "core:math/rand"
import "core:strings"

@(private = "file")
Writer :: struct {
	b:       strings.Builder,
	depth:   int,
	ids:     int,
	result:  int,
}

@(private = "file")
Scope :: struct {
	indent:    int,
	locals:    [dynamic]string,
	constants: [dynamic]string,
	declared:  [dynamic]string,
	loops:     [dynamic]string,
	is_switch: bool,
}

@(private = "file")
NAMES := []string{"a", "b", "c"}

@(private = "file")
CONSTANTS := []string{"K", "L"}

random_program :: proc(seed: u64, procedures: int) -> string {
	rand.reset(seed)
	w: Writer
	w.b = strings.builder_make()
	strings.write_string(&w.b, `package main

import "core:fmt"
import "core:math"

a, b, c := 100, 200, 300
K :: 7
L :: 9
locked: int

lock :: proc() -> bool {
	locked += 1
	fmt.println("lock", locked)
	return locked < 3
}

unlock :: proc() {
	locked -= 1
	fmt.println("unlock", locked)
}

@(deferred_none = unlock)
guard :: proc() -> bool {
	return lock()
}
`)
	for i in 0 ..< procedures {
		write_procedure(&w, i)
	}
	strings.write_string(&w.b, "\nmain :: proc() {\n\tfor n in 0 ..< 5 {\n\t\tfor f in ([]f32{0, 2, math.nan_f32()}) {\n")
	for i in 0 ..< procedures {
		fmt.sbprintf(&w.b, "\t\t\tfmt.println(%d, n, f)\n", i)
		if i % 3 == 0 {
			fmt.sbprintf(&w.b, "\t\t\trun_%d(n, f)\n", i)
		} else {
			fmt.sbprintf(&w.b, "\t\t\tfmt.println(run_%d(n, f))\n", i)
		}
	}
	strings.write_string(&w.b, "\t\t}\n\t}\n}\n")
	return strings.to_string(w.b)
}

@(private = "file")
write_procedure :: proc(w: ^Writer, index: int) {
	w.depth = 0
	w.result = index % 3
	results := [3]string{"", " -> int", " -> (r: int)"}
	fmt.sbprintf(&w.b, "\nrun_%d :: proc(n: int, f: f32)%s {{\n\tn := n\n", index, results[w.result])
	scope := Scope {
		indent = 1,
	}
	append(&scope.declared, "n", "f", "r")
	write_statements(w, &scope, 2 + rand.int_max(4))
	switch w.result {
	case 1:
		fmt.sbprintf(&w.b, "\treturn %s\n", value(w, &scope))
	case 2:
		strings.write_string(&w.b, "\treturn\n")
	}
	strings.write_string(&w.b, "}\n")
}

@(private = "file")
line :: proc(w: ^Writer, scope: ^Scope, format: string, arguments: ..any) {
	for _ in 0 ..< scope.indent {
		strings.write_byte(&w.b, '\t')
	}
	fmt.sbprintf(&w.b, format, ..arguments)
	strings.write_byte(&w.b, '\n')
}

@(private = "file")
value :: proc(w: ^Writer, scope: ^Scope) -> string {
	choices := make([dynamic]string)
	append(&choices, "n", "a", "b", "c", "K", "L", "1", "2", "context.user_index")
	if w.result == 2 {
		append(&choices, "r")
	}
	return rand.choice(choices[:])
}

@(private = "file")
condition :: proc(w: ^Writer, scope: ^Scope, depth := 0) -> string {
	switch rand.int_max(10 if depth < 2 else 6) {
	case 0:
		return fmt.aprintf("n %s %d", rand.choice([]string{"<", "<=", ">", ">=", "==", "!="}), rand.int_max(4))
	case 1:
		return fmt.aprintf("f %s 1.5", rand.choice([]string{"<", "<=", ">", ">=", "==", "!="}))
	case 2:
		return fmt.aprintf("%s > %s", value(w, scope), value(w, scope))
	case 3:
		return fmt.aprintf("(n %s {{1, 3}})", rand.choice([]string{"in bit_set[0..<8]", "not_in bit_set[0..<8]"}))
	case 4:
		return fmt.aprintf("%s %% 2 == 0", value(w, scope))
	case 5:
		return "n > 1"
	case 6:
		return fmt.aprintf("!(%s)", condition(w, scope, depth + 1))
	case 7:
		return fmt.aprintf("%s && %s", condition(w, scope, depth + 1), condition(w, scope, depth + 1))
	case 8:
		return fmt.aprintf("%s || %s", condition(w, scope, depth + 1), condition(w, scope, depth + 1))
	}
	return fmt.aprintf("(%s || %s)", condition(w, scope, depth + 1), condition(w, scope, depth + 1))
}

@(private = "file")
inner_of :: proc(scope: ^Scope, is_switch := false) -> (inner: Scope) {
	inner.indent = scope.indent + 1
	for name in scope.loops {
		append(&inner.loops, name)
	}
	inner.is_switch = scope.is_switch || is_switch
	return
}

@(private = "file")
write_block :: proc(w: ^Writer, scope: ^Scope, is_switch := false) {
	inner := inner_of(scope, is_switch)
	w.depth += 1
	write_statements(w, &inner, 1 + rand.int_max(3))
	w.depth -= 1
}

@(private = "file")
write_jump :: proc(w: ^Writer, scope: ^Scope) -> bool {
	jumps := make([dynamic]string)
	switch w.result {
	case 0:
		append(&jumps, "return")
	case 1:
		append(&jumps, fmt.aprintf("return %s", value(w, scope)), "return 4")
	case 2:
		append(&jumps, "return", fmt.aprintf("return %s", value(w, scope)))
	}
	if len(scope.loops) > 0 {
		append(&jumps, "continue", "continue", "break")
		if label := rand.choice(scope.loops[:]); label != "" {
			append(&jumps, fmt.aprintf("continue %s", label), fmt.aprintf("break %s", label))
		}
	} else if scope.is_switch {
		append(&jumps, "break")
	}
	line(w, scope, "%s", rand.choice(jumps[:]))
	return true
}

@(private = "file")
declare :: proc(scope: ^Scope, name: string) -> bool {
	for declared in scope.declared {
		if declared == name {
			return false
		}
	}
	append(&scope.declared, name)
	return true
}

@(private = "file")
write_if :: proc(w: ^Writer, scope: ^Scope) {
	switch rand.int_max(9) {
	case 0:
		line(w, scope, "if %s {{", condition(w, scope))
		write_block(w, scope)
		line(w, scope, "}} else {{")
		write_block(w, scope)
		line(w, scope, "}}")
	case 1:
		line(w, scope, "if %s {{", condition(w, scope))
		write_block(w, scope)
		line(w, scope, "}} else if %s {{", condition(w, scope))
		write_block(w, scope)
		if rand.int_max(2) == 0 {
			line(w, scope, "}} else {{")
			write_block(w, scope)
		}
		line(w, scope, "}}")
	case 2:
		name := rand.choice(NAMES)
		line(w, scope, "if %s := n + %d; %s > %d {{", name, rand.int_max(3), name, rand.int_max(4))
		write_block(w, scope)
		line(w, scope, "}}")
	case 3:
		line(w, scope, "if %s {{", condition(w, scope))
		inner := inner_of(scope)
		if rand.int_max(2) == 0 {
			line(w, &inner, "fmt.println(\"guard %d\", n)", w.ids)
			w.ids += 1
		}
		write_jump(w, &inner)
		line(w, scope, "}}")
	case 4:
		line(w, scope, "if guard() {{")
		write_block(w, scope)
		line(w, scope, "}}")
	case 5:
		line(w, scope, "if %s do fmt.println(\"do %d\", n)", condition(w, scope), w.ids)
		w.ids += 1
	case:
		line(w, scope, "if %s {{", condition(w, scope))
		write_block(w, scope)
		line(w, scope, "}}")
	}
}

@(private = "file")
write_statements :: proc(w: ^Writer, scope: ^Scope, count: int) {
	for i in 0 ..< count {
		id := w.ids
		w.ids += 1
		is_last := i == count - 1
		if is_last && rand.int_max(3) == 0 && (w.depth > 0) {
			write_jump(w, scope)
			return
		}
		if w.depth > 3 {
			line(w, scope, "fmt.println(%d, n, %s)", id, value(w, scope))
			continue
		}
		switch rand.int_max(14) {
		case 0:
			line(w, scope, "fmt.println(%d, n, %s, %s)", id, value(w, scope), value(w, scope))
		case 1:
			name := rand.choice(NAMES)
			if declare(scope, name) {
				line(w, scope, "%s := %d", name, id)
				line(w, scope, "fmt.println(%s)", name)
			} else {
				line(w, scope, "n += 1")
			}
		case 2:
			name := rand.choice(CONSTANTS)
			if rand.int_max(3) == 0 && declare(scope, name) {
				line(w, scope, "%s :: %d", name, id)
				line(w, scope, "fmt.println(%s)", name)
			} else {
				line(w, scope, "fmt.println(%d, %s)", id, name)
			}
		case 3:
			line(w, scope, "defer fmt.println(\"defer %d\", n, %s)", id, value(w, scope))
		case 4:
			if w.result == 2 {
				line(w, scope, "defer r += 1")
			} else {
				line(w, scope, "defer n += 2")
			}
		case 5:
			label := fmt.aprintf("L%d", id) if rand.int_max(2) == 0 else ""
			prefix := fmt.aprintf("%s: ", label) if label != "" else ""
			line(w, scope, "%sfor i%d in 0 ..< 2 {{", prefix, id)
			inner := inner_of(scope)
			append(&inner.loops, label)
			w.depth += 1
			write_statements(w, &inner, 1 + rand.int_max(3))
			w.depth -= 1
			line(w, scope, "}}")
		case 6:
			line(w, scope, "switch n %% 3 {{")
			for clause in ([]string{"case 0:", "case 1:", "case:"}) {
				line(w, scope, "%s", clause)
				write_block(w, scope, true)
			}
			line(w, scope, "}}")
		case 7:
			line(w, scope, "{{")
			write_block(w, scope)
			line(w, scope, "}}")
		case 8:
			line(w, scope, "when ODIN_OS != .Windows {{")
			inner := inner_of(scope)
			line(w, &inner, "fmt.println(%d)", id)
			if rand.int_max(2) == 0 {
				line(w, scope, "}} else {{")
				line(w, &inner, "fmt.println(\"other %d\")", id)
			}
			line(w, scope, "}}")
		case 9:
			line(w, scope, "n += %d // %d", rand.int_max(2), id)
		case 10:
			line(w, scope, "context.user_index = %d", id)
		case 11:
			line(w, scope, "guard()")
		case:
			write_if(w, scope)
		}
	}
}
