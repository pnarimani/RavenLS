# Odin language server, written in Odin

**Goal:** one fast `odinls` binary that speaks LSP over stdio and works on your code, `base`, `core`, `vendor`, `shared` and custom collections.

## Design (measured on this M1 Pro, Odin dev-2026-12)
- **Parser:** reuse `core:odin/parser`. It parses all 60 MB of base, core and vendor in 0.65 s on one thread, and it recovered well on 4 of 5 half-typed samples.
- **Memory:** keeping every library AST would cost 1.7 GB. Keep ASTs only for open files and the packages they import, and a compact symbol index for the rest.
- **Startup:** build that index in parallel in the background, with no disk cache. Library files are re-read only when they change.
- **Semantics:** our own lazy type resolver, because completion must work on broken code. It covers `using` in all its forms, `when`, build tags, generics, proc groups, implicit selectors and `or_else`/`or_return`.
- **Grammar gaps:** if the core parser misses something in the official grammar, we keep our own fixed copy of it.
- **Diagnostics:** run `odin check -json-errors -overlay` in the background, so unsaved edits count. It takes about 60 ms for most packages.
- **Threads:** one reader, one state owner and a worker pool on read-only snapshots. Stale requests are cancelled.
- **Config:** `odinls.json` holds collections, target, defines and check flags. The Odin root is found automatically.

## Milestones
1. **Foundation:** one agent sets up the layout, shared types, JSON-RPC, document sync, benchmarks, and a test harness that reads the markers and diffs shown under Test style.
2. **Core engine, in parallel:** symbol index and collections; type resolver; compiler diagnostics.
3. **Main features, in parallel:** completion with auto import; go to definition and type definition; hover and signature help; find usages and rename; document and workspace symbols.
   - All of them see through `using` on struct fields, parameters, declarations, struct values, enums and packages.
   - The statement and parameter forms need `#+feature using-stmt`, so a quick fix adds it. Another rewrites `using` to explicit names. Name collisions are reported.
   - **Overload resolution:** a call to a proc group resolves to the member that matches its arguments, including named and default arguments, untyped constants, generics and `where` clauses.
   - Definition, hover, result types and usages all use that member. Signature help lists every overload with the best match selected, also while arguments are still being typed.
   - If no member fits, or several fit equally well, we show the candidates instead of guessing.
4. **Refactorings, in parallel:** they come right after milestone 3 because they build on find usages.
   - **Invert if:** negates the condition and swaps the branches, or turns a wrapping `if` into an early exit.
     - The exit is `return` in a procedure and `continue` in any kind of `for` loop, including nested and labelled loops and a `switch` inside a loop.
     - It also works the other way, turning an early `return` or `continue` back into a wrapping `if`.
     - If code after the `if` would be skipped, it only swaps the branches.
     - It never leaves an empty first branch. If swapping would do that, it is not offered.
   - **Extract and inline procedure:** extracting works out parameters, results and `^` pointers. Inlining works for one call or all of them.
   - **Extract and inline variable:** extracting can replace every equal expression in the scope.
   - **Extract parameter:** turns an expression in the body into a parameter and passes it at every call.
   - **Delete parameter:** removes it from the procedure and from every call, including named arguments.
   - **Safety:** if a refactoring could change behaviour, it is refused with the reason. Examples are inlining a variable that is reassigned, dropping an argument that has side effects, or extracting code with a `defer`.
5. **Fake methods:** `x.` also offers procedures whose first parameter accepts `x`. Accepting one writes `pkg.proc(x, ...)`, adds `&` or `^` if needed, and adds the import.
6. **Every language feature:** a checklist in `docs/language-coverage.md`, built from the official grammar, attributes, directives and overview pages. Each entry names its editor support and its tests, or says why nothing applies.
   - **Completion:** attributes and their values, directives where they are valid, file tags, calling conventions, enum and `bit_set` values, struct fields and named arguments.
   - **Paths:** completion and links for `import`, `foreign import`, `#load`, `#load_directory` and `#exists`.
   - **Hover:** constant values, `#config` values, struct size, align and offsets, `bit_field` widths, and the types that generics resolve to.
   - **Navigation:** labels, `deferred_*` targets, proc group members, `->` calls, `objc_name` methods, and inline `asm` operands.
   - **Hints and fixes:** inactive `when` branches greyed out, missing switch cases, `or_return` rewrites, and removing unneeded casts.
7. **Extras, in parallel:** semantic tokens, inlay hints, call hierarchy, folding, selection ranges, document links, and code actions (add or remove imports, fill struct fields, fill switch cases).
8. **Formatter:** our own, since core no longer ships one. Whole file, selection and on-type, with style options in `odinls.json`.
   Tests format all of base, core and vendor: tokens and comments must survive, and a second run must change nothing.
