package request

import "../lsp"
import "core:encoding/json"
import "core:fmt"
import "core:strings"

@(private)
Offered :: struct {
	action:   lsp.Code_Action,
	provider: int,
}

@(private)
build_of :: proc(ctx: ^Context) -> string {
	settings := ctx.view.settings
	if settings.profile != "" {
		return fmt.aprintf("the %s profile", settings.profile)
	}
	return fmt.aprintf("the %s build", settings.target.name)
}

@(private)
agreed :: proc(ctx: ^Context, own, theirs: []Offered, build: string) -> []Offered {
	kept := make([dynamic]Offered)
	for offered in own {
		offered := offered
		other, is_shared := same_offer(theirs, offered)
		if !is_shared {
			continue
		}
		if _, is_refused := offered.action.disabled.?; !is_refused {
			reason, differs := other.action.disabled.?
			if !differs && !is_same_change(offered.action, other.action) {
				reason, differs = {strings.concatenate({build, " would change it differently"})}, true
			}
			if differs {
				if !ctx.client.capabilities.text_document.code_action.disabled_support {
					continue
				}
				offered.action.disabled = reason
				offered.action.edit = nil
				offered.action.command = nil
				offered.action.data = nil
			}
		}
		append(&kept, offered)
	}
	return kept[:]
}

@(private = "file")
same_offer :: proc(offers: []Offered, wanted: Offered) -> (found: Offered, ok: bool) {
	for offered in offers {
		if offered.provider == wanted.provider && offered.action.title == wanted.action.title && offered.action.kind == wanted.action.kind {
			return offered, true
		}
	}
	return
}

@(private)
is_same_change :: proc(first, second: lsp.Code_Action) -> bool {
	written :: proc(action: lsp.Code_Action) -> string {
		Change :: struct {
			edit:    Maybe(lsp.Workspace_Edit),
			command: Maybe(lsp.Command),
		}
		bytes, _ := json.marshal(Change{action.edit, action.command}, {sort_maps_by_key = true})
		return string(bytes)
	}
	return written(first) == written(second)
}
