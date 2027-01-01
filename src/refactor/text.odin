package refactor

import "../sema"
import "../snapshot"
import "../syntax"
import "core:strings"

Declared :: distinct int

Declaring :: struct {
	at:       int,
	declared: Declared,
}

Use :: struct {
	at:       int,
	declared: Maybe(Declared),
	target:   sema.Target,
}

Copy :: struct {
	at:         int,
	path:       string,
	start, end: int,
}

Text :: struct {
	plan:       ^Plan,
	path:       string,
	start, end: int,
	builder:    strings.Builder,
	copies:     [dynamic]Copy,
	declares:   [dynamic]Declaring,
	uses:       [dynamic]Use,
}

begin_text :: proc(plan: ^Plan, file: ^syntax.File, start, end: int) -> (text: Text) {
	return {
		plan     = plan,
		path     = strings.clone(file.path),
		start    = start,
		end      = end,
		builder  = strings.builder_make(),
		copies   = make([dynamic]Copy),
		declares = make([dynamic]Declaring),
		uses     = make([dynamic]Use),
	}
}

write :: proc(text: ^Text, parts: ..string) {
	for part in parts {
		strings.write_string(&text.builder, part)
	}
}

copy_code :: proc(text: ^Text, source: ^syntax.File, start, end: int) {
	snapshot.pin_file(text.plan.search.files, source)
	append(&text.copies, Copy{strings.builder_len(text.builder), strings.clone(source.path), start, end})
	strings.write_string(&text.builder, source.text[start:end])
}

declare :: proc(text: ^Text, name: string) -> Declared {
	declared := Declared(text.plan.declarations)
	text.plan.declarations += 1
	append(&text.declares, Declaring{strings.builder_len(text.builder), declared})
	append(&text.uses, Use{at = strings.builder_len(text.builder), declared = declared})
	strings.write_string(&text.builder, name)
	return declared
}

use :: proc(text: ^Text, name: string, declared: Declared) {
	append(&text.uses, Use{at = strings.builder_len(text.builder), declared = declared})
	strings.write_string(&text.builder, name)
}

refer :: proc(text: ^Text, name: string, target: sema.Target) {
	append(&text.uses, Use{at = strings.builder_len(text.builder), target = target})
	strings.write_string(&text.builder, name)
}

finish_text :: proc(text: ^Text) {
	add_edit(text.plan, text.path, {
		start    = text.start,
		end      = text.end,
		text     = strings.to_string(text.builder),
		name_at  = MOVES,
		copies   = text.copies[:],
		declares = text.declares[:],
		uses     = text.uses[:],
	})
}

replace :: proc(plan: ^Plan, file: ^syntax.File, start, end: int, with: string) {
	add_edit(plan, file.path, {start = start, end = end, text = with, name_at = MOVES})
}
