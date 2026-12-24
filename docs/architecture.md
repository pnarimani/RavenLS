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
| `src/documentation` | Declarations as their author wrote them, and doc comments as Markdown or plain text | `lsp`, `sema`, `syntax` |
| `src/request` | What a handler sees: the context, method and provider registration | everything above, except `arenas`, `tasks` and `threads` |
| `src/usages` | Every usage of a name, what the code does with it, and whether a new name fits | everything above, except `tasks` and `threads` |
| `src/refactor` | What refactorings share: planned edits, checking the result, the code that a selection means, names and effects of code, writing types and new names | everything above, except `tasks` and `threads` |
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
- The **checking** service has three threads of its own, so that indexing cannot delay errors: the publisher merges and sends diagnostics, the runner starts the compiler and the greyer finds inactive code. The greyer waits for a pause in typing. In a declaration with syntax errors it adds no greying, and keeps the old one only where the checker still finds the code dead. Ranges follow the text through every place an edit changed.
- The **refresh** service asks the editor to fetch colours and hints again when a declaration in another file changed, after a quiet moment and at most once a second.
- Colours and hints are asked for after every edit. Their handlers call `request.take_turn(ctx, .Decoration)` first, so that only one of them runs at a time and completion still finds a warm resolver.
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
| Diagnostics of a file | The publisher thread of `checking`, in recycled arenas | The file is checked or parsed again, or it closes without problems |
| Unsaved text for the compiler | The runner thread of `checking`, in one private temporary directory | The text is saved or closed, or the server stops. The next server removes what a killed one left behind |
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
- The compiler is different: it starts relative paths at the folder as it was spelled, links included, and treats a folder that is reached in two ways as two packages. `workspace.directory_in_editor(sources, settings, file)` gives the folder of an open file with the links the editor went through. Links to files, path completion and new imports start there. The resolver, the index and the graph of imports do not: they start at the target of the link, so in a linked folder they can find another `../dep` than the compiler.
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
| `index.search_importable(snapshot, {text, limit, kinds, importers, imported}, &ctx.cancellation)` | Names of other packages that an import makes usable, best first, without scattered letters. Packages in `importers` are left out, those in `imported` come first |
| `index.exported(snapshot, {name, is_prefix, from, limit, leaves_out_builtin})` | Declarations with this name, or starting with it in any case, in every package |
| `index.packages(snapshot, prefix)` | Packages whose import path, name or last folder starts with the prefix |
| `index.find_package(snapshot, directory)` | One package |
| `index.declarations_in_package(snapshot, directory)` | Everything a package declares, private names included |
| `index.procedures_accepting(snapshot, {type, name_prefix, from, limit}, &ctx.cancellation)` | Procedures and procedure groups that take the type first |
| `snapshot.files_mentioning(ctx.view, name)` | Workspace files that may contain a word, and `is_complete`. Files without it are never needed; a few extra files are possible |

- `files_mentioning` reads open files from the view, so it knows the last keystroke. As long as `is_complete` is false, files are missing: a rename must be refused with an error then, and usages are only a part. Do not call `index.files_mentioning`, which only knows the text of the last update.
- `from` is the path of the asking file. Private names are only returned where they are visible, so without `from` there are none. `search` returns them unless `leaves_out_private` is set.
- A `Declaration` has the name, kind, flags, one-line signature, package, path and offsets. `index.name_range` gives its range in the client's encoding, and `workspace.uri_in_editor(ctx.view.sources, path)` the URI.
- `pkg.import_path` is what an `import` needs, such as `core:encoding/json`, or `engine:.` for the root of a collection. It is empty for a workspace package outside of every collection, which needs a relative path.
- `pkg.link` is the path of a link in the workspace, if the folder itself is outside of it. Imports are written with it, and it gives the package its `import_name`.
- `pkg.import_name` is the name that code uses after the import: `json`, although the file says `package encoding_json`. It is empty if the folder is no valid name, and the import must then give one.
- `pkg.is_for_target` is false if all files of the package are for other targets, such as `core:sys/windows` on macOS. Do not offer to import it.
- The flag `Conditional` marks a name behind a `when` that only the compiler can decide. `Builtin` marks names that need no import; auto import sets `leaves_out_builtin`. The names in `base:intrinsics` need one and are not marked. `Renames` marks another name for `type`.
- The index follows unsaved text within milliseconds, but a request may still see the version before the last keystroke. Take the open file itself from `ctx.file`.

