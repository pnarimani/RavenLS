# Architecture

## Packages
A package may import only the packages listed next to it, plus `base` and `core`.

| Package | Responsibility | May import |
| --- | --- | --- |
| `src/text` | Edit buffers, line tables, positions in UTF-8 and UTF-16, applying edits | |
| `src/cancellation` | The token that tells running work to stop | |
| `src/arenas` | Pool of recycled arenas | |
| `src/threads` | Threads with a fixed stack size and an urgency | |
| `src/tasks` | Worker pool with an interactive, a slow and a background lane | `cancellation`, `threads` |
| `src/lsp` | Message framing, JSON-RPC, one file of protocol types per feature | `text` |
| `src/syntax` | Immutable file versions, lazy parsing, nodes at an offset | `arenas`, `text`, `syntax/parser` |
| `src/syntax/parser` | Altered copy of `core:odin/parser` that produces the same `core:odin/ast` | |
| `src/format` | The formatter: finds the edits for a file, a selection or a typed character, and checks them | `syntax/parser` |
| `src/workspace` | Config, Odin root, collections, targets, package listing, disk files, reading in bulk | `arenas`, `cancellation`, `format`, `syntax` |
| `src/index` | The immutable symbol index: reading declarations from a file, versions, queries | `arenas`, `cancellation`, `syntax`, `text`, `workspace` |
| `src/snapshot` | The `View`: settings, open files, disk files, listings and index at one moment | `index`, `syntax`, `workspace` |
| `src/sema` | The resolver: a session per request and a cache shared by all of them | `arenas`, `cancellation`, `index`, `snapshot`, `syntax`, `workspace` |
| `src/request` | What a handler sees: the context, method and provider registration | everything above, except `arenas`, `tasks` and `threads` |
| `src/features/<name>` | One editor feature | everything above, except `arenas`, `tasks` and `threads` |
| `src/features` | The table of all features | `request`, `features/<name>` |
| `src/service` | The contract of a background service | `arenas`, `cancellation`, `index`, `lsp`, `snapshot`, `syntax`, `threads`, `workspace` |
| `src/services/<name>` | One background service | `service` and what it may import |
| `src/services` | The table of all services | `service`, `services/<name>` |
| `src/server` | Threads, lifecycle, document sync, running requests and services | everything above, except `features` and `services` |
| `src` | The executable | `features`, `services`, `server` |

Features and services never import each other or `server`. A feature sees the work of a service through the view.

## Threads
- The **reader** copies each message into an arena and puts it in the inbox. It never looks inside.
- The **owner** is the only thread that touches `Server.state`: documents, settings, the current view. It must never wait for a worker or do slow work.
- **Workers** run handlers on a `View`, an immutable snapshot of the settings, open files, listings and index. An edit creates a new view, and old requests keep theirs.
- Slow requests take at most half of the workers, and slow requests and background work together always leave one worker for quick requests. Register references, rename, workspace symbols and the like with `speed = .Slow`.
- Tasks must not start threads or wait for other tasks.
- On macOS, the owner, the reader and workers with quick requests run at the user-interactive quality of service. Slow requests run one class lower, and background work at utility. Only the index asks for the class of slow requests: its build because search and auto import are empty until then, and its updates because completion needs the names that were just typed. A task that needs this passes the urgency when it is submitted. If it raised itself, it would first wait for a core at the low class. Waiting workers are always at the highest class so that they wake up quickly. Use `src/threads`, because macOS ignores these classes for threads made by `core:thread`.
- A handler runs on one worker. Long loops should call `request.is_cancelled` and return early; the server discards the result.
- An edit cancels running requests about that file with `ContentModified`. Register a method with `stale = .Answer` to opt out.

## Memory
| Memory | Owner | Lives until |
| --- | --- | --- |
| Message, handler allocations, response | The request's arena, which is `context.allocator` in a handler | The response is written |
| `syntax.File`: text, line table, AST | Reference count | The last view, request or cache releases it |
| `workspace.Settings` | Reference count | The last view releases it |
| `snapshot.View` | Reference count | The next edit, once running requests finish |
| `index.Snapshot` | Reference count | A newer one is published and the last view releases it |
| `index.Segment` | Reference count | The last snapshot that shares it is released |
| Disk files in `workspace.Sources` | Least-recently-used cache, 96 MB of arenas including trees | Evicted, or changed on disk |
| `workspace.Listings` | Reference count | A document opens or closes, a file or the configuration changes |
| `sema` scopes | Least-recently-used cache, and the sessions that use them | Evicted, once the sessions end |
| Files in a `workspace.Bulk_Reader` | The callback | The callback returns |
| Edit buffers | The owner thread | The document closes |

