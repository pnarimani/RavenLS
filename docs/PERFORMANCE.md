# Performance

Speed comes first, and memory follows your computer.

## Memory

| Your computer has | What RavenLS does |
| --- | --- |
| Plenty of memory | Its caches may take an eighth of the memory, at least 512 MB and at most 4 GB. During a large search, such as finding references, cached files may take twice their usual share. Most projects need far less |
| Little memory left | It gives cached files and packages back at once, runs one compiler at a time and aims to stay below 300 MB |
| Almost none left | It keeps only the index, open files and what a request uses right now |

The server looks every second. It shrinks at once, but grows again only after 30 calm seconds, and only as far as the worst reading in that time allows. "Little" is what macOS reports as memory pressure. On Linux and Windows it means that less than an eighth of the memory is available, or less than 2 GB if that is smaller. On Linux, the limits of containers count too, if they use cgroup v2. On other systems, the caches have fixed limits.

These limits are per project, because each open project has its own server. The compiler, which finds the errors, needs memory of its own.

## Power

After an edit, the compiler starts once you stop typing for 50 ms, or for 150 ms on battery. [`check_delay`](CONFIG.md#editor) changes that.

## Results

Measured on 25 December 2026 on a Mac with Apple silicon, 10 cores and 32 GB, while other programs were running. The time is the 99th percentile, from the edit to the answer unless noted.

| What | Result | Limit |
| --- | --- | --- |
| Re-parse 5,000 lines | 1.4 ms | 2 ms |
| Hover | 1.6 ms | 5 ms |
| Go to definition | 1.5 ms | 5 ms |
| First definition after opening a file | 0.9 ms | 5 ms |
| Complete members | 4.2 ms | 5 ms |
| Complete names in scope | 2.9 ms | 5 ms |
| Complete fake methods | 5.5 ms | 8 ms |
| Complete fake methods while memory is low | 4.3 ms | 20 ms |
| First fake methods of a server | 9.6 ms | 10 ms |
| Completion among 1,000 packages that import each other | 5.7 ms | 10 ms |
| Workspace symbols | 4.1 ms | 10 ms |
| Compiler errors, small package, plugged in | 106 ms | 200 ms |
| Index of all collections after a start | 129 ms | 200 ms |
| Rename a type used across `core` | 220 ms | 1 s |
| Give the memory of `base` and `core` back, in the background | 60 ms | 200 ms |
| Longest wait of a request for the file cache during that | 0.04 ms | 5 ms |

The most memory that any benchmark needs while memory is low is 257 MB, for resolving all of `base` and `core`.

## Measuring

`make bench` runs everything. `make bench ONLY='hover|members'` runs the benchmarks whose name contains one of these words. Speed is measured on a simulated computer with plenty of memory, and size on one with little.

Each benchmark runs once, and every call counts, including the first: nothing is rehearsed, because an editor asks only once or twice. It takes up to 100 samples or 0.1 s of them, and at least 3, and a request is sent at most twice for the same text. With 100 samples or fewer, the 99th percentile is the slowest one.

Benchmarks that only ask share a server, which keeps its caches from one to the next, as the server of a long session does. First requests, completion and computers short of memory get a server of their own.

## Tracing

A trace shows where the time goes. It is written by separate programs, so the normal ones carry none of it, and opens in [Spall](https://gravitymoth.com/spall/).

| Command | What it creates |
| --- | --- |
| `make spall` | `bin/ravenls-spall`, the server and `ravenls check` with tracing |
| `make bench-spall` | `bin/bench-spall`, the benchmarks with tracing |
| `make trace-report` | `bin/trace-report`, which shows a trace as text |

- To trace the server, [tell your editor](EDITORS.md) to run `bin/ravenls-spall`, work for a moment and close the editor. The end of the trace is written when the server exits, and is lost if the server is killed.
- To trace a benchmark, name it: `bin/bench-spall 'edit to members'`. Everything between the start and the end of one measurement is inside a `sample`. Traces of all benchmarks at once are very large.
- `RAVENLS_TRACE=<file>` chooses the file and replaces what was in it. Otherwise it is `ravenls-<process>.spall` in the temporary directory. The program says where when it starts.

In a trace, `idle` is a thread without work. Names that end in `µs` are waits that began on another thread, and other zones without a length are counts: the number is in their details. Ignore samples that contain `Spall Trace Buffer Flush`, which is the trace itself being written. Tracing costs some time, so compare zones with each other, and use `make bench` for the limits.

### Reading a trace as text

`bin/trace-report` shows a trace as a hierarchy of zones, for the terminal and for AI agents. A frame is one `sample` of a benchmark or one request, and its hierarchy has the work of every thread during it. Work of other requests in that time is in it too.

| Command | What it shows |
| --- | --- |
| `bin/trace-report edit.spall` | All frames together, and the numbers of the slowest. With several benchmarks or methods, a list of them |
| `bin/trace-report edit.spall --only textDocument/completion` | Only the frames of one of them |
| `bin/trace-report edit.spall --only textDocument/completion --frame slowest` | One frame: `typical`, `p99`, `slowest` or its number |
| `bin/trace-report edit.spall --only textDocument/completion --frame p99 --against typical` | What a slow frame does that a typical one does not |
| `bin/trace-report after.spall --against before.spall` | What a change to the code made faster or slower |

`ms` is the time of a zone with the zones inside it, and `self` without them. Threads with the same name are added up, so they can take more than 100 %. `= 121` is a count. Frames during which the trace was being written and `idle` are left out. `--help` lists the other options.

Zones are added with `trace.zone("area: what", detail)` from [`src/trace`](../src/trace/trace.odin). Give one only to work that takes about a microsecond or more, and count smaller work with `trace.note`.