### Imports and paths
- `request.use_import(ctx, file, directory) -> (name, edits)` answers how a file can use a package: by the name it already imports it with, or with the edit that adds the import. The new import gets another name if its own is taken at the top level of the package. `request.use_imports` does the same for several packages at once, so that they form one block. A folder without a package has no name.
- `request.add_import(ctx, file, path, alias)` only gives the edit, sorted into its group or below the package clause. Everything that imports a package must use one of these, so that all of them agree. `request.path_to_package(ctx, file, pkg)` gives the path that the import needs.
- To offer many packages that exclude each other, read the names in use once with `request.read_import_names(ctx, file)` and ask `request.name_new_import` for each package. Add names that hide others at the cursor to `taken`. This is what `use_imports` is built from.
- `index.importers_of(ctx.view.index, directory)` lists the packages that reach a directory through their imports, and the directory itself. None of them may be imported there: `index.is_importer(importers, pkg.directory)`. It reads the imports in the index, never the disk.
- `workspace.resolve_path(settings, directory, path)` resolves the path in an `import`, `foreign import` or `#load` and refuses what the compiler refuses. Pass `directory_in_editor` as the folder. `system:` libraries have no path.
- `syntax.quoted_text` and `syntax.quoted_expression` give the value of a string literal and the place of its contents.
- `syntax.list_imports` lists the imports of a file with their comments and attributes.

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
Code actions whose kind the editor did not ask for are filtered out. An action that solves an error of the compiler names it with `request.find_solved(ctx, params, problem, start, end)`, where `problem` is the start of the message or a part of it.
A completion provider must filter by the prefix typed before the cursor before it returns. Otherwise the cut can remove the item the user is typing.

Expensive details belong in the provider's `resolve` procedure. The server remembers which provider made an item and calls that one's `resolve`, with `data` exactly as the provider set it.
Resolve requests name no document, so `ctx.file` is nil: put the path into `data` and use `request.file_at`. Without a `resolve` procedure, the item comes back unchanged.

### Commands
A quick fix that the editor cannot apply as an edit runs a command on the server:

```odin
FEATURE := request.Feature {
	code_actions = {offer = offer_collections, kinds = {lsp.QUICK_FIX}},
	commands     = {request.command("odinls.addCollection", add_collection)},
}
```

The handler takes the first argument of the command as its parameters and runs on a worker, like any other. The server advertises every command and refuses one that two features register. Offer such an action only to an editor that can run commands, and check every argument again in the handler.

A handler that writes a file calls `request.report_change(ctx, path)`. The owner then reads the file again as if the editor had reported it, so a new `odinls.json` applies at once, with or without a file watcher.