Handlers free nothing. Files from `ctx.file` and `request.file_at` stay valid until the handler returns.
A file in a `request.visit_files` callback is only valid inside the callback: clone the strings that you keep. `request.location_of` already does.
Anything that must live longer needs its own memory and must hold a reference with `syntax.retain`.

`File.id` never repeats while the server runs. It is the only valid cache key for anything derived from a file:
addresses are recycled, and a path or version number can come back with different content.

`make asan` poisons released arenas and keeps them out of use for a while, so reading a released file or message is reported.
A pool that several threads use needs an allocator that is safe for threads, never `context.temp_allocator`.

## Files
- Every path in the server is canonical: links are resolved, so a file has one path however it is reached. URIs sent to the editor use the workspace folder as the editor spelled it.
- `request.file_at(ctx, path)` returns one file, open or from disk, and keeps it until the handler returns. Use it for a few files.
- `request.visit_files(ctx, paths, &data, visit)` visits any number of files and releases each one after its callback. It returns `false` when the request was cancelled.
- `request.package_files(ctx, directory)` lists a package for the current target, unsaved new files included. The listing is cached.
- `ctx.files` owns the files of a request. A file that is held keeps its version until the request ends, for `file_at`, `visit_files` and the resolver alike. A file that was only visited may be newer on the next visit.
- Disk files are checked for a new size, time or inode whenever they are used, even if no change was reported.
- `workspace.Bulk_Reader` is for background work over whole collections. It has its own arenas, which are freed with the reader, and lets few large files in at once.

- `syntax.outline(file)` parses without procedure bodies and table contents, at half the time and memory. It fills the same tree as `syntax.tree`, so use it only for a file that nobody else holds.

## Finding names in all code
`ctx.view.index` knows every top-level declaration for the current target in the workspace and all collections. It is nil for a moment after the start, then holds the workspace, and is complete when `is_complete` is true.
Queries never touch the disk. The strings they return live as long as the view, so a handler can put them into its answer.

| Query | Answers |
| --- | --- |
| `index.search(snapshot, {text, limit, ...}, &ctx.cancellation)` | The best fuzzy matches, best first. `strings.up` only looks into packages whose name, last folder or import path starts with `strings`. An empty text lists the workspace |
| `index.exported(snapshot, {name, is_prefix, from, limit, leaves_out_builtin})` | Declarations with this name, or starting with it in any case, in every package |
| `index.packages(snapshot, prefix)` | Packages whose import path, name or last folder starts with the prefix |
| `index.find_package(snapshot, directory)` | One package |
| `index.declarations_in_package(snapshot, directory)` | Everything a package declares, private names included |
| `index.procedures_accepting(snapshot, {type, name_prefix, from, limit}, &ctx.cancellation)` | Procedures and procedure groups that take the type first |
| `snapshot.files_mentioning(ctx.view, name)` | Workspace files that may contain a word, and `is_complete`. Files without it are never needed; a few extra files are possible |

- `files_mentioning` reads open files from the view, so it knows the last keystroke. As long as `is_complete` is false, files are missing: a rename must be refused with an error then, and usages are only a part. Do not call `index.files_mentioning`, which only knows the text of the last update.
- `from` is the path of the asking file. Private names are only returned where they are visible, so without `from` there are none. `search` returns them unless `leaves_out_private` is set.
- A `Declaration` has the name, kind, flags, one-line signature, package, path and offsets. `index.name_range` gives its range in the client's encoding, and `workspace.uri_in_editor(ctx.view.sources.aliases, path)` the URI.
- `pkg.import_path` is what an `import` needs, such as `core:encoding/json`, or `engine:.` for the root of a collection. It is empty for a workspace package outside of every collection, which needs a relative path.
- `pkg.import_name` is the name that code uses after the import: `json`, although the file says `package encoding_json`. It is empty if the folder is no valid name, and the import must then give one.
- `pkg.is_for_target` is false if all files of the package are for other targets, such as `core:sys/windows` on macOS. Do not offer to import it.
- The flag `Conditional` marks a name behind a `when` that only the compiler can decide. `Builtin` marks names that need no import; auto import sets `leaves_out_builtin`. The names in `base:intrinsics` need one and are not marked. `Renames` marks another name for `type`.
- The index follows unsaved text within milliseconds, but a request may still see the version before the last keystroke. Take the open file itself from `ctx.file`.

