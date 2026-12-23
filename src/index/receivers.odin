package index

import "../cancellation"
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
	Anything,
}

Receiver_Query :: struct {
	type:        string,
	name_prefix: string,
	from:        string,
	limit:       int,
}

Receiver_Match :: struct {
	using declaration: Declaration,
	accepts:           string,
	adjustment:        Adjustment,
	fit:               Fit,
}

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
	list:     [dynamic]Offer,
	visited:  map[Visited]bool,
}

@(private = "file")
Visited :: struct {
	type:       string,
	is_pointer: bool,
}

@(private = "file")
Candidate :: struct {
	accepts:    string,
	adjustment: Adjustment,
	fit:        Fit,
}

@(private = "file")
Found :: map[Global_Symbol]Candidate

procedures_accepting :: proc(snapshot: ^Snapshot, query: Receiver_Query, token: ^cancellation.Token = nil, allocator := context.allocator) -> []Receiver_Match {
	context.allocator = context.temp_allocator
	offers := Offers {
		snapshot = snapshot,
		list     = make([dynamic]Offer),
		visited  = make(map[Visited]bool),
	}
	is_pointer := strings.has_prefix(query.type, "^")
	offer_type(&offers, query.type[1:] if is_pointer else query.type, is_pointer, .Exact, .Everything)

	found := make(Found)
	for offer in offers.list {
		if token != nil && cancellation.is_cancelled(token) {
			return nil
		}
		collect_procedures(snapshot, offer, &found)
	}
	follow_names(snapshot, &found)

	matches := make([dynamic]Receiver_Match, allocator)
	for global, candidate in found {
		segment := snapshot.parts[global.part].segment
		symbol := segment.symbols[global.symbol]
		if !has_folded_prefix(text_of(segment, segment.names[symbol.name]), query.name_prefix) || !is_visible_from(segment, symbol, query.from) {
			continue
		}
		append(&matches, Receiver_Match{declaration_of(segment, global.symbol), candidate.accepts, candidate.adjustment, candidate.fit})
	}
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
offer_type :: proc(offers: ^Offers, type: string, is_pointer: bool, fit: Fit, reach: Reach) {
	visited := Visited{type, is_pointer}
	if visited in offers.visited {
		return
	}
	offers.visited[visited] = true
	offer_shapes(offers, type, is_pointer, fit, reach)

	for part in offers.snapshot.parts {
		segment := part.segment
		first, last := range_of_key(segment.aliases, hash_text(type))
		for alias in segment.aliases[first:last] {
			symbol := segment.symbols[alias.symbol]
			if is_hidden(part, symbol.file) || text_of(segment, symbol.type) != type {
				continue
			}
			offer_type(offers, name_of_type(segment, symbol), is_pointer, fit, .Only_Its_Name)
		}
	}

	directory, name := parts_of_named_type(type)
	if name == "" || reach == .Only_Its_Name {
		return
	}
	for part in offers.snapshot.parts {
		segment := part.segment
		name_id := find_name(segment, name) or_continue
		for id in segment.first_symbols[name_id] ..< segment.first_symbols[name_id + 1] {
			symbol := segment.symbols[id]
			if is_hidden(part, symbol.file) || directory_of(segment, symbol) != directory {
				continue
			}
			#partial switch symbol.kind {
			case .Alias:
				offer_type(offers, text_of(segment, symbol.type), is_pointer, fit, .Everything)
			case .Struct:
				offer_promoted_types(offers, segment, id, is_pointer)
			case .Type:
				if .Distinct in symbol.flags {
					offer_shapes(offers, text_of(segment, symbol.type), is_pointer, fit, .Only_Its_Shape)
				} else {
					offer_type(offers, text_of(segment, symbol.type), is_pointer, fit, .Everything)
				}
			}
		}
	}
}

