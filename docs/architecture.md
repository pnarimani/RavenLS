# Architecture

## Packages
A package may import only the packages listed next to it, plus `base` and `core`.

| Package | Responsibility | May import |
| --- | --- | --- |
| `src/text` | Edit buffers, line tables, positions in UTF-8 and UTF-16, applying edits | |
| `src/arenas` | Pool of recycled arenas | |
| `src/tasks` | Worker pool with an interactive and a background lane | |
| `src/lsp` | Message framing, JSON-RPC, protocol types | `text` |
| `src/syntax` | Immutable file versions, lazy parsing, nodes at an offset | `arenas`, `text` |
| `src/workspace` | Config, Odin root, collections, targets, package listing, disk files, views | `arenas`, `syntax` |
| `src/request` | What a handler sees: the context, method registration, cancellation | `lsp`, `syntax`, `text`, `workspace` |
| `src/features/<name>` | One editor feature | everything above, except `arenas` and `tasks` |
| `src/features` | The table of all features | `request`, `features/<name>` |
| `src/server` | Threads, lifecycle, document sync, running requests | everything above, except `features` |
| `src` | The executable | `features`, `server` |

`src/index`, `src/sema` and `src/check` are reserved for the symbol index, the type resolver and compiler diagnostics.
They sit between `workspace` and `request`. Features never import each other or `server`.

## Threads
- The **reader** copies each message into an arena and puts it in the inbox. It never looks inside.
- The **owner** is the only thread that touches `Server.state`: documents, settings, the current view. It must never wait for a worker or do slow work.
- **Workers** run handlers on a `View`, an immutable snapshot of the settings and open files. An edit creates a new view, and old requests keep theirs.
- Background tasks never take the last worker, so requests always have one.
- A handler runs on one worker. Long loops should call `request.is_cancelled` and return early; the server discards the result.
- An edit cancels running requests about that file with `ContentModified`. Register a method with `stale = .Answer` to opt out.

## Memory
| Memory | Owner | Lives until |
| --- | --- | --- |
| Message, handler allocations, response | The request's arena, which is `context.allocator` in a handler | The response is written |
| `syntax.File`: text, line table, AST | Reference count | The last view, request or cache releases it |
| `workspace.Settings` | Reference count | The last view releases it |
| `workspace.View` | Reference count | The next edit, once running requests finish |
| Disk files in `workspace.Sources` | Least-recently-used cache, 4 MB of text | Evicted or changed on disk |
| Edit buffers | The owner thread | The document closes |

Handlers free nothing. Files from `ctx.file` and `request.file_at` stay valid until the handler returns.
Anything that must live longer needs its own memory and must hold a reference with `syntax.retain`.

## Adding a feature
1. Create `src/features/hover/hover.odin`:

```odin
package hover

import "../../lsp"
import "../../request"
import "../../syntax"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^request.Client) {
		capabilities.hover_provider = true
	},
}

@(private)
METHODS := []request.Method{request.method("textDocument/hover", show_name)}

@(private)
show_name :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> Maybe(lsp.Hover) {
	ident := syntax.ident_at(ctx.file, request.offset_at(ctx, params.position))
	if ident == nil {
		return nil
	}
	return lsp.Hover{contents = {lsp.PLAIN_TEXT, ident.name}}
}
```

2. Import it in `src/features/features.odin` and add `hover.FEATURE` to `ALL`.

Use `request.fail` to answer with an error, and `request.location_of` and `request.range_of` to build positions in the client's encoding.

## Writing a test
Tests live in `tests/unit`, `tests/integration` and `tests/e2e`. `kit.odin` in each makes the helpers available:

```odin
@(test)
definition_finds_a_procedure :: proc(t: ^testing.T) {
	expect_definition(t, `
package game

<def|heal|> :: proc() {}

main :: proc() { he<|>al() }
`)
}
```

- `=== path` starts a file. The file with the cursor or selection is opened in the editor; the others are only on disk.
- Every `expect_*` helper takes `t`, which starts an in-process server, or a `^Client` from `start_server`, which runs the real binary.
- `includes` and `excludes` check completion labels exactly. `expect_hover` checks for contained text.
- A refactoring that takes a `name` must return the command `odinls.rename` with one `{textDocument, position}` argument. The kit then renames the new symbol as an editor would.

Run `make unit ONLY=unit_tests.some_test` for one test, `make test` for all three kinds, and `make all` to add sanitizers and benchmarks.
