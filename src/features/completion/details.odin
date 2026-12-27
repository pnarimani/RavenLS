package completion

import "../../documentation"
import "../../lsp"
import "../../request"
import "../../sema"
import "../../syntax"
import "../../trace"
import "../../workspace"
import "core:encoding/json"
import "core:odin/ast"
import "core:strconv"
import "core:strings"

@(private = "file")
MAX_DETAIL_LENGTH :: 200

@(private = "file")
MAX_MOVED_NAMES :: 32

@(private)
type_text :: proc(c: ^Completer, type: ^sema.Type) -> string {
	return sema.text_of_type(c.session, type)
}

@(private)
is_nameable :: proc(type: ^sema.Type) -> bool {
	if !sema.is_known(type) {
		return false
	}
	pointer, is_pointer := type.variant.(sema.Pointer)
	return !is_pointer || is_nameable(pointer.element)
}

@(private)
type_in_code :: proc(c: ^Completer, type: ^sema.Type) -> string {
	#partial switch variant in type.variant {
	case sema.Pointer:
		return strings.concatenate({"^", type_in_code(c, variant.element)})
	case sema.Named:
		symbol := variant.symbol
		if symbol == nil || symbol.package_ == nil || symbol.package_.directory == workspace.directory_of(c.ctx.file.path) {
			break
		}
		find_visible_names(c)
		package_name := workspace.folder_name_of(symbol.package_.directory)
		if package_name == "" {
			site := sema.package_site(c.session, symbol.package_) or_else {}
			package_name = site.file.text[site.start:site.end] if site.file != nil else ""
		}
		for visible in c.visible {
			if visible.symbol.kind == .Import && visible.symbol.imported == symbol.package_ {
				package_name = visible.symbol.name
			}
		}
		return strings.concatenate({package_name, ".", type_text(c, type)})
	}
	return type_text(c, type)
}

@(private)
describe :: proc(c: ^Completer, item: ^lsp.Completion_Item, symbol: ^sema.Symbol) {
	support := &c.ctx.client.capabilities.text_document.completion.completion_item
	detail := detail_of(c, symbol)
	item.detail = detail
	if support.label_details && strings.has_prefix(detail, "proc") && symbol.kind == .Procedure {
		item.label_details = lsp.Completion_Label_Details{detail = detail[len("proc"):]}
	}
	if is_deprecated(symbol) {
		mark_deprecated(c, item)
	}
	if site, has_site := sema.declaration_of(c.session, symbol); has_site {
		item.data = origin_of(site.start, site.file.text[site.start:site.end], site.file.path)
	}
}

@(private)
describe_declaration :: proc(c: ^Completer, item: ^lsp.Completion_Item, candidate: ^Candidate) {
	declaration := candidate.declaration
	support := &c.ctx.client.capabilities.text_document.completion.completion_item
	detail := declaration.signature if declaration.signature != "" else declaration.type
	switch {
	case support.label_details:
		is_procedure := strings.has_prefix(detail, "proc")
		item.label_details = lsp.Completion_Label_Details{detail[len("proc"):] if is_procedure else "", candidate.detail}
		item.detail = detail
	case detail == "":
		item.detail = strings.concatenate({"from ", candidate.detail})
	case:
		item.detail = strings.concatenate({detail, " from ", candidate.detail})
	}
	if .Deprecated in declaration.flags {
		mark_deprecated(c, item)
	}
	item.data = origin_of(declaration.name_start, declaration.name, declaration.path)
}

@(private)
is_deprecated :: proc(symbol: ^sema.Symbol) -> bool {
	_, is_set := sema.attribute_of(symbol, "deprecated")
	return is_set
}

@(private)
mark_deprecated :: proc(c: ^Completer, item: ^lsp.Completion_Item) {
	@(static, rodata)
	TAGS := []lsp.Completion_Item_Tag{.Deprecated}
	support := &c.ctx.client.capabilities.text_document.completion.completion_item
	if len(support.tags.value_set) > 0 {
		item.tags = TAGS
	} else if support.deprecated {
		item.is_deprecated = true
	}
}

@(private = "file")
detail_of :: proc(c: ^Completer, symbol: ^sema.Symbol) -> string {
	type := sema.type_of(c.session, symbol)
	switch symbol.kind {
	case .Import:
		if node, is_import := symbol.node.derived.(^ast.Import_Decl); is_import {
			return strings.clone(strings.trim(node.relpath.text, "\"`"))
		}
	case .Type:
		return text_of_type_kind(c, symbol, type)
	case .Procedure:
		if signature, has_signature := sema.signature_of(c.session, type); has_signature {
			return signature.text
		}
	case .Group:
		if value := value_of(symbol); value != nil {
			return shortened(symbol.file.text[value.pos.offset:value.end.offset])
		}
	case .Constant:
		if text := sema.text_of_value(symbol.value); text != "" {
			return shortened(text)
		}
		return sema.shown_text_of_type(c.session, type)
	case .Variable, .Parameter, .Field, .Asm:
		return sema.shown_text_of_type(c.session, type)
	case .Invalid, .Builtin, .Library, .Nil, .Label:
	}
	return ""
}

