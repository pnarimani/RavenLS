package session

import "core:strings"
import "core:time"

BETWEEN_KEYS :: 20 * time.Millisecond
AFTER_A_WORD :: 60 * time.Millisecond
LETTERS_THAT_SAY_ENOUGH :: 3

Typing :: struct {
	members, names, parameters, colours, bulb: ^Action,
}

@(private = "file")
Expected :: struct {
	action: ^Action,
	id:     i64,
	key:    time.Tick,
	wanted: string,
	typed:  int,
}

type_statements :: proc(editor: ^Editor, typing: Typing, paths: []string, count: int) {
	for path in paths {
		document := open_document(editor, path)
		colours, _ := wait_for_reply(editor.server, ask_for_colours(document))
		remember_colours(document, colours)
		wait_for_everything(editor.server)
		for statement in statements_in(code_of(document), count, context.allocator) {
			type_statement(document, typing, statement)
			wait_for_everything(editor.server)
			free_all(context.temp_allocator)
		}
		close_document(document)
	}
}

@(private = "file")
type_statement :: proc(document: ^Document, typing: Typing, statement: Span) {
	server := document.editor.server
	line := strings.clone(code_of(document)[statement.start:statement.end], context.temp_allocator)
	words := offered_words(line, context.temp_allocator)
	expected := make([dynamic]Expected, context.temp_allocator)
	replace(document, statement.start, statement.end, "")

	popup: i64
	next := time.tick_now()
	for i in 0 ..< len(line) {
		wait_until(next)
		next = time.tick_add(next, BETWEEN_KEYS if is_letter(line[i]) else AFTER_A_WORD)
		letter := line[i]
		offset := statement.start + i
		key := time.tick_now()
		replace(document, offset, offset, line[i:i + 1])
		if is_letter(letter) {
			is_first := i == 0 || !is_letter(line[i - 1])
			if is_first && letter >= '0' && letter <= '9' {
				popup = 0
				continue
			}
			previous := reply_so_far(server, popup)
			if is_first && popup == 0 || popup != 0 && offers_nothing(previous) {
				popup = ask_for_completion(document, offset + 1, .Invoked)
			} else if popup != 0 && needs_another(previous) {
				popup = ask_for_completion(document, offset + 1, .Trigger_For_Incomplete_Completions)
			} else {
				continue
			}
			for word in words {
				if word.start <= i && i < word.end {
					is_member := follows_a_dot(line, word.start)
					append(&expected, Expected{typing.members if is_member else typing.names, popup, key, line[word.start:word.end], i + 1 - word.start})
				}
			}
			continue
		}
		popup = 0
		switch letter {
		case '.':
			popup = ask_for_completion(document, offset + 1, .Trigger_Character)
			for word in words {
				if word.start == i + 1 && follows_a_dot(line, word.start) {
					append(&expected, Expected{typing.members, popup, key, line[word.start:word.end], 0})
				}
			}
		case '(', ',':
			id := ask_at(document, "textDocument/signatureHelp", offset + 1)
			if is_in_call(line[:i + 1]) {
				append(&expected, Expected{action = typing.parameters, id = id, key = key})
			}
		}
		append(&expected, Expected{action = typing.colours, id = ask_for_colours(document), key = key})
		append(&expected, Expected{action = typing.bulb, id = ask_for_actions(document, offset + 1), key = key})
		ask_for_decorations(document, offset + 1)
	}

	for each in expected {
		reply, _ := wait_for_reply(server, each.id)
		is_right := is_filled(reply)
		if each.wanted != "" {
			has_wanted := strings.contains(reply.body, strings.concatenate({`"label":"`, each.wanted, `"`}, context.temp_allocator))
			is_right = has_wanted || (needs_another(reply) && each.typed < LETTERS_THAT_SAY_ENOUGH)
		}
		if each.action == typing.bulb {
			is_right = is_answered(reply)
		}
		if each.action == typing.colours {
			remember_colours(document, reply)
		}
		if !is_right {
			keep_example(each.action, line, each.wanted, reply)
		}
		record(each.action, elapsed_since(reply, each.key), is_right)
	}
}

@(private = "file")
needs_another :: proc(reply: Reply) -> bool {
	return !reply.is_here || strings.contains(reply.body[:min(len(reply.body), 100)], `"isIncomplete":true`)
}

@(private = "file")
offers_nothing :: proc(reply: Reply) -> bool {
	return reply.is_here && strings.contains(reply.body, `"items":[]`)
}

follows_a_dot :: proc(line: string, start: int) -> bool {
	return start > 0 && line[start - 1] == '.' && (start == 1 || line[start - 2] != '.')
}

is_in_call :: proc(typed: string) -> bool {
	depth := 0
	#reverse for character, i in typed {
		switch character {
		case ')', ']':
			depth += 1
		case '[':
			depth -= 1
		case '(':
			if depth <= 0 {
				return i > 0 && is_letter(typed[i - 1])
			}
			depth -= 1
		}
	}
	return false
}

@(private = "file")
is_letter :: proc(letter: byte) -> bool {
	switch letter {
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_':
		return true
	}
	return false
}

wait_until :: proc(moment: time.Tick) {
	for {
		remaining := time.tick_diff(time.tick_now(), moment)
		if remaining <= 0 {
			return
		}
		time.sleep(remaining)
	}
}
