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
| `src/workspace` | Config, Odin root, collections, targets, package listing, disk files, reading in bulk | `arenas`, `cancellation`, `syntax` |
| `src/index` | The immutable symbol index: reading declarations from a file, versions, queries | `arenas`, `cancellation`, `syntax`, `text`, `workspace` |
| `src/snapshot` | The `View`: settings, open files, disk files, listings and index at one moment | `index`, `syntax`, `workspace` |
| `src/sema` | The resolver: a session per request and a cache shared by all of them | `arenas`, `cancellation`, `index`, `snapshot`, `syntax`, `workspace` |
| `src/request` | What a handler sees: the context, method and provider registration | everything above, except `arenas`, `tasks` and `threads` |
| `src/usages` | Every usage of a name, what the code does with it, and whether a new name fits | everything above, except `tasks` and `threads` |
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
| Disk files in `workspace.Sources` | Least-recently-used cache, 64 MB of arenas including trees | Evicted, or changed on disk. Files that something else holds are never evicted: it would free nothing |
| `workspace.Listings` | Reference count | A document opens or closes, a file or the configuration changes |
| `sema` declaration tables | Least-recently-used cache of 16 MB, and the programs that use them | Evicted, once no program uses them |
| `sema` programs: symbols, types, resolved code | The session, and two idle ones in the cache. Each keeps what its last request used, and other packages up to 128 MB with their files. Resolved code alone, with the bodies that were parsed for it, may take a fifth of that. A request that needs room gives up idle programs, then packages that it does not use. Idle programs share one budget, in which a file that several hold counts once | A file or dependency changes, the settings change, or the budget is exceeded |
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
- `ctx.files` owns the files of a request. A file that is held keeps its version until the request ends or calls `sema.trim`, for `file_at`, `visit_files` and the resolver alike. A file that was only visited may be newer on the next visit.
- Disk files are checked for a new size, time or inode whenever they are used, even if no change was reported.
- `workspace.Bulk_Reader` is for background work over whole collections. It has its own arenas, which are freed with the reader, and lets few large files in at once.

- `syntax.outline(file)` parses without procedure bodies and table contents, at half the time and memory. It fills the same tree as `syntax.tree`, so use it only for a file that nobody else holds.
- Files from disk have the bodies of their procedures left out, because most of them are never looked at. `syntax.tree` then ends at an empty block, and `syntax.errors` knows nothing about the body. Walk such a file with `syntax.walk_with_bodies`, or ask for one body with `syntax.parse_body`. `syntax.path_at` does so itself. Open documents are always complete. A body that never ends is parsed at once, so it cannot hide what follows. After heavier damage the two ways of parsing can still disagree about what is at the top level: of 4,500 library files with up to four random edits, 67 lost a name until they were opened.
- `parse_body` never changes the file. Its nodes live in memory of the caller: the resolver keeps them with the package they belong to, and `syntax.PARSE_AGAIN` puts them into `context.allocator`.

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
`&ctx.resolver` is the `sema.Session` of the request. Every question takes it first:

| Question | Procedure |
| --- | --- |
| What does the name under the cursor mean? | `symbol_at(session, file, offset) -> ^Symbol`, nil if nothing |
| Which symbols can it mean, if a call is ambiguous? | `meanings_at(session, file, offset) -> []^Symbol` |
| Where is it declared? | `declaration_of(session, symbol) -> (Site, ok)`, `package_site(session, package)` |
| Of what type is a symbol, or the code in a range? | `type_of(session, symbol)`, `type_between(session, file, start, end)` |
| Which constant is it? | `value_between(session, file, start, end)`, or `symbol.value` |
| Which type is expected at the cursor? | `expected_type_at(session, file, offset)`, nil if any type is fine |
| Which names are visible, and why? | `visible_names(session, file, offset) -> []Visible_Name` |
| What can follow a dot? | `members_of(session, type) -> []Member`, whose `path` lists the `using` fields on the way |
| What does a package export? | `names_in_package(session, package)`, with `symbol.imported` or `package_in(session, directory)` |
| Which procedures can this call mean? | `call_at(session, file, offset) -> Call` |
| What does every name in a file mean? | `names_in(session, file) -> []Name` |
| How is a type or value written? | `text_of_type`, `text_of_definition`, `text_of_value` |
| How is a procedure called? | `signature_of(session, type) -> (Signature, ok)`: the text with names and default values, and where each parameter stands in it. `candidate.type` works too |
| How can I find a symbol again later? | `target_of(session, symbol) -> (Target, ok)`, `find_target(session, target)`, `is_target(session, symbol, target)` |

