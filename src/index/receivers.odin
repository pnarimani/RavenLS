package index

import "../cancellation"
import "../trace"
import "core:slice"
import "core:strings"

Adjustment :: enum u8 {
	None,
	Address,
	Dereference,
	Slice,
}

Fit :: enum u8 {
	Exact,
	Promoted,
	Generic,
	Converted,
	Anything,
}

Receiver_Query :: struct {
	type:        string,
	name_prefix: string,
	from:        string,
	limit:       int,
	pattern:     ^Pattern,
}

Receiver_Match :: struct {
	using declaration: Declaration,
	accepts:           string,
	adjustment:        Adjustment,
	fit:               Fit,
	is_grouped:        bool,
	takes_all:         bool,
}

@(private = "file")
MAX_OFFERED_TYPES :: 128

@(private = "file")
Offer :: struct {
	type:       string,
	adjustment: Adjustment,
	fit:        Fit,
	reach:      Reach,
}

@(private = "file")
Reach :: enum u8 {
	Everything,
	Only_Its_Name,
	Only_Its_Shape,
}

@(private = "file")
Offers :: struct {
	snapshot: ^Snapshot,
	names:    Names_Of_Types,
	list:     [dynamic]Offer,
	visited:  map[string]bool,
}

@(private = "file")
Candidate :: struct {
	accepts:    string,
	adjustment: Adjustment,
	fit:        Fit,
	is_grouped: bool,
	takes_all:  bool,
}

@(private = "file")
Found :: map[Global_Symbol]Candidate

procedures_accepting :: proc(snapshot: ^Snapshot, query: Receiver_Query, token: ^cancellation.Token = nil, allocator := context.allocator) -> []Receiver_Match {
	trace.zone("index: procedures accepting", query.type)
	context.allocator = context.temp_allocator
	offers := Offers {
		snapshot = snapshot,
		names    = begin_names(snapshot),
		list     = make([dynamic]Offer),
		visited  = make(map[string]bool),
	}
	trace.begin("index: offer types")
	offer_type(&offers, query.type, .Exact)
	trace.end()
	trace.note("index: offers", len(offers.list))

	found := make(Found)
	for offer in offers.list {
		if token != nil && cancellation.is_cancelled(token) {
			return nil
		}
		trace.zone("index: collect procedures")
		collect_procedures(&offers, offer, &found)
	}
	trace.begin("index: follow names")
	follow_names(snapshot, &found)
	trace.end()
	trace.note("index: procedures found", len(found))

	trace.begin("index: match procedures")
	matches := make([dynamic]Receiver_Match, allocator)
	for global, candidate in found {
		segment := snapshot.parts[global.part].segment
		symbol := segment.symbols[global.symbol]
		name := text_of(segment, segment.names[symbol.name])
		if !has_folded_prefix(name, query.name_prefix) || query.pattern != nil && match_score(name, query.pattern) == NO_MATCH || !is_visible_from(segment, symbol, query.from) {
			continue
		}
		append(&matches, Receiver_Match{declaration_of(segment, global.symbol), candidate.accepts, candidate.adjustment, candidate.fit, candidate.is_grouped, candidate.takes_all})
	}
	trace.end()
	trace.zone("index: sort procedures")
	slice.sort_by(matches[:], proc(a, b: Receiver_Match) -> bool {
		if a.fit != b.fit {
			return a.fit < b.fit
		}
		if a.adjustment != b.adjustment {
			return a.adjustment < b.adjustment
		}
		order := compare_names(a.name, b.name)
		return order == .Less || order == .Equal && a.pkg.directory < b.pkg.directory
	})
	return matches[:min(query.limit, len(matches))] if query.limit > 0 else matches[:]
}