### How `src/features/completion` works
- `find_place` reads the tokens of the declaration up to the cursor, and decides from the open brackets and the last token what may follow: a `Slot`. The tree is not asked, because it is unreliable exactly where someone types.
- Each source offers light `Candidate`s for that slot, which are scored by `index.match_score` plus a bonus. Only the best 1,000 become items with details and edits.
- `match_score` puts the kind of match first: the same name, a name that begins with the letters, letters that begin words, scattered letters. Classes are `index.CLASS` apart, so keep a bonus far below that. Names that need an import rank one class lower.
- A `Candidate` with a `start` replaces the code from there on, and `edits` change other places. Set `is_incomplete` on the `Completer` if more letters can bring new names. A feature of its own can call `completion.begin`, `offer` and `finish`.
- Another source of members belongs into `offer_members`, next to `offer_members_of_value`, with a lower bonus than the fields.
- `methods.odin` offers fake methods after a value and a dot. `sema.receiver_between` says what the value is: its type as the index writes it, whether it can be addressed and sliced, and whether a call may stand there. `index.procedures_accepting` and a table of compiler builtins give the candidates, which are ranked by package and by the names in `popular.odin`. `sema.takes_receiver` checks them from the top until there are 100 that the compiler accepts, at most 300 times. An exact match that needs no check is taken as it is. Checking loads the package of the candidate, so candidates of packages outside `core` that nothing near needs are only checked once two letters of a name are typed, and one request loads at most `LOAD_BUDGET` bytes of source for packages that are neither imported nor loaded; the rest waits for the next keystroke, unless the whole name is typed. The word after the dot is replaced as for a field; what turns the value into the first argument are the other edits of the item. In a value on one line the main edit starts with the procedure and covers a `(` behind the cursor, so that the client still filters by the typed word.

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
| Is the code in a range a type, a package or a value? | `operand_between(session, file, start, end) -> (Operand, ok)` |
| Which type is expected at the cursor? | `expected_type_at(session, file, offset)`, nil if any type is fine |
| Which names are visible, and why? | `visible_names(session, file, offset) -> []Visible_Name` |
| Does a symbol, or the result of calling it, fit a type? | `agreement_of(session, symbol, type)`: `.Same`, `.Converted` or `.None` |
| What can follow a dot? | `members_of(session, type) -> []Member`, whose `path` lists the `using` fields on the way. Methods have a `method_name`; `is_class_method` tells which belong to the class itself |
| What can a union hold? | `variants_in(session, type) -> []^Type` |
| Which attributes does a declaration have? | `attribute_of(symbol, name) -> (value, is_set)` |
| What does a package export? | `names_in_package(session, package)`, with `symbol.imported` or `package_in(session, directory)` |
| Which procedures can this call mean? | `call_at(session, file, offset) -> Call` |
| Which overloads and which parameter are being typed? | `call_being_typed(session, file, call, offset) -> (Open_Call, ok)`, which also works while the call is not closed |
| Which group was a procedure chosen from? | `group_at(session, file, offset) -> ^Symbol`, nil without a group |
| Which `using` makes a name visible? | `exposure_at(session, file, offset) -> (Exposure, ok)`, `brings_known_names(session, operand)` tells whether all of them are known |
| What does every name of a declaration mean, and what does it do there? | `names_of_declaration(session, file, declaration) -> ([]Written_Name, ok)`, with the role of each name (use, member, key, declaration, ...) and the `using` behind it |
| Where is the type behind a type declared? | `type_sites(session, type) -> []Site`, through pointers, slices, maps and results |
| How is a type laid out in memory? | `layout_of_type(session, type) -> (Layout, ok)`, `layouts_of_fields(session, type)` |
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
`src/usages` finds every usage of a name. Find usages, rename and the refactorings are layers over it:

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
- `role` tells what the code does: `Read`, `Write`, `Read_Write`, `Address`, `Place`, `Call`, `Type`, `Declaration`, `Qualifier`, `Import`, `Argument_Name`, `Field_Name`, `Group_Member`, `Attribute`, `Label` or `Package_Clause`. `Address` is a written `&`. `Place` needs the place of the value as well, without one: `x[:]`, `for &item in x` and `x.press->call()`. `is_partial` is set if only a part is touched, as in `point.x = 1`. What lies behind a pointer or slice is no part: there the name itself is only read. `call` and `argument` give the call that the usage belongs to and its position in it. The position is that in the source: named arguments and `->` calls do not count like parameters.
- `symbol` is what the name means and `written` the name in the source. They differ at a call of a group. `usage.session` must be used for more questions, not `ctx.resolver`: the file may belong to another target.
- The nearest files come first. `visit` returns `false` if the request was cancelled. `search.is_complete` is `false` while the index is incomplete, and `search.unresolved` lists places where nobody can tell whether the name is meant, such as `value.name` with a `$T` value. A change must be refused in both cases, a list of usages need not be.
- `usages.visit_in_file` visits one file and `search.uses_one_target = true` skips the code of other targets: that is how highlights answer within milliseconds after an edit. A name inside a declaration is only looked for there, and where it could name an argument.
- `visit` leaves out collections outside of the workspace. `usages.visit_collections_outside` finds the usages there: find usages lists them, and a change must be refused. The collections of the compiler are never searched, because they cannot import the workspace.
- `visit` leaves out folders that `exclude` names. `usages.visit_excluded` finds the usages there and reads only packages that can reach the declaration. A change to a name that they use must be refused, because nobody would see the broken code. Rename does this.
- `usages.session_for(&search, file)` resolves a file as a target sees it that builds the file. `usages.trim` releases files and answers once they take too much memory: call it between files, never while you hold a file or symbol. `usages.release_packages` releases everything that was resolved, before another version of the workspace is resolved.
- A file that every target builds can still mean something else for each of them. `usages.targets_with_variants` lists the targets that could differ, and `usages.visit_for_target` finds the names as one of them sees them. Rename refuses if they disagree (`src/features/rename/targets.odin`).
- Call `request.take_turn(ctx)` before a search that leaves the file, and return at once if it answers `false`. Only one large search runs at a time, so that all of them together stay below the memory limit. The server calls the handler again when it is its turn, without blocking a worker (`src/server/turns.odin`). The first `take_turn` of a request always answers `false`, even if no search is running, so send nothing before it: a partial result or progress would be sent twice. A search of one file needs no turn, and neither does the rename of a parameter if only a few small files mention the old or the new name.
- A request that changes several files needs `stale = .Cancel_For_Any_Document`: its edits are wrong as soon as any open document changes.