@(private = "file")
text_of_type_kind :: proc(c: ^Completer, symbol: ^sema.Symbol, type: ^sema.Type) -> string {
	base := sema.base_type(type)
	if base == nil {
		return ""
	}
	#partial switch _ in base.variant {
	case sema.Struct:
		return "struct"
	case sema.Union:
		return "union"
	case sema.Enum:
		return "enum"
	case sema.Bit_Field:
		return "bit_field"
	}
	if symbol.node == nil {
		return ""
	}
	return shortened(sema.text_of_definition(c.session, type))
}

@(private = "file")
value_of :: proc(symbol: ^sema.Symbol) -> ^ast.Expr {
	if symbol.node == nil {
		return nil
	}
	node, is_declared := symbol.node.derived.(^ast.Value_Decl)
	return node.values[symbol.index] if is_declared && symbol.index < len(node.values) else nil
}

@(private = "file")
shortened :: proc(text: string) -> string {
	if len(text) <= MAX_DETAIL_LENGTH && strings.index_byte(text, '\n') < 0 {
		return text
	}
	words := strings.fields(text, context.temp_allocator)
	line := strings.join(words, " ")
	if len(line) <= MAX_DETAIL_LENGTH {
		return line
	}
	end := MAX_DETAIL_LENGTH
	for end > 0 && line[end] & 0xc0 == 0x80 {
		end -= 1
	}
	return strings.concatenate({line[:end], "..."})
}

@(private = "file")
origin_of :: proc(offset: int, name, path: string) -> json.String {
	start, length: [20]byte
	return json.String(strings.concatenate({strconv.write_int(start[:], i64(offset), 10), ":", strconv.write_int(length[:], i64(len(name)), 10), ":", name, path}))
}

@(private = "file")
symbol_from :: proc(ctx: ^request.Context, origin: string) -> ^sema.Symbol {
	digits, _, rest := strings.partition(origin, ":")
	offset := strconv.parse_int(digits, 10) or_else -1
	digits, _, rest = strings.partition(rest, ":")
	length := strconv.parse_int(digits, 10) or_else 0
	if offset < 0 || length <= 0 || length >= len(rest) {
		return nil
	}
	name := rest[:length]
	file := request.file_at(ctx, rest[length:])
	if file == nil {
		return nil
	}
	offset = min(offset, len(file.text))
	before, after := min(offset + length - 1, len(file.text)), offset
	if strings.has_prefix(file.text[offset:], name) {
		if symbol := declared_at(ctx, file, offset, length); symbol != nil {
			return symbol
		}
		after += length
	}
	for _ in 0 ..< MAX_MOVED_NAMES {
		previous := strings.last_index(file.text[:before], name)
		next := strings.index(file.text[after:], name)
		if previous < 0 && next < 0 {
			break
		}
		place := previous
		if previous < 0 || next >= 0 && after + next - offset < offset - previous {
			place = after + next
			after = place + length
		} else {
			before = previous
		}
		if symbol := declared_at(ctx, file, place, length); symbol != nil {
			return symbol
		}
	}
	return nil
}

@(private = "file")
declared_at :: proc(ctx: ^request.Context, file: ^syntax.File, offset, length: int) -> ^sema.Symbol {
	symbol := sema.symbol_at(&ctx.resolver, file, offset)
	site, has_site := sema.declaration_of(&ctx.resolver, symbol)
	return symbol if has_site && site.file == file && site.start == offset && site.end == offset + length else nil
}

@(private)
resolve :: proc(ctx: ^request.Context, item: lsp.Completion_Item) -> lsp.Completion_Item {
	trace.zone("completion: resolve")
	item := item
	symbol := symbol_from(ctx, item.data.(json.String) or_else "")
	if symbol == nil {
		return item
	}
	text: string
	if symbol.kind == .Import {
		text = documentation.comment_of_package(&ctx.resolver, symbol.imported, context.temp_allocator)
	} else {
		text = documentation.comment_of(symbol, context.temp_allocator)
	}
	if text != "" {
		markup := documentation.preferred_markup(ctx.client.capabilities.text_document.completion.completion_item.documentation_format)
		item.documentation = lsp.Markup_Content{markup, documentation.render(text, markup)}
	}
	return item
}