### How types are written
`Declaration.type` is the first parameter of a procedure, what a type stands for, or the written type of a variable or constant. It is empty if only the compiler can tell. Equal types always have equal text:

| Type | Text |
| --- | --- |
| Predeclared | `int`, `string`, `rawptr`, `Maybe(T)`; `byte` is `u8`. A package that declares its own `int`, such as `core:c`, has it as a named type |
| Named | `"/odin/core/strings".Builder`, with the canonical directory of the package that declares it |
| Named and generic | `"/work/game".Pool(int,4)` |
| Pointers | `^T`, `[^]T` |
| Arrays | `[]T`, `[3]T` with a decimal length, `[dynamic]T`, `[dynamic;8]T`, `#soa[]T`, `#simd[4]T` |
| Others | `map[K]V`, `matrix[4,4]f32`, `bit_set[T]`, `proc`, `typeid`, `any`, and `struct`, `union`, `enum` or `bit_field` without contents |
| Anything generic | `$`, also for a length that is not a plain number: `^[dynamic]$`, `map[$]$`, `[$]f32`. A specialization such as `$T/[]$E` is written as `[]$` |
| `#any_int` parameter | `#any_int` |
| Variadic parameter | The type of one element |

There are no spaces, and `distinct` is left out: it is the flag `Distinct` of the declaration.

To find fake methods, write the type of the value this way and pass it to `procedures_accepting`. The query itself also tries `&x`, `x^` and `x[:]`, other names of the type and of its parts, fields with `using` or `#subtype`, and the shape behind a `distinct` type for generic procedures. Other names of a procedure (`enqueue :: push_back`) are found too.
Each match tells the `adjustment` that the value needs, the type it `accepts`, and how well it fits: `Exact`, `Promoted` through a field, `Generic`, `Converted` or `Anything` for `any`.
- `Generic` matches are only candidates. The resolver has to check `where` clauses, repeated `$T`, and types without a name: the index only knows that something is a `proc` or a `struct`, not its parameters or fields.
- `Converted` means that the compiler converts the value silently: a pointer to `rawptr`, between `^T` and `[^]T`, and a value to `Maybe(T)` or a union with that variant.

### How it is stored
A `Snapshot` is a short list of `Segment`s, each with a set of hidden files. A segment is immutable and flat: every string is stored once and referred to by a 4-byte number, names are sorted, and a declaration takes 44 bytes.
An edit builds a segment for that file and hides the file in the segment that had it. Everything else is shared with the old version. Small segments of similar size are merged, so their number stays low.

`src/services/indexing` builds the index in segments of about 1 MB of code and publishes the workspace first. A package is never split over two segments. Changes wait until a running build or update is done, so an older result never replaces a newer one. A worker reads the changes and creates the next version; the owner only swaps the pointer. More than 128 changed files start a new build, which all workers share. New settings only cause a build if the roots or collections differ, or anything that decides a `when`: the target, the defines, and flags such as `-debug`.

If an edit makes a package declare its own `int`, or stop doing so, its other files keep their old reading until they change too.

## Adding a feature
1. Create `src/features/hover/hover.odin`:

