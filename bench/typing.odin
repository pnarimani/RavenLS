package bench

import "core:odin/tokenizer"
import "core:strings"
import "core:time"

BETWEEN_KEYS :: 20 * time.Millisecond
QUICK_TYPIST :: 60 * time.Millisecond
LETTERS_THAT_SAY_ENOUGH :: 3

Typing :: struct {
	members, names, parameters, colours, bulb: ^Action,
}

@(private = "file")
Span :: struct {
	start, end: int,
}

@(private = "file")
Expected :: struct {
	action: ^Action,
	id:     i64,
	key:    time.Tick,
	wanted: string,
	typed:  int,
}

type_statement :: proc(editor: ^Editor, typing: Typing, statement: Place) {
	server := editor.server
	document := open_document(editor, statement.path)
	defer close_document(document)
	start := offset_of(document, statement)
	line := statement.code
	colours, _ := wait_for_reply(server, ask_for_colours(document))
	remember_colours(document, colours)
	wait_for_everything(server)
	words := offered_words(line, context.temp_allocator)
	expected := make([dynamic]Expected, context.temp_allocator)
	replace(document, start, start + len(line), "")

	popup: i64
	next := time.tick_now()
	for i in 0 ..< len(line) {
		wait_until(next)
		if popup != 0 {
			_, _ = wait_for_reply(server, popup, QUICK_TYPIST - BETWEEN_KEYS)
		}
		next = time.tick_add(time.tick_now(), BETWEEN_KEYS if is_letter(line[i]) else QUICK_TYPIST)
		letter := line[i]
		offset := start + i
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
		record_answer(each.action, elapsed_since(reply, each.key), is_right, {statement.path, line, each.wanted}, reply)
	}
	wait_for_everything(server)
	free_all(context.temp_allocator)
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

@(private = "file")
offered_words :: proc(line: string, allocator := context.allocator) -> []Span {
	tokens := tokens_of(line)
	declared_until := 0
	depth := 0
	for token in tokens {
		#partial switch token.kind {
		case .Open_Paren, .Open_Bracket:
			depth += 1
		case .Close_Paren, .Close_Bracket:
			depth -= 1
		case .Colon:
			if depth == 0 {
				declared_until = token.pos.offset
			}
		}
	}
	words := make([dynamic]Span, allocator)
	for token in tokens {
		if token.kind != .Ident || token.pos.offset < declared_until {
			continue
		}
		switch token.text {
		case "_", "nil", "true", "false":
		case:
			append(&words, Span{token.pos.offset, token.pos.offset + len(token.text)})
		}
	}
	return words[:]
}

@(private = "file")
tokens_of :: proc(code: string) -> []tokenizer.Token {
	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, code, "", proc(pos: tokenizer.Pos, format: string, arguments: ..any) {})
	tokens := make([dynamic]tokenizer.Token, context.temp_allocator)
	for {
		token := tokenizer.scan(&scanner)
		if token.kind == .EOF {
			return tokens[:]
		}
		append(&tokens, token)
	}
}
