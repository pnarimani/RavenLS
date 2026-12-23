package usages

import "../sema"
import "../syntax"
import "core:slice"
import "core:strings"

Reach :: enum u8 {
	File,
	Package,
	Workspace,
}

Meaning :: enum u8 {
	Declaration,
	Name,
}

Subject :: struct {
	name:         string,
	kind:         sema.Symbol_Kind,
	flags:        sema.Symbol_Flags,
	path:         string,
	directory:    string,
	reach:        Reach,
	declarations: []sema.Target,
	standing:     sema.Standing,
}

subject_at :: proc(search: ^Search, file: ^syntax.File, offset: int, meaning := Meaning.Declaration) -> (subject: Subject, ok: bool) {
	session := session_for(search, file)
	occurrence := sema.occurrence_at(session, file, offset, context.temp_allocator) or_return
	return subject_of(session, occurrence.symbol if meaning == .Declaration else occurrence.written)
}

subject_of :: proc(session: ^sema.Session, symbol: ^sema.Symbol) -> (subject: Subject, ok: bool) {
	target := sema.target_of(session, symbol) or_return
	standing := sema.standing_of(session, symbol)
	standing.directory = strings.clone(standing.directory)
	standing.path = strings.clone(standing.path)
	standing.declaration = strings.clone(standing.declaration)
	standing.member = strings.clone(standing.member)
	subject = {
		name         = strings.clone(symbol.name),
		kind         = symbol.kind,
		flags        = symbol.flags,
		path         = target.path,
		directory    = strings.clone(symbol.package_.directory if symbol.package_ != nil else ""),
		reach        = reach_of(symbol, standing),
		declarations = slice.clone([]sema.Target{target}),
		standing     = standing,
	}
	return subject, true
}

is_subject :: proc(session: ^sema.Session, symbol: ^sema.Symbol, subject: ^Subject) -> bool {
	if symbol == nil || symbol.name != subject.name {
		return false
	}
	for target in subject.declarations {
		if sema.is_target(session, symbol, target) {
			return true
		}
	}
	return subject.standing.relation != .Local && symbol.kind != .Import && sema.standing_of(session, symbol) == subject.standing
}

@(private = "file")
reach_of :: proc(symbol: ^sema.Symbol, standing: sema.Standing) -> Reach {
	#partial switch symbol.kind {
	case .Import, .Label:
		return .File
	case .Field:
		return .Workspace
	case .Parameter:
		return .File if .Result in symbol.flags else .Workspace
	}
	if .Enum_Value in symbol.flags {
		return .Workspace
	}
	switch standing.relation {
	case .Local:
		return .File if symbol.package_ != nil else .Workspace
	case .Member, .Parameter:
		return .Workspace
	case .Itself:
		switch standing.visibility {
		case .File:
			return .File
		case .Package:
			return .Package
		case .Public:
		}
	}
	return .Workspace
}
