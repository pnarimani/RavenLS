package sema

import "../syntax"
import "core:odin/ast"

type_sites :: proc(session: ^Session, type: ^Type, allocator := context.allocator) -> []Site {
	sites := make([dynamic]Site, allocator)
	add_type_sites(session, type, &sites, 0)
	return sites[:]
}

@(private = "file")
MAX_NESTING :: 16

@(private = "file")
add_type_sites :: proc(session: ^Session, type: ^Type, sites: ^[dynamic]Site, depth: int) {
	if type == nil || depth > MAX_NESTING {
		return
	}
	next := depth + 1
	#partial switch variant in type.variant {
	case Named:
		symbol := variant.origin if variant.origin != nil else variant.symbol
		if symbol == nil || symbol.ident == nil {
			return
		}
		if is_visible_everywhere(symbol) {
			count := len(sites)
			for argument in variant.arguments {
				add_type_sites(session, argument.type, sites, next)
			}
			if len(sites) > count {
				return
			}
		}
		add_site(sites, {symbol.file, symbol.ident.pos.offset, symbol.ident.end.offset})
	case Pointer:
		add_type_sites(session, variant.element, sites, next)
	case Multi_Pointer:
		add_type_sites(session, variant.element, sites, next)
	case Soa_Pointer:
		add_type_sites(session, variant.element, sites, next)
	case Array:
		add_type_sites(session, variant.element, sites, next)
	case Enumerated_Array:
		add_type_sites(session, variant.element, sites, next)
	case Slice:
		add_type_sites(session, variant.element, sites, next)
	case Dynamic_Array:
		add_type_sites(session, variant.element, sites, next)
	case Fixed_Dynamic_Array:
		add_type_sites(session, variant.element, sites, next)
	case Soa:
		add_type_sites(session, variant.element, sites, next)
	case Matrix:
		add_type_sites(session, variant.element, sites, next)
	case Bit_Set:
		add_type_sites(session, variant.element, sites, next)
	case Map:
		add_type_sites(session, variant.key, sites, next)
		add_type_sites(session, variant.value, sites, next)
	case Procedure:
		for result in variant.results {
			add_type_sites(session, type_of(session, result), sites, next)
		}
	case Tuple:
		for element in variant.types {
			add_type_sites(session, element, sites, next)
		}
	case Struct:
		if variant.node != nil && variant.scope != nil {
			start := variant.node.pos.offset
			add_site(sites, {file_of(variant.scope), start, start + len("struct")})
		}
	case Union:
		if variant.node != nil && variant.scope != nil {
			start := variant.node.pos.offset
			add_site(sites, {file_of(variant.scope), start, start + len("union")})
		}
	}
}

@(private = "file")
is_visible_everywhere :: proc(symbol: ^Symbol) -> bool {
	declaration, is_declaration := symbol.node.derived.(^ast.Value_Decl)
	return is_declaration && syntax.has_attribute(declaration.attributes[:], "builtin")
}

@(private = "file")
add_site :: proc(sites: ^[dynamic]Site, site: Site) {
	for known in sites {
		if known.file == site.file && known.start == site.start {
			return
		}
	}
	append(sites, site)
}
