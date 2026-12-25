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

`make bench` runs everything. `make bench ONLY='hover|members'` runs the benchmarks whose name contains one of these words, which takes about two seconds each. Speed is measured on a simulated computer with plenty of memory, and size on one with little.