`sema.names_of_declaration` has roles as well, but answers another question: `Name_Role` tells whether a name is looked up in a scope at all, for every name of one declaration, even one without a meaning. `usages.Role` tells what the code does with the value behind one known name. Use the first to move or copy code into another scope, the second to change a name or value.

The scopes follow the order of the compiler (`src/sema/type_nodes.odin`). A parameter is visible from the end of its own field on: to later types, defaults and results, and in the attributes of the procedure. `$T` is visible right after it is written, a field to later fields of the same struct. A constant in a block sees the variables of outer blocks, but not those of its own. A label is an ordinary name in the scope of its statement and unknown in nested procedures.

Ask these before you introduce or change a name:
- `sema.name_in_the_way(session, file, offset, name)` returns what a new local would collide with or hide at a place: names in the same scope whatever their order, and every outer name that is visible there. `nil` means that the name is free.
- `sema.declaration_in_file` finds a name at the top level of a file, for the other targets too. `sema.member_named` finds a field or enum value, also behind `using`.
- `sema.is_in_doubt(session, file, path)` tells whether a name could mean something else because of a `using` whose names are unknown.
- `usages.packages_with_name` lists the packages of the same programs that already have a name. The compiler wants different ones.
- `sema.link_of(symbol)` tells whether the linker knows the declaration by its name.

These see names that are hidden by the new one. The other way round, a deeper scope may capture the new name. So check the result as rename does: `usages.begin_edited(&edited, ctx, texts)` starts a search in which files have other texts, although nothing was written. The texts are created one file at a time, when they are needed. Resolve what you changed there, and check that the older usages of the new name still mean the same (`src/features/rename/result.odin`).

### Refactoring
A refactoring that changes code is planned, checked and only then sent. `src/refactor` has what that takes; `src/features/rename` and `src/features/variables` are built on it.

```odin
plan: refactor.Plan
refactor.begin(&plan, &search)
text := refactor.begin_text(&plan, file, start, end) // replaces file.text[start:end]
value := refactor.declare(&text, "value")
refactor.write(&text, " := ")
refactor.copy_code(&text, ctx.file, from, to)
refactor.finish_text(&text)
refactor.check(&plan)
if plan.reason == "" { edit := refactor.workspace_edit(ctx, &plan) }
```