- Results are allocated in `context.allocator`. Symbols and types belong to the session: use them until the handler returns, never store them.
- A nil symbol or type means "not known". Half-typed code gives such holes, and so does a cancelled request.
- `call.outcome` tells whether the compiler would choose `candidates[0]` (`.Selected`), several fit equally well (`.Ambiguous`) or none fits (`.None`). `candidates` always starts with the best fit.
- A request that reads many files must call `sema.trim(session)` after each of them. Everything a session has read stays in memory until then: all of core takes 1.7 GB without it, and 272 MB with it.
- After `trim`, no symbol, type, `Site` or file from `hold_file` may be used, except open documents. Keep a `Target`, which is a path and an offset, and ask `is_target` whether a new symbol is the same one.
- Prefer `names_in` over many calls of `symbol_at` in one file.

A session borrows a `Program` from `sema.Cache` when the first question is asked, so no two requests share one. A program loads packages on demand and remembers every answer.
The next request keeps what is still valid: a package is dropped when one of its files has another id, or when a package it depends on was dropped.
Tables of the declarations in each file are shared by all programs.

- Libraries that have no open file are only checked for changes every five seconds (`cache.library_interval`), and at once when a changed file in them is reported. Packages of the project are checked for every request.
- Everything a program remembers belongs to a package, `c.owner`, and dies with it. A package may only point to its own memory and to packages it depends on. Set `c.owner` before you allocate something that is remembered. Debug builds walk all remembered things after each request and stop at the first one that breaks the rule.
- An answer that was cut off is never remembered, whether the request was cancelled, took too many steps (`MAX_STEPS`) or nested too deeply (`MAX_DEPTH`). Constants and types that refer to each other in long chains are resolved from the far end instead.

The resolver reads files with `snapshot.hold_file(session.files, path)`, never from `workspace.Sources`, so it sees the same versions as the handler.

### Finding usages and changing names
`src/usages` finds every usage of a name. Find usages and rename are thin layers over it, and refactorings should be too:

```odin
search: usages.Search
usages.begin(&search, ctx)
defer usages.end(&search)
subject := usages.subject_at(&search, ctx.file, offset) or_return
completed := usages.visit(&search, &subject, &data, proc(usage: ^usages.Usage, data: ^Data) {
	...
})
```

- A `Subject` is one name with all of its declarations: a name that several targets declare, in files or in the branches of a `when`, counts as one. `subject_at` with `.Declaration` sees through a group to the member that a call picks. `.Name` takes the name as it is written, which is what a rename wants. `subject_of` starts from a `sema.Symbol`.
- A `Usage` has `file`, `start` and `end`, and the `path` of nodes from the declaration around it down to the name, enough to edit around it. It is only valid inside the callback: clone what you keep.
- `role` tells what the code does: `Read`, `Write`, `Read_Write`, `Address`, `Call`, `Type`, `Declaration`, `Qualifier`, `Import`, `Argument_Name`, `Field_Name`, `Group_Member`, `Attribute`, `Label` or `Package_Clause`. `is_partial` is set if only a part is touched, as in `point.x = 1`. What lies behind a pointer or slice is no part: there the name itself is only read. `call` and `argument` give the call that the usage belongs to and its position in it. The position is that in the source: named arguments and `->` calls do not count like parameters.
- `symbol` is what the name means and `written` the name in the source. They differ at a call of a group. `usage.session` must be used for more questions, not `ctx.resolver`: the file may belong to another target.
- The nearest files come first. `visit` returns `false` if the request was cancelled. `search.is_complete` is `false` while the index is incomplete, and `search.unresolved` lists places where nobody can tell whether the name is meant, such as `value.name` with a `$T` value. A change must be refused in both cases, a list of usages need not be.
- `usages.session_for(&search, file)` resolves a file as a target sees it that builds the file. `usages.trim` releases files and answers once they take too much memory: call it between files, never while you hold a file or symbol.

