# AGENTS.md

RavenLS is a language server for Odin, written in Odin. [docs/BUILDING.md](docs/BUILDING.md) has the build and test commands.

## Performance targets

Speed comes first, and memory follows the computer. The targets are per server process, and one server runs for each open project.

| What | Target |
|---|---|
| Re-parse a 5,000-line file after a keystroke | under 2 ms |
| Completion, hover, go to definition | under 5 ms, fake methods under 8 ms |
| First request after start | under 10 ms |
| Any of these while memory is low | under 20 ms |
| Compiler errors after an edit, small package | under 200 ms while plugged in and 300 ms on battery, including the pause after typing |
| Library index ready after start | under 200 ms |
| Workspace symbol search | under 10 ms |
| Caches with plenty of memory | an eighth of the computer's memory, at least 512 MB and at most 4 GB; files may take twice their share during a large search |
| Memory while it is low | under 300 MB |
| Memory while it is critical | the index, open files and what requests use right now |

`make bench` fails if a limit is missed. It simulates a computer with plenty of memory for speed and with little memory for size. Every new feature needs a benchmark.

## Architecture

- Features and services never import each other or `src/server`. They share work only through the immutable `View`.
- `src/check` is the command `ravenls check`. It works without the server, and shares `src/compiler` and `src/index` with the services.
- The owner thread alone changes server state, and must never wait or do slow work. Workers answer requests from a `View`.
- Never keep every syntax tree: all of `core` takes 1.7 GB. Keep trees for open files and packages in use, and use the index for the rest.
- A cache that outlives a request takes its limit from `src/machine` and can give memory back at any time.
- Handlers allocate in the arena of their request and free nothing. Never store symbols, types or files beyond the request without holding a reference.
- Cache by `File.id`, never by address, path or version: those can come back with different content.
- An unknown symbol or type is normal in half-typed code. Never guess: a change to the user's code is resolved again before it is sent, and refused with a reason if its meaning could change.

## Rules

- Use TDD: Write tests first, and make sure the test actually fails.
- Every feature needs unit, integration and end-to-end tests, also for broken and half-typed code.
- Run `make asan` and `make tsan` after changes to memory or threads, and `make semantics` after changes to `src/sema`.
- Code contains no comments. Commit messages explain the intention.
- When implementing, create a branch from `main` and commit as you go in small chunks.
- Only run relevant tests.