@(private = "file")
offer_promoted_types :: proc(offers: ^Offers, segment: ^Segment, owner: Symbol_Id, is_pointer: bool) {
	first, _ := slice.binary_search_by(segment.promotions, owner, proc(promotion: Promotion, owner: Symbol_Id) -> slice.Ordering {
		return .Less if promotion.owner < owner else .Greater
	})
	for promotion in segment.promotions[first:] {
		if promotion.owner != owner {
			break
		}
		type := text_of(segment, promotion.type)
		if strings.has_prefix(type, "^") {
			offer_type(offers, type[1:], true, .Promoted, .Everything)
		} else {
			offer_type(offers, type, is_pointer, .Promoted, .Everything)
		}
	}
}

@(private = "file")
offer_shapes :: proc(offers: ^Offers, type: string, is_pointer: bool, fit: Fit, reach: Reach) {
	if type == "" {
		return
	}
	pointer := strings.concatenate({"^", type})
	if is_pointer {
		append(&offers.list, Offer{pointer, .None, fit, reach}, Offer{type, .Dereference, fit, reach})
	} else {
		append(&offers.list, Offer{type, .None, fit, reach}, Offer{pointer, .Address, fit, reach})
	}
	if type[0] == '[' && !strings.has_prefix(type, "[]") && !strings.has_prefix(type, "[^]") {
		element := type[strings.index_byte(type, ']') + 1:]
		append(&offers.list, Offer{strings.concatenate({"[]", element}), .Slice, fit, reach})
	}
}

@(private = "file")
collect_procedures :: proc(snapshot: ^Snapshot, offer: Offer, found: ^Found) {
	keys: [MAX_TYPE_DEPTH + 3]u64
	count := shape_keys(offer.type, (^[MAX_TYPE_DEPTH + 1]u64)(&keys))
	first_key := 1 if offer.reach == .Only_Its_Shape && count > 1 else 0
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
	for part, part_number in snapshot.parts {
		segment := part.segment
		for key in keys[first_key:count] {
			first, last := range_of_key(segment.receivers, key)
			for receiver in segment.receivers[first:last] {
				symbol := segment.symbols[receiver.symbol]
				if is_hidden(part, symbol.file) {
					continue
				}
				accepts := text_of(segment, symbol.type)
				candidate := Candidate{accepts, offer.adjustment, offer.fit}
				switch {
				case accepts == "any" && offer.type != "any":
					candidate.fit = .Anything
				case accepts == ANY_INTEGER:
				case !type_accepts(accepts, offer.type):
					continue
				case strings.contains(accepts, ANYTHING):
					candidate.fit = .Generic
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
		alias_key, member_key := key_of_named_type(directory, name), key_of_name(directory, name)
		for part, part_number in snapshot.parts {
			first, last := range_of_key(part.segment.aliases, alias_key)
			for alias in part.segment.aliases[first:last] {
				other_name := part.segment.symbols[alias.symbol]
				if !is_hidden(part, other_name.file) && is_named_type(text_of(part.segment, other_name.type), directory, name) {
					follow(&waiting, found, {u32(part_number), alias.symbol}, candidate)
				}
			}
			first, last = range_of_key(part.segment.memberships, member_key)
			for membership in part.segment.memberships[first:last] {
				if !is_hidden(part, part.segment.symbols[membership.symbol].file) {
					follow(&waiting, found, {u32(part_number), membership.symbol}, group)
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

@(private = "file")
name_of_type :: proc(segment: ^Segment, symbol: Symbol) -> string {
	form := strings.builder_make()
	write_named_type(&form, directory_of(segment, symbol), text_of(segment, segment.names[symbol.name]))
	return strings.to_string(form)
}

@(private = "file")
key_of_named_type :: proc(directory, name: string) -> u64 {
	return hash_text(name, hash_text(`".`, hash_text(directory, hash_text(`"`))))
}

@(private = "file")
is_named_type :: proc(type, directory, name: string) -> bool {
	written_directory, written_name := parts_of_named_type(type)
	return written_directory == directory && written_name == name && len(type) == len(directory) + len(name) + 3
}

@(private = "file")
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
