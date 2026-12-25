package paths

import "../../syntax"
import "../../text"
import "core:odin/tokenizer"
import "core:strings"

@(private)
Use :: enum {
	None,
	Import,
	Library,
	File,
	Directory,
}

@(private)
Place :: struct {
	use:        Use,
	start, end: int,
	has_name:   bool,
}

@(private)
find_place :: proc(file: ^syntax.File, cursor: int) -> (place: Place) {
	code := file.text
	line_start, line_end := text.line_span(code, file.lines, text.line_at(file.lines, cursor))
	if strings.index_any(code[line_start:cursor], "\"`") < 0 || !may_hold_path(code, cursor) {
		return
	}
	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, code, file.path, nil)
	history := History{}
	for {
		token := tokenizer.scan(&scanner)
		start := token.pos.offset
		end := start + len(token.text)
		if token.kind == .EOF || start >= cursor {
			return
		}
		if token.kind != .String {
			if token.kind != .Comment {
				remember(&history, token)
			} else if cursor <= end {
				return
			}
			continue
		}
		is_closed := len(token.text) > 1 && token.text[len(token.text) - 1] == token.text[0]
		if cursor < end || cursor == end && !is_closed {
			if is_closed && end > line_end {
				return
			}
			return {use_of(history), start + 1, end - 1 if is_closed else cursor, history.last[3].kind == .Ident}
		}
		remember(&history, token)
	}
}

@(private = "file")
LOAD_REACH :: 256

@(private = "file")
may_hold_path :: proc(code: string, cursor: int) -> bool {
	recent := code[max(0, cursor - LOAD_REACH):cursor]
	if strings.contains(recent, "load") || strings.contains(recent, "exists") {
		return true
	}
	block := strings.last_index_byte(code[:cursor], '}') + 1
	return strings.contains(code[block:cursor], "import")
}

@(private)
History :: struct {
	last:          [4]tokenizer.Token,
	is_in_library: bool,
}

@(private)
remember :: proc(history: ^History, token: tokenizer.Token) {
	if token.kind == .Semicolon && token.text == "\n" {
		return
	}
	#partial switch token.kind {
	case .Open_Brace:
		last := &history.last
		is_unnamed := last[3].kind == .Import && last[2].kind == .Foreign
		history.is_in_library = is_unnamed || last[3].kind == .Ident && last[2].kind == .Import && last[1].kind == .Foreign
	case .Close_Brace:
		history.is_in_library = false
	}
	copy(history.last[:], history.last[1:])
	history.last[3] = token
}

@(private)
use_of :: proc(history: History) -> Use {
	last := history.last
	if history.is_in_library {
		#partial switch last[3].kind {
		case .Open_Brace, .Comma, .Else, .Open_Paren:
			return .Library
		}
		return .None
	}
	#partial switch last[3].kind {
	case .Import:
		return .Library if last[2].kind == .Foreign else .Import
	case .Ident:
		if last[2].kind == .Import {
			return .Library if last[1].kind == .Foreign else .Import
		}
	case .Open_Paren:
		if last[1].kind != .Hash {
			return .None
		}
		switch last[2].text {
		case "load", "load_hash", "exists":
			return .File
		case "load_directory":
			return .Directory
		}
	}
	return .None
}