@(private = "file")
offer_type :: proc(offers: ^Offers, written_type: string, fit: Fit) {
	type := without_aliases(&offers.names, written_type)
	if type == "" || type in offers.visited || len(offers.visited) == MAX_OFFERED_TYPES || len(type) > MAX_TYPE_LENGTH {
		return
	}
	offers.visited[type] = true
	if written_type != type {
		append(&offers.list, Offer{written_type, .None, fit, .Only_Its_Name})
	}
	is_pointer := strings.has_prefix(type, "^")
	value := type[1:] if is_pointer else type
	offer_spellings(offers, type, .None, fit, .Everything)
	offer_spellings(offers, value if is_pointer else strings.concatenate({"^", value}), .Dereference if is_pointer else .Address, fit, .Everything)
	if element, has_length := element_of_array(value); has_length {
		offer_spellings(offers, strings.concatenate({"[]", element}), .Slice, fit, .Everything)
	}
	offer_conversions(offers, type)

	for part in offers.snapshot.parts {
		segment := part.segment
		directory, name := parts_of_named_type(value)
		name_id := find_name(segment, name) or_continue
		for id in segment.first_symbols[name_id] ..< segment.first_symbols[name_id + 1] {
			symbol := segment.symbols[id]
			if is_hidden(part, symbol.file) || directory_of(segment, symbol) != directory {
				continue
			}
			if symbol.kind == .Struct {
				offer_promoted_types(offers, segment, id, value, is_pointer)
			} else if symbol.kind == .Type && .Distinct in symbol.flags {
				offer_shapes(offers, without_aliases(&offers.names, text_of(segment, symbol.type)), is_pointer, fit)
			}
		}
	}
}

@(private = "file")
offer_spellings :: proc(offers: ^Offers, type: string, adjustment: Adjustment, fit: Fit, reach: Reach) {
	for spelling, i in spellings_of(offers.snapshot, type) {
		append(&offers.list, Offer{spelling, adjustment, fit, reach if i == 0 else .Only_Its_Name})
	}
}

@(private = "file")
offer_shapes :: proc(offers: ^Offers, value: string, is_pointer: bool, fit: Fit) {
	pointer := strings.concatenate({"^", value})
	append(&offers.list, Offer{value, .Dereference if is_pointer else .None, fit, .Only_Its_Shape})
	append(&offers.list, Offer{pointer, .None if is_pointer else .Address, fit, .Only_Its_Shape})
	if element, has_length := element_of_array(value); has_length {
		append(&offers.list, Offer{strings.concatenate({"[]", element}), .Slice, fit, .Only_Its_Shape})
	}
}

@(private = "file")
offer_conversions :: proc(offers: ^Offers, type: string) {
	if element, is_pointer := element_of_pointer(type); is_pointer {
		other := strings.concatenate({"[^]" if type[0] == '^' else "^", element})
		offer_spellings(offers, other, .None, .Converted, .Only_Its_Name)
		offer_spellings(offers, "rawptr", .None, .Converted, .Only_Its_Name)
	}
	for spelling in spellings_of(offers.snapshot, type) {
		append(&offers.list, Offer{strings.concatenate({"Maybe(", spelling, ")"}), .None, .Converted, .Only_Its_Name})
		key := hash_text(spelling)
		for part in offers.snapshot.parts {
			for link in links_to(part.segment, key) {
				symbol := part.segment.symbols[link.symbol]
				if symbol.kind == .Union && !is_hidden(part, symbol.file) {
					offer_spellings(offers, name_of_type(part.segment, symbol), .None, .Converted, .Only_Its_Name)
				}
			}
		}
	}
}

@(private = "file")
offer_promoted_types :: proc(offers: ^Offers, segment: ^Segment, owner: Symbol_Id, value: string, is_pointer: bool) {
	first, _ := slice.binary_search_by(segment.promotions, owner, proc(promotion: Promotion, owner: Symbol_Id) -> slice.Ordering {
		return .Less if promotion.owner < owner else .Greater
	})
	for promotion in segment.promotions[first:] {
		if promotion.owner != owner {
			break
		}
		type := with_arguments(text_of(segment, promotion.type), value)
		if is_pointer && !strings.has_prefix(type, "^") {
			type = strings.concatenate({"^", type})
		}
		offer_type(offers, type, .Promoted)
	}
}

@(private = "file")
element_of_array :: proc(type: string) -> (element: string, ok: bool) {
	if !strings.has_prefix(type, "[") || strings.has_prefix(type, "[]") || strings.has_prefix(type, "[^]") {
		return
	}
	return type[strings.index_byte(type, ']') + 1:], true
}

@(private = "file")
element_of_pointer :: proc(type: string) -> (element: string, ok: bool) {
	for pointer in ([]string{"^", "[^]"}) {
		if strings.has_prefix(type, pointer) {
			return type[len(pointer):], true
		}
	}
	return
}

