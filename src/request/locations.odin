package request

import "../lsp"
import "../syntax"

Location_Answer :: struct {
	ctx:       ^Context,
	locations: [dynamic]lsp.Location,
	token:     lsp.Request_Id,
	file:      syntax.File_Id,
	has_sent:  bool,
}

@(private = "file")
LOCATIONS_PER_PART :: 200

@(private = "file")
send_part :: proc(answer: ^Location_Answer) {
	if answer.token != nil && len(answer.locations) > 0 {
		notify(answer.ctx, lsp.PROGRESS, lsp.Partial_Locations{answer.token, answer.locations[:]})
		clear(&answer.locations)
		answer.has_sent = true
	}
}

add_to_answer :: proc(answer: ^Location_Answer, file: ^syntax.File, start, end: int) {
	if file.id != answer.file && (!answer.has_sent || len(answer.locations) >= LOCATIONS_PER_PART) {
		send_part(answer)
	}
	answer.file = file.id
	append(&answer.locations, location_of(answer.ctx, file, start, end))
}

finish_answer :: proc(answer: ^Location_Answer) -> []lsp.Location {
	if answer.has_sent {
		send_part(answer)
	}
	return answer.locations[:]
}
