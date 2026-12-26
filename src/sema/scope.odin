package sema

import "../syntax"
import "core:odin/ast"

Scope_Kind :: enum u8 {
	File,
	Signature,
	Block,
	Record,
	Attributes,
}

@(private)
Used_Members :: struct {
	symbol:       ^Symbol,
	expression:   ^ast.Expr,
	visible_from: int,
}

Scope :: struct {
	kind:        Scope_Kind,
	is_instance: bool,
	parent:      ^Scope,
	owner:       ^Package,
	file:        ^Package_File,
	node:        ^ast.Node,
	symbols:     [dynamic]^Symbol,
	usings:      [dynamic]Used_Members,
	procedure:   ^Type,
	name:        string,
}

@(private)
create_scope :: proc(c: ^Program, kind: Scope_Kind, parent: ^Scope, node: ^ast.Node) -> ^Scope {
	return create_scope_for(parent.owner, kind, parent, node)
}

@(private)
create_instance_scope :: proc(c: ^Program, kind: Scope_Kind, parent: ^Scope, node: ^ast.Node) -> ^Scope {
	scope := create_scope_for(c.owner, kind, parent, node)
	scope.is_instance = true
	return scope
}

@(private = "file")
create_scope_for :: proc(owner: ^Package, kind: Scope_Kind, parent: ^Scope, node: ^ast.Node) -> ^Scope {
	scope := new(Scope, owner.allocator)
	scope.kind = kind
	scope.parent = parent
	scope.owner = owner
	scope.file = parent.file
	scope.is_instance = parent.is_instance
	scope.procedure = parent.procedure
	scope.name = parent.name
	scope.node = node
	scope.symbols.allocator = owner.allocator
	scope.usings.allocator = owner.allocator
	return scope
}

@(private)
forget_unfinished :: proc(c: ^Program, parent: ^Scope, node: ^ast.Node) {
	if !c.is_aborted || parent.is_instance {
		return
	}
	delete_key(&parent.file.package_.scopes, node)
	delete_key(&parent.file.package_.memo, node)
}

@(private)
declare :: proc(scope: ^Scope, symbol: Symbol) -> ^Symbol {
	declared := new_clone(symbol, scope.owner.allocator)
	declared.scope = scope if declared.scope == nil else declared.scope
	declared.file = scope.file.file
	declared.package_ = scope.file.package_
	append(&scope.symbols, declared)
	return declared
}

@(private)
is_visible_at :: proc(visible_from, offset: int) -> bool {
	return offset < 0 || visible_from <= offset
}

@(private)
is_out_of_reach :: proc(symbol: ^Symbol) -> bool {
	if .Polymorphic in symbol.flags {
		return false
	}
	if symbol.kind != .Variable || symbol.node == nil {
		return symbol.kind == .Parameter || symbol.kind == .Variable || symbol.kind == .Field || symbol.kind == .Label
	}
	declaration, is_declared := symbol.node.derived.(^ast.Value_Decl)
	if !is_declared {
		return true
	}
	_, is_static := attribute_value(declaration.attributes[:], "static")
	_, is_thread_local := attribute_value(declaration.attributes[:], "thread_local")
	return !is_static && !is_thread_local
}

@(private)
find_in_scope :: proc(c: ^Program, scope: ^Scope, name: string, offset: int, is_outside := false) -> ^Symbol {
	symbol, _ := locate_in_scope(c, scope, name, offset, is_outside)
	return symbol
}

@(private)
locate_in_scope :: proc(c: ^Program, scope: ^Scope, name: string, offset: int, is_outside: bool) -> (^Symbol, ^Used_Members) {
	#reverse for symbol in scope.symbols {
		if is_outside && is_out_of_reach(symbol) {
			continue
		}
		if symbol.name != name || !is_visible_at(symbol.visible_from, offset) {
			continue
		}
		if !is_outside && symbol.kind == .Variable && is_in_constant(scope, offset) {
			continue
		}
		return symbol, nil
	}
	#reverse for &used in scope.usings {
		if is_visible_at(used.visible_from, offset) {
			if found := find_used_member(c, scope, used, name); found != nil && !(is_outside && found.kind == .Field && !is_global(c, scope, used)) {
				return found, &used
			}
		}
	}
	return nil, nil
}

@(private = "file")
is_in_constant :: proc(scope: ^Scope, offset: int) -> bool {
	if scope.kind != .Block {
		return false
	}
	for symbol in scope.symbols {
		declaration := node_as(symbol.node, ^ast.Value_Decl) or_continue
		if !declaration.is_mutable && declaration.pos.offset <= offset && offset <= declaration.end.offset {
			return true
		}
	}
	return false
}

@(private)
leaves_procedure :: proc(scope, inner: ^Scope, offset: int) -> bool {
	#partial switch scope.kind {
	case .Signature:
		if inner != nil && inner.kind != .Record && inner.kind != .Signature {
			return true
		}
		return scope.parent != nil && scope.parent.kind == .Record
	case .Block:
		return inner != nil && inner.kind == .Signature && is_in_constant(scope, offset)
	}
	return false
}

@(private)
encloses_signature :: proc(scope, inner: ^Scope) -> bool {
	return scope.kind == .Signature && inner != nil && inner.kind == .Signature
}

@(private)
is_global :: proc(c: ^Program, scope: ^Scope, used: Used_Members) -> bool {
	if used.expression == nil {
		return false
	}
	if _, is_name := used.expression.derived.(^ast.Ident); !is_name {
		return false
	}
	symbol := check_value(c, scope, used.expression).symbol
	return symbol != nil && symbol.kind == .Variable && (symbol.scope == nil || symbol.scope.kind == .File)
}

@(private)
find_name :: proc(c: ^Program, start: ^Scope, name: string, offset: int) -> ^Symbol {
	if name == "" || name == "_" {
		return nil
	}
	is_outside, sees_all := false, false
	inner: ^Scope
	for scope := start; scope != nil; inner, scope = scope, scope.parent {
		if scope.kind == .File {
			return find_from_file(c, scope.file, name)
		}
		if found := find_in_scope(c, scope, name, -1 if sees_all else offset, is_outside || encloses_signature(scope, inner)); found != nil {
			return found
		}
		is_outside ||= leaves_procedure(scope, inner, offset)
		sees_all = scope.kind == .Attributes
	}
	return nil
}

@(private)
find_from_file :: proc(c: ^Program, file: ^Package_File, name: string) -> ^Symbol {
	if found := find_file_symbol(c, file, name); found != nil {
		return found
	}
	if found := find_package_symbol(c, file.package_, name); found != nil {
		return found
	}
	return find_universal(c, name)
}

@(private)
scope_of_path :: proc(file: ^Package_File, path: []^ast.Node) -> ^Scope {
	#reverse for node, i in path {
		if scope := scope_of_node(file, node); scope != nil && !is_subject_of_switch(path[i:]) {
			return scope
		}
	}
	return file.scope
}

@(private = "file")
is_subject_of_switch :: proc(path: []^ast.Node) -> bool {
	tag, is_tag := path[0].derived.(^ast.Assign_Stmt)
	return is_tag && tag.op.kind == .In && len(path) > 1 && len(tag.rhs) > 0 && path[1] == tag.rhs[0]
}

@(private)
scope_of_node :: proc(file: ^Package_File, node: ^ast.Node) -> ^Scope {
	if literal, is_procedure := node.derived.(^ast.Proc_Lit); is_procedure {
		return file.package_.scopes[literal.type]
	}
	return file.package_.scopes[node]
}

@(private)
file_of :: proc(scope: ^Scope) -> ^syntax.File {
	return scope.file.file
}