Ask these before you introduce or change a name:
- `sema.name_in_the_way(session, file, offset, name)` returns what a new local would collide with or hide at a place: names in the same scope whatever their order, and every outer name that is visible there. `nil` means that the name is free.
- `sema.declaration_in_file` finds a name at the top level of a file, for the other targets too. `sema.member_named` finds a field or enum value, also behind `using`.
- `sema.link_of(symbol)` tells whether the linker knows the declaration by its name.

These see names that are hidden by the new one. The other way round, a deeper scope may capture the new name. So check the result as rename does: `usages.begin_edited(&edited, ctx, texts)` starts a search in which files have other texts, although nothing was written. Resolve what you changed there, and check that the older usages of the new name still mean the same (`src/features/rename/result.odin`).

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
- A refactoring that takes a `name` must return the command `odinls.rename` with one `{textDocument, position}` argument. The kit then renames the new symbol as an editor would.

Run `make unit ONLY=unit_tests.some_test` for one test, `make test` for all three kinds, and `make all` to add sanitizers and benchmarks.

`make tsan` ignores races inside `posix.errno`, listed in `tests/tsan_suppressions.txt`: errno belongs to one thread, but its address is reused when threads end. It also leaves out tests that expect an assertion, because the test runner abandons their thread and that is reported as a leak.

### Comparing with the compiler
`make semantics` compares what every name means to us and to the compiler: its declaration, kind, type and constant value. It covers all of base, core and vendor, except the packages that the compiler refuses to check on their own: `base:runtime`, `base:builtin` and `base:intrinsics`.

- `make semantics PACKAGES="core:strings vendor:raylib"` compares some packages, `TARGET=linux_amd64` another target.
- `tests/semantics/accepted.odin` lists the differences that we accept, each with its reason. Add one only if the compiler's answer is less useful than ours, or missing.
- A name whose type the compiler does not export counts as not verified, neither as agreed nor as accepted.
- The integration test compares the packages in `RECORDED`. It fails when there are more differences, more names that could not be verified, or more accepted differences of any one reason than recorded. When agreement improves, lower the numbers there.
- `type_predicates_agree_with_the_compiler` asks both about every `intrinsics.type_is_*` for many kinds of types.

`tests/semantics/usages.odin` compares the usages of every declaration of a package with the compiler, and `tests/semantics/renames.odin` renames many names in a copy, compiles it and renames them back. The integration tests run both for some packages. For others:

```
odin run tests/probes/compare_usages -o:speed -- core:strings vendor:raylib
odin run tests/probes/rename_names -o:speed -- 10 core:strings
```

The number is the distance between renamed declarations: 1 renames all of them.

### Broken and changing code
Two tests type into code the way an editor does. Their probes in `tests/probes` run longer:

- `insert_half_typed <samples> <file>...` inserts unfinished lines before statements and asks for the type of the receiver there, and in the statement after it. The integration test allows no loss.
- `edit_randomly <edits> <seed>` edits three packages that use each other, and compares what every name means with the answers of a resolver that starts from nothing. Build it with `-sanitize:address` too. A failure prints the seed and the edit.

### Benchmarks
`make bench` runs five rounds and prints them all. The median round must stay within the limit, so one busy moment does not fail the build and one lucky round does not pass it.

To add a benchmark, create one file in `bench` with a `Benchmark` constant, and add it to `ALL` in `bench/benchmarks.odin`. `Latency` measures many runs of one action, and `Memory` the peak of a fresh process. The two benchmarks that resolve all of base and core are limited to 275 MB, because the index needs another 25 MB within the 300 MB for the whole server.
