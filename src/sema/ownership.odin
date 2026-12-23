package sema

import "../syntax"
import "base:runtime"
import "core:fmt"
import "core:mem/virtual"
import "core:reflect"
import "core:slice"

CHECKS_OWNERSHIP :: #config(CHECKS_OWNERSHIP, ODIN_DEBUG)

@(private = "file")
Region :: struct {
	start, end: uintptr,
	owner:      ^Package,
}

@(private = "file")
Holding :: struct {
	data:   rawptr,
	type:   ^runtime.Type_Info,
	holder: ^Package,
}

@(private = "file")
Place :: struct {
	data: rawptr,
	type: typeid,
}

@(private = "file")
Inspection :: struct {
	regions:   []Region,
	reachable: map[[2]^Package]bool,
	seen:      map[Place]bool,
	waiting:   [dynamic]Holding,
	problem:   string,
}

@(private)
check_ownership :: proc(c: ^Program, loc := #caller_location) {
	problem := find_foreign_pointer(c)
	assert(problem == "", problem, loc)
}

@(private = "file")
find_foreign_pointer :: proc(c: ^Program) -> string {
	context.allocator = runtime.heap_allocator()
	inspection: Inspection
	regions := make([dynamic]Region)
	defer {
		delete(regions)
		delete(inspection.reachable)
		delete(inspection.seen)
		delete(inspection.waiting)
	}
	for _, package_ in c.packages {
		if !package_.is_loaded {
			continue
		}
		add_regions(&regions, package_.arena, package_)
		for file in package_.files {
			add_regions(&regions, file.file.arena, package_)
		}
		mark_reachable(&inspection, c, package_, package_)
	}
	add_regions(&regions, c.scratch.arena, &c.scratch)
	slice.sort_by(regions[:], proc(a, b: Region) -> bool {
		return a.start < b.start
	})
	inspection.regions = regions[:]
	for _, package_ in c.packages {
		if package_.is_loaded {
			hold_roots(&inspection, package_)
		}
	}
	for len(inspection.waiting) > 0 && inspection.problem == "" {
		inspect(&inspection, pop(&inspection.waiting))
	}
	return inspection.problem
}

@(private = "file")
add_regions :: proc(regions: ^[dynamic]Region, arena: ^virtual.Arena, owner: ^Package) {
	for block := arena.curr_block; block != nil; block = block.prev {
		start := uintptr(block.base)
		append(regions, Region{start, start + uintptr(block.committed), owner})
	}
}

@(private = "file")
mark_reachable :: proc(inspection: ^Inspection, c: ^Program, from, to: ^Package) {
	if to == nil || ([2]^Package{from, to}) in inspection.reachable {
		return
	}
	inspection.reachable[{from, to}] = true
	for dependency in to.dependencies {
		mark_reachable(inspection, c, from, dependency)
	}
	for universal in ([]^Package{c.runtime, c.builtin, c.intrinsics}) {
		mark_reachable(inspection, c, from, universal)
	}
}

@(private = "file")
hold_roots :: proc(inspection: ^Inspection, package_: ^Package) {
	hold :: proc(inspection: ^Inspection, package_: ^Package, pointer: ^$T) {
		follow(inspection, package_, pointer, type_info_of(T), 1)
	}
	for _, symbol in package_.names {
		hold(inspection, package_, symbol)
	}
	for _, finding in package_.memo {
		hold(inspection, package_, finding)
	}
	for _, scope in package_.scopes {
		hold(inspection, package_, scope)
	}
	for _, call in package_.calls {
		hold(inspection, package_, call)
	}
	for symbol, instances in package_.instances {
		hold(inspection, package_, symbol)
		for instance in instances {
			hold(inspection, package_, instance)
		}
	}
	for &file in package_.files {
		hold(inspection, package_, file.scope)
		for symbol in file.symbols {
			hold(inspection, package_, symbol)
		}
	}
}

@(private = "file")
follow :: proc(inspection: ^Inspection, holder: ^Package, data: rawptr, type: ^runtime.Type_Info, count: int) {
	if data == nil || count == 0 || inspection.problem != "" {
		return
	}
	owner := owner_of(inspection, data)
	if owner == nil {
		return
	}
	if ([2]^Package{holder, owner}) not_in inspection.reachable {
		inspection.problem = fmt.tprintf("%s keeps a %v that belongs to %s", holder.directory, type, owner.directory)
		return
	}
	if is_boundary(type) {
		return
	}
	for i in 0 ..< count {
		element := rawptr(uintptr(data) + uintptr(i * type.size))
		place := Place{element, type.id}
		if place not_in inspection.seen {
			inspection.seen[place] = true
			append(&inspection.waiting, Holding{element, type, owner})
		}
	}
}

@(private = "file")
owner_of :: proc(inspection: ^Inspection, data: rawptr) -> ^Package {
	address := uintptr(data)
	low, high := 0, len(inspection.regions)
	for low < high {
		middle := (low + high) / 2
		if inspection.regions[middle].end <= address {
			low = middle + 1
		} else {
			high = middle
		}
	}
	if low < len(inspection.regions) && inspection.regions[low].start <= address {
		return inspection.regions[low].owner
	}
	return nil
}

@(private = "file")
is_boundary :: proc(type: ^runtime.Type_Info) -> bool {
	switch type.id {
	case Package, Package_File, Program, Declaration_Table, syntax.File:
		return true
	}
	named, is_named := type.variant.(^runtime.Type_Info_Named)
	return is_named && named.pkg == "ast"
}

@(private = "file")
inspect :: proc(inspection: ^Inspection, holding: Holding) {
	base := runtime.type_info_base(holding.type)
	#partial switch variant in base.variant {
	case ^runtime.Type_Info_Pointer:
		if variant.elem != nil {
			follow(inspection, holding.holder, (^rawptr)(holding.data)^, variant.elem, 1)
		}
	case ^runtime.Type_Info_Slice:
		raw := (^runtime.Raw_Slice)(holding.data)^
		follow(inspection, holding.holder, raw.data, variant.elem, raw.len)
	case ^runtime.Type_Info_Dynamic_Array:
		raw := (^runtime.Raw_Dynamic_Array)(holding.data)^
		follow(inspection, holding.holder, raw.data, variant.elem, raw.len)
	case ^runtime.Type_Info_String:
		raw := (^runtime.Raw_String)(holding.data)^
		follow(inspection, holding.holder, raw.data, type_info_of(u8), min(raw.len, 1))
	case ^runtime.Type_Info_Struct:
		for i in 0 ..< int(variant.field_count) {
			inspect(inspection, {rawptr(uintptr(holding.data) + variant.offsets[i]), variant.types[i], holding.holder})
		}
	case ^runtime.Type_Info_Union:
		if id := reflect.union_variant_typeid(any{holding.data, holding.type.id}); id != nil {
			inspect(inspection, {holding.data, type_info_of(id), holding.holder})
		}
	}
}