- **Edits** of several files are collected in a `Plan`: `add_edit`, `replace`, or a `Text` that is written piece by piece. A plan whose edits overlap is refused. `refuse` keeps the first reason why the change is not possible. `new_text_of` gives the text of a changed file, `new_offset` where an offset ends up.
- **Checking** (`check`): the changed files are resolved again, although nothing was written. Every name in copied code (`copy_code`), every declared and used name (`declare`, `use`, `refer`) and every older usage of a word in `plan.watched` must mean what was meant, and no syntax error may be new. `plan.also` lists files without edits to check as well. Write code through these procedures, or `check` cannot see it. A name that nobody can resolve is never safe: `check` refuses to copy it, and a feature should refuse it when it offers the action (`names_within` with `written == nil` that is not `is_member`).
- **Selections:** `select` turns a selection or a cursor into an expression (`path[expression]`) or a run of `statements`, or gives the reason why it is neither.
- **Names:** `scan` resolves every name of the declaration around an offset, once. `names_in_range` lists the names of a range with their declaration, what is done with them, whether they are declared inside and used afterwards.
- **Effects:** `effects_of` tells whether code calls, leaves (`or_return`), can panic or creates something, and what it reads. `changes_between` and `changes_before_use` tell whether that may change between two places, `order_changes` whether moving it would change the order of evaluation. All take what they do not know as unsafe: any call may change anything that is not a local whose address was never taken. `sema.storage_of` says which variable a place belongs to and whether a pointer lies in between, `sema.holding_of` the same for one step; use them for every such question. `effects.runs_later` names a call of a `@(deferred_*)` procedure, which must not move, and `effects.of_folder` what reads files relative to the folder it is written in, which must not move to another one. `receives_code` tells that a procedure gets the code of an argument as text (`#caller_expression`).
- **Places:** `anchor_of` finds where a statement can be added before an expression, `open_line` and `close_line` write it, adding braces where `do`, `else if` or `defer` need them. `evaluation_of` tells whether an expression is evaluated repeatedly, only sometimes, or has to be constant. `needs_parentheses(code, path, value)` tells whether code that replaces `path` needs them.
- **Values:** `is_value_place` and `use_of_value` tell whether an expression is a value that a name can stand for. `place_type` answers which type the place an expression stands in gives it, for extracting and for inlining alike: a declared type, whether a member of a group or a generic parameter is chosen by it (`is_chosen`), or whether the value is converted there. `context_dependence` and `dependence` tell whether the type of an expression comes from that place (untyped constants, comparisons, `.Red`, `{}`), and `written_type` which type to write when it moves away from there. The compiler computes operators and conversions on constants itself, without wrapping and with other precision: `folds_when_constant` tells whether replacing a variable with its value would make it do so, and `compute_around` how far the result stays the same. `equal_values` finds the expressions that mean the same as one and need the same type. The bodies of closed files are only parsed when the analysis needs them, so get nodes of a file with `sema.bodies_in` and `sema.path_in`, or they are not the ones the analysis knows.
- **Names and types:** `suggest_name` and `free_name` give a new name, `write_name` and `write_type` write one as the file has to, adding imports, and `copy_qualified` copies code into another package.
- **Proof on real code:** `tests/semantics/refactorings.odin` applies refactorings at many places of packages, compiles for four targets, runs `main` packages and compares what every name means. `tests/probes/refactor_code` runs it on any package.
- **Code actions:** offering one runs at every move of the cursor. Without `codeAction/resolve` (`can_resolve_later`) the edit has to be computed right away, so keep the work before it small. `data_of` and `read_data` carry the request over to resolving, `append_disabled` offers an action with the reason why it is not possible, and `rename_command` lets the user rename what was added.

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
- `service.notify(host, method, params)` sends a notification to the editor, and `service.request(host, id, method)` a request without parameters.
- `service.inactive_code(host, view, path, stop)` returns what the target does not compile in a file. Services cannot resolve names, so the server does it for them.

Exactly one of `run` and `discard` is called, and it has to free `data`. When the server stops, waiting work is discarded, `stop` is signalled, and posted calls that did not run are discarded.

TERM, HUP, INT and an editor that stops reading end the server in the same way. At the end the reader is woken and joined, even if the editor keeps its side of the input open. A second signal kills it at once.
`src/services/indexing` shows the whole cycle.

## Checking
`src/services/checking` shows the errors of our parser at once and those of `odin check` after a pause.

| File | Responsibility |
| --- | --- |
| `checking.odin` | The callbacks, the requests to the runner and the events to the publisher |
| `runner.odin` | One request after another: find the compiler, write unsaved text, plan, run, read the report |
| `graph.odin`, `plan.odin`, `header.odin` | Which packages import which, what a change affects, and what to check next |
| `command.odin`, `process*.odin` | The command line, and a child process that can be killed at any time |
| `overlay.odin`, `leftovers.odin`, `directory_*.odin` | Unsaved text as files that only the user can read, written only when it changed |
| `report.odin`, `problem.odin` | The compiler's report as problems with exact ranges, and moving them along with edits |
| `board.odin` | The problems of every file, and what the editor has been told |
| `greying.odin` | Asks for the inactive code of open files on a thread of its own. It is published as hints with the tag `Unnecessary` |
| `failure.odin` | What the user reads when the compiler cannot be used |

### From an edit to diagnostics
1. The owner sends the new file to the publisher and a request to the runner, and kills the running compiler. It never waits.
2. The publisher moves the compiler's known problems along with the edit and drops those whose text was touched. It publishes at once if the parser found other errors than before.
3. The runner waits 150 ms after the last edit, or 20 ms after opening, saving and other events. It prepares the check in the last 3 ms.
4. It checks until no package is left, one process at a time: open packages first, then broken ones, single files, and last the packages that import a changed one.
5. Only then it walks the rest of the workspace to find more importers, and checks those. Any newer request interrupts the walk, which continues later where it stopped.
6. The publisher replaces the problems of the checked packages and publishes the files whose diagnostics changed.