@(private = "file")
collect_procedures :: proc(offers: ^Offers, offer: Offer, found: ^Found) {
	keys: [MAX_TYPE_DEPTH + 3]u64
	count := shape_keys(offer.type, (^[MAX_TYPE_DEPTH + 1]u64)(&keys))
	if offer.reach == .Only_Its_Name {
		count = 1
	} else if offer.adjustment == .None {
		keys[count] = shape_key("any")
		count += 1
		if is_integer(offer.type) {
			keys[count] = shape_key(ANY_INTEGER)
			count += 1
		}
	}
	for part, part_number in offers.snapshot.parts {
		segment := part.segment
		for key in keys[:count] {
			for receiver in rows_with_key(segment.receivers, segment.receiver_filter, key) {
				symbol := segment.symbols[receiver.symbol]
				if is_hidden(part, symbol.file) {
					continue
				}
				accepts := text_of(segment, symbol.type)
				candidate := Candidate{accepts, offer.adjustment, offer.fit, false, false}
				candidate.takes_all = .Constrained not_in symbol.flags && strings.trim_left(accepts, "^") == ANYTHING
				switch {
				case accepts == "any" && offer.type != "any":
					candidate.fit = .Anything
				case accepts == ANY_INTEGER:
				case !type_accepts(accepts, offer.type) && !(offer.reach == .Everything && type_accepts(without_aliases(&offers.names, accepts), offer.type)):
					continue
				case is_only_a_shape(accepts):
					candidate.fit = max(candidate.fit, Fit.Generic)
				case offer.reach == .Only_Its_Shape:
					continue
				}
				keep_best(found, {u32(part_number), receiver.symbol}, candidate)
			}
		}
	}
}

@(private = "file")
follow_names :: proc(snapshot: ^Snapshot, found: ^Found) {
	waiting := make([dynamic]Global_Symbol, 0, len(found))
	for global in found {
		append(&waiting, global)
	}
	for next := 0; next < len(waiting); next += 1 {
		candidate := found[waiting[next]]
		group := candidate
		group.accepts = ""
		segment := snapshot.parts[waiting[next].part].segment
		symbol := segment.symbols[waiting[next].symbol]
		directory, name := directory_of(segment, symbol), text_of(segment, segment.names[symbol.name])
		key := key_of_name(directory, name)
		for part, part_number in snapshot.parts {
			for link in links_to(part.segment, key) {
				linked := part.segment.symbols[link.symbol]
				if is_hidden(part, linked.file) {
					continue
				}
				if linked.kind == .Procedure_Group {
					(&found[waiting[next]]).is_grouped = true
					follow(&waiting, found, {u32(part_number), link.symbol}, group)
				} else if is_named_type(text_of(part.segment, linked.type), directory, name) {
					follow(&waiting, found, {u32(part_number), link.symbol}, candidate)
				}
			}
		}
	}
}

@(private = "file")
follow :: proc(waiting: ^[dynamic]Global_Symbol, found: ^Found, global: Global_Symbol, candidate: Candidate) {
	if keep_best(found, global, candidate) {
		append(waiting, global)
	}
}

@(private = "file")
keep_best :: proc(found: ^Found, global: Global_Symbol, candidate: Candidate) -> bool {
	known, is_known := found[global]
	is_better := !is_known || candidate.fit < known.fit || candidate.fit == known.fit && candidate.adjustment < known.adjustment
	if is_better {
		found[global] = candidate
	}
	return is_better
}

@(private)
name_of_type :: proc(segment: ^Segment, symbol: Symbol) -> string {
	form := strings.builder_make()
	write_named_type(&form, directory_of(segment, symbol), text_of(segment, segment.names[symbol.name]))
	return strings.to_string(form)
}

@(private = "file")
is_named_type :: proc(type, directory, name: string) -> bool {
	written_directory, written_name := parts_of_named_type(type)
	return written_directory == directory && written_name == name && len(type) == len(directory) + len(name) + 3
}

@(private)
parts_of_named_type :: proc(type: string) -> (directory, name: string) {
	if !strings.has_prefix(type, `"`) {
		return
	}
	quote := strings.index_byte(type[1:], '"') + 1
	written := type[:length_of_name(type)]
	return type[1:quote], written[min(quote + 2, len(written)):]
}

@(private = "file")
is_integer :: proc(type: string) -> bool {
	if type == "int" || type == "uint" || type == "uintptr" {
		return true
	}
	return len(type) > 1 && (type[0] == 'i' || type[0] == 'u') && type[1] >= '0' && type[1] <= '9'
}