```odin
package hover

import "../../lsp"
import "../../request"
import "../../syntax"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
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

Parameters with a `text_document` field make a document request: `ctx.file` is then never nil, because the server answers `InvalidParams` if the document is missing.

### Completions and code actions
Several features share these requests, so they register providers instead of methods:

```odin
FEATURE := request.Feature {
	completion   = {complete = complete_members, trigger_characters = {"."}},
	code_actions = {offer = offer_imports, kinds = {lsp.QUICK_FIX}},
}
```

The server merges results and capabilities. A provider that fails loses only its own results. A merged list of more than 2,000 items is cut to the first ones by `sort_text` and marked incomplete.
Code actions whose kind the editor did not ask for are filtered out.
A completion provider must filter by the prefix typed before the cursor before it returns. Otherwise the cut can remove the item the user is typing.

Expensive details belong in the provider's `resolve` procedure. The server remembers which provider made an item and calls that one's `resolve`, with `data` exactly as the provider set it.
Resolve requests name no document, so `ctx.file` is nil: put the path into `data` and use `request.file_at`. Without a `resolve` procedure, the item comes back unchanged.

A method registered twice stops the server at startup, and so does registering one of these four shared methods directly.

### Resolving names
`&ctx.resolver` is the `sema.Session` of the request. It reads files with `snapshot.hold_file(session.files, path)` or `snapshot.visit_file`, never from `workspace.Sources`, so it sees the same versions as the handler.
It holds everything it uses until the request ends and shares results through `sema.Cache`, whose keys are file ids.

## Adding a background service
Create `src/services/<name>/<name>.odin` with a `SERVICE`, and add it to `ALL` in `src/services/services.odin`. All callbacks except `start` and `stop` are optional.

| Callback | Called when |
| --- | --- |
| `start(host) -> rawptr` | The server was initialized. The result is passed to the other callbacks |
| `settings_changed(service, owner, settings)` | Right after `start`, and when the configuration changes |
| `document_changed(service, owner, file)` | A document was opened or edited. Fast typing is reported once |
| `document_saved(service, owner, file)` | A document was saved |
| `file_changed(service, owner, path)` | A file changed on disk, or a document closed |
| `stop(service)` | All work has ended. Free the state here |

Callbacks run on the owner thread and must return quickly. The `owner` argument gives access to the state and only exists there:
- `service.current_view(owner)` returns the current view. Retain it to use it in background work.
- `service.publish_index(owner, snapshot)` puts a new index into every later view. It takes over the caller's reference. Create the snapshot in `host.index_pool`, which outlives every service.

The host works on any thread:
- `service.submit(host, run, data, discard)` runs `run(data, stop)` in the background. Check `stop` with `cancellation.is_cancelled` in long loops. A last argument such as `.Requested` makes it more urgent than other background work.
- `service.post_to_owner(host, run, data, discard)` runs `run(data, owner)` on the owner thread.
- `service.notify(host, method, params)` sends a notification to the editor.

Exactly one of `run` and `discard` is called, and it has to free `data`. When the server stops, waiting work is discarded, `stop` is signalled, and posted calls that did not run are discarded.
`src/services/indexing` shows the whole cycle.
The compiler checks belong here too, in `src/services/<name>`. They run `odin check` in the background and send the diagnostics with `service.notify`.

## How the formatter works
`src/format` does not print a tree. It scans the words of a file and only changes the gaps between them, so comments and unusual code cannot get lost.
1. `lay_out` walks over the words once with a stack of open brackets. It finds the role of every word (`-` as a sign or an operator), the space before it and the indentation of its line.
2. `line_up` finds columns: words on neighbouring lines that started or ended at the same place although one of them has a wide gap. All members of a column move together.
3. `list_edits` compares each gap with the wanted one and creates the smallest edit.
4. `safety.odin` scans the result and compares it with the original. Declarations, or statements of a procedure, in which an optional word or a line break changed are parsed again, and their trees must be equal.

Locked words keep their gaps, and everything around them adapts. That is how selections, `format off` and declarations with errors work. Selections and typed characters only lay out the declarations around them.
The parser guesses missing braces from the indentation. Code that is only wrong because of such a guess is formatted if the result parses without errors.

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
- Checks reject unknown markers and empty expectations. Use `expect_no_definition`, `expect_no_references`, `expect_no_hover` and `expect_no_completions` when nothing should be found.
- A quick fix must have the kind `quickfix`, and a refactoring `refactor` or a kind below it.
- In-process servers start no background service. A test that needs one names it, and uses the small libraries in `tests/fixtures/odin` instead of the installed ones:

```odin
options := testkit.default_options()
options.services = {indexing.SERVICE}
options.odin_root = testkit.fixture_root(context.temp_allocator)
client := testkit.start_in_process_server(t, files, options)
```

- `includes` and `excludes` check completion labels exactly. `expect_hover` checks for contained text.
- `expect_formatting` formats the selection `<sel|...|>` or, without one, the whole file, and then expects a second run to change nothing. `expect_formatting_after_typing` needs the cursor behind the typed text. Both reject edits that replace more than they change.
- A refactoring that takes a `name` must return the command `odinls.rename` with one `{textDocument, position}` argument. The kit then renames the new symbol as an editor would.

Run `make unit ONLY=unit_tests.some_test` for one test, `make test` for all three kinds, and `make all` to add sanitizers and benchmarks.

`make libraries` formats every file of base, core and vendor and prints how much changes and why. `make integration` does the same with every 16th file.

`make tsan` ignores races inside `posix.errno`, listed in `tests/tsan_suppressions.txt`: errno belongs to one thread, but its address is reused when threads end. It also leaves out tests that expect an assertion, because the test runner abandons their thread and that is reported as a leak.

`make bench` runs five rounds and prints them all. The median round must stay within the limit, so one busy moment does not fail the build and one lucky round does not pass it.

To add a benchmark, create one file in `bench` with a `Benchmark` constant, and add it to `ALL` in `bench/benchmarks.odin`. `Latency` measures many runs of one action, and `Memory` the peak of a fresh process.