| State of a package | Next |
| --- | --- |
| `Unchecked` | `Wanted` once one of its files is open, or something it imports changed |
| `Wanted` | `Checked` when a check of exactly this text finished. An interrupted or failed check leaves it `Wanted` |
| `Checked` | `Wanted` after a change in it or in something it imports, `Unchecked` when no open file is connected to it any more |

An edit during a check cancels it, so a result always belongs to the text it was made from. Files on disk are compared before and after the run, and the check is repeated if one changed.

### Which errors are shown
- Syntax errors of our parser give way to the compiler's once it has read the same text. Until then, a compiler syntax error on the same line as one of ours is hidden.
- The compiler skips type checking when any file has a syntax error. Type errors that are already known then stay, and broken packages are checked apart from healthy ones. It reports only one of several missing imports, so open packages without an error of their own are then checked alone.
- Packages in a collection or the Odin installation are never checked on their own, unless they are inside a workspace folder. Only syntax errors appear when such a file is opened.
- Files that the target or `#+build` excludes only show syntax errors.
- Every folder is first checked as one package. Only if the compiler then reports a second `main` or mixed package names, and the saved files already looked like separate programs when the folder was first checked, it is checked file by file, and only the open ones.
- Files without `main` are fine: `-no-entry-point` is always set.

### When the compiler cannot be used
The user gets one message for each kind of failure until the settings change. Syntax errors keep working. The compiler is looked for again at every check.

| Failure | What happens |
| --- | --- |
| Not found, or without `-json-errors` | Only syntax errors |
| Without `-overlay`, or the temporary directory is not writable | Saved code is checked. Errors keep their place in unsaved text |
| Crashed, ran for 2 minutes, wrote 64 MB or something unreadable | The last errors stay until the next change |
| Refused the command line | Its errors are cleared, and the message quotes the reason |

## Configuration
`odinls.json` in the workspace folder. With several folders, the first one that has the file decides for all. Comments and trailing commas are allowed. Changes apply at once, as do folders that the editor adds or removes.

The server changes the file only for the command `odinls.addCollection`. `workspace.add_collection` inserts the member into the text and leaves every other byte, and `workspace.write_config` replaces the file in one step, through a symbolic link and with the permissions it had. The workspace edit of the protocol would leave an unsaved buffer in most editors, and the server reads the file from disk.

```json5
{
	"odin_root": "../odin",
	"collections": {"engine": "libraries/engine"},
	"target": "windows_amd64",
	"defines": {"VOLUME": 7},
	"check_flags": ["-vet", "-strict-style", "-max-error-count:200"],
	"exclude": ["build", "vendored/old"],
}
```

| Setting | Meaning | Without it |
| --- | --- | --- |
| `odin_root` | The Odin installation | `ODIN_ROOT`, or what `odin root` says |
| `collections` | Directories by collection name. `base`, `core` and `vendor` always come from the installation when code is checked | Only those three |
| `target` | The target to list files for and to check | The computer's own |
| `defines` | Values for `#config` | The defaults in the code |
| `check_flags` | Further flags for `odin check` | Nothing is vetted, and at most 1,000 errors are shown |
| `exclude` | Folders in a workspace folder that are neither indexed nor searched for packages that import an edited one: a name anywhere, or a path from this file. Collections inside them are still indexed. Rename is refused if they use the name | Only hidden folders are skipped |

The compiler is `odin` in the installation, or else the one on the `PATH`. These flags are ignored in `check_flags`, with a message, because they would change what is checked or break the report:
`-help`, `-json-errors`, `-overlay`, `-no-entry-point`, `-file`, `-workspace`, `-target`, `-error-pos-style`, `-show-*`, `-export-*`, and `-collection` for `base`, `core` and `vendor`.