9. **Finish:** Neovim setup, small VS Code extension, small plugin for JetBrains IDEs (Rider, IntelliJ IDEA and others with JetBrains' own LSP support), README, and a check that Linux and Windows targets compile.

## How the work runs
- I only coordinate. Sonnet 5.6 agents on high effort implement in parallel, each owning separate folders so they don't collide.
- Tests come first, and every feature needs all three kinds:
  - **Unit:** Odin snippets with cursor markers, including broken and half-typed code.
  - **Integration:** several packages and collections together, with real `core` and `vendor` code.
  - **End to end:** the real binary over stdio, with edits, cancellation and out-of-order requests.
- A milestone isn't done while a finished feature lacks any of these, or a test fails.
- Our definitions and types are also compared with the compiler's own `-export-semantics` output across core and vendor.
- An Opus 5.6 reviewer on high effort checks the performance and quality of every feature branch. Its findings are fixed there. Then I run all tests once on the merged state and merge to `main` without fast-forward.
- Each implementation agent works on its own feature branch, in its own git worktree, and commits in small chunks.
- Commit messages describe the intention behind the code. The code itself contains no comments.
- No agent may open or search for existing Odin language servers.

## Test style
- Tests read as plain Odin code. Positions are always markers in the code, never line numbers or offsets.
- `<|>` is the cursor. `<def|name|>` marks a named range, such as the expected definition or a reference.
- `<sel|code|>` is the user's selection.
- Anything that changes code is tested with one git-style diff. Context and `-` lines are the code before, context and `+` lines the code after.
- A failing test prints the expected and actual result in the same marked or diff form.

**Go to definition, through a `using` field**
```odin
@(test)
definition_sees_through_a_using_field :: proc(t: ^testing.T) {
	expect_definition(t, `
package game

Entity :: struct { <def|health|>: int }
Player :: struct { using entity: Entity }

heal :: proc(player: ^Player) {
	player.hea<|>lth += 1
}
`)
}
```

**Overload resolution**
```odin
@(test)
definition_picks_the_overload_that_matches_the_arguments :: proc(t: ^testing.T) {
	expect_definition(t, `
package game

area_circle :: proc(radius: f32) -> f32 { return radius * radius * 3.14 }
<def|area_rect|> :: proc(width, height: int) -> int { return width * height }
area :: proc{area_circle, area_rect}

main :: proc() {
	size := ar<|>ea(2, 3)
}
`)
}
```

**Find usages: every `ref` must be found, and nothing else**
```odin
@(test)
references_skip_a_shadowing_local :: proc(t: ^testing.T) {
	expect_references(t, `
package game

<ref|speed|> := 10

move :: proc() -> int { return <ref|sp<|>eed|> * 2 }
stop :: proc() -> int { speed := 0; return speed }
`)
}
```

**Completion in unfinished code**
```odin
@(test)
completion_works_on_a_half_typed_enum_value :: proc(t: ^testing.T) {
	expect_completions(t, `
package game

Direction :: enum { North, South }

turn :: proc() {
	facing: Direction = .<|>
`, includes = {"North", "South"}, excludes = {"turn"})
}
```

**Fake method with auto import**
```odin
@(test)
fake_method_wraps_the_value_and_adds_the_import :: proc(t: ^testing.T) {
	expect_completion_edit(t, accept = "to_upper", diff = `
 package game

+import "core:strings"
+
 shout :: proc(name: string) -> string {
-	return name.to_up<|>
+	return strings.to_upper(name)
 }
`)
}
```

**Rename across files: `===` starts each file**
```odin
@(test)
rename_updates_every_file_that_uses_the_procedure :: proc(t: ^testing.T) {
	expect_rename(t, to = "restore", diff = `
=== game/player.odin
 package game

-he<|>al :: proc(amount: int) {}
+restore :: proc(amount: int) {}
=== main.odin
 package main

 import "game"

 main :: proc() {
-	game.heal(5)
+	game.restore(5)
 }
`)
}
```

**Quick fix: the cursor sits on a line that stays the same**
```odin
@(test)
quick_fix_enables_the_using_statement :: proc(t: ^testing.T) {
	expect_quick_fix(t, title = "Enable 'using' statements in this file", diff = `
+#+feature using-stmt
 package game

 Point :: struct { x, y: int }

 sum :: proc(point: Point) -> int {
 	us<|>ing point
 	return x + y
 }
`)
}
```

**Invert if**
```odin
@(test)
invert_if_turns_a_wrapping_check_into_an_early_return :: proc(t: ^testing.T) {
	expect_refactoring(t, title = "Invert if", diff = `
 package game

 greet :: proc(player: ^Player) {
-	i<|>f player != nil {
-		wave(player)
-	}
+	if player == nil {
+		return
+	}
+	wave(player)
 }
`)
}
```

**Invert if inside a loop**
```odin
@(test)
invert_if_in_a_loop_continues_instead_of_returning :: proc(t: ^testing.T) {
	expect_refactoring(t, title = "Invert if", diff = `
 package game

 heal_all :: proc(players: []Player) {
 	for &player in players {
-		i<|>f player.health > 0 {
-			player.health += 1
-		}
+		if player.health <= 0 {
+			continue
+		}
+		player.health += 1
 	}
 }
`)
}
```

**Extract parameter, with the selection marked**
```odin
@(test)
extract_parameter_updates_every_call :: proc(t: ^testing.T) {
	expect_refactoring(t, title = "Extract parameter", name = "multiplier", diff = `
 package game

-damage :: proc(base: int) -> int {
-	return base * <sel|2|>
+damage :: proc(base: int, multiplier: int) -> int {
+	return base * multiplier
 }

 attack :: proc() -> int {
-	return damage(10)
+	return damage(10, 2)
 }
`)
}
```

**End to end: the real binary, with the user's typing also written as a diff**
```odin
@(test)
diagnostics_follow_unsaved_edits :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

score: int = 1
`)
	defer stop_server(client)

	type_in_editor(client, `
 package game

-score: int = 1
+score: int = "one"
`)

	expect_diagnostics(client, `
package game

score: int = <error: Cannot convert|"one"|>
`)
}
```

## Speed targets (benchmarks fail if missed)
- Re-parse after a keystroke under 2 ms for a 5,000-line file; completion, hover and definition under 10 ms at p99.
- Compiler errors for a small package under 300 ms after an edit at p99, including the pause after typing.
- Library index ready in under 300 ms; workspace symbol search under 10 ms; memory under 300 MB.