## How the formatter works
`src/format` does not print a tree. It scans the words of a file and only changes the gaps between them, so comments and unusual code cannot get lost.
1. `lay_out` walks over the words once with a stack of open brackets. It finds the role of every word (`-` as a sign or an operator), the space before it and the indentation of its line.
2. `line_up` finds columns: words on neighbouring lines that started or ended at the same place although one of them has a wide gap. All members of a column move together. Spaces in untidy code line words up by accident, so while a word still moved, the columns are found again on the new places.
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
- Checks reject unknown markers and empty expectations. Use `expect_no_diagnostics`, `expect_no_definition`, `expect_no_references`, `expect_no_hover` and `expect_no_completions` when nothing should be found.
- A quick fix must have the kind `quickfix`, and a refactoring `refactor` or a kind below it.
- In-process servers start no background service. A test that needs one names it, and uses the small libraries in `tests/fixtures/odin` instead of the installed ones:

```odin
options := testkit.default_options()
options.services = {indexing.SERVICE}
options.odin_root = testkit.fixture_root(context.temp_allocator)
client := testkit.start_in_process_server(t, files, options)
```

- `expect_signatures` marks the active parameter with `<|...|>` and the selected overload with `>`. `expect_highlights` marks places with `<read|...|>`, `<write|...|>` and `<text|...|>`.
- `testkit.start_indexed_server(t, source, settings)` starts an in-process server with the index and the libraries in `tests/fixtures/odin`, and waits until the index is complete. `settings` is added to its `odinls.json`.
- `expect_folds` marks folds with `<fold|...|>`, or `<fold: comment|...|>` and `<fold: imports|...|>`. `expect_links` marks links with `<link: target|...|>`, where `odin/` is the fixture root.
- `expect_symbols` compares an outline with one line per symbol. If the code has `<symbol|...|>` or `<name|...|>` markers, these places must exist too. `expect_symbol_search` lists what a search finds, and waits a moment for the index.
- `expect_selections` lists the steps from the cursor outwards. The last step, the whole file, is implied.
- `expect_source_action` takes the kind of the action, and `expect_no_code_action` the title that must be missing.
- `expect_command_fix` runs the command of a quick fix and compares the files on disk. `$ODIN` in them stands for the fixture root. `expect_offered_fixes` lists the titles that start with a prefix, with `>` before the preferred one.
- `expect_diagnostics` waits until the marked diagnostics are there for the current version, and their messages contain the text in the markers. `expect_no_diagnostics` also waits a moment longer, so that a late error is noticed.
- `testkit.install_fake_compiler` replaces the compiler with a shell script, for crashes, old versions and slow checks.
- `includes` and `excludes` check completion labels exactly. `expect_hover` checks for contained text.
- `expect_formatting` formats the selection `<sel|...|>` or, without one, the whole file, and then expects a second run to change nothing. `expect_formatting_after_typing` needs the cursor behind the typed text. Both reject edits that replace more than they change.
- A refactoring that takes a `name` must return the command `odinls.rename` with one `{textDocument, position}` argument. The kit then renames the new symbol as an editor would.

Run `make unit ONLY=unit_tests.some_test` for one test, `make test` for all three kinds, and `make all` to add sanitizers and benchmarks.

`make libraries` formats every file of base, core and vendor and prints how much changes and why. `make integration` does the same with every 16th file.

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
odin run tests/probes/compare_usages -o:speed -- core:strings vendor:raylib -stride:20 core:math/linalg
odin run tests/probes/rename_names -o:speed -- 10 core:strings
odin run tests/probes/rename_names -o:speed -- taken 25 core:text/regex
```

The number is the distance between renamed declarations: 1 renames all of them.
With `taken` each name gets one that already exists nearby. The rename must be refused, or every name must mean the same as before to the compiler, for all targets that the package supports.

### Broken and changing code
Two tests type into code the way an editor does. Their probes in `tests/probes` run longer:

- `insert_half_typed <samples> <file>...` inserts unfinished lines before statements and asks for the type of the receiver there, and in the statement after it. The integration test allows no loss.
- `edit_randomly <edits> <seed>` edits three packages that use each other, and compares what every name means with the answers of a resolver that starts from nothing. Build it with `-sanitize:address` too. A failure prints the seed and the edit.

### Benchmarks
`make bench` runs five rounds and prints them all. The median round must stay within the limit, so one busy moment does not fail the build and one lucky round does not pass it.

To add a benchmark, create one file in `bench` with a `Benchmark` constant, and add it to `ALL` in `bench/benchmarks.odin`. `Latency` measures many runs of one action, and `Memory` the peak of a fresh process. The two benchmarks that resolve all of base and core are limited to 275 MB, because the index needs another 25 MB within the 300 MB for the whole server.
