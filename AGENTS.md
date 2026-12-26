# AGENTS.md

RavenLS is a language server for Odin, written in Odin. [docs/BUILDING.md](docs/BUILDING.md) has the build and test commands.

## Performance

Speed comes first, and memory follows the computer. One server runs for each open project.

- `make bench` fails if a limit is missed. It uses the real server as somebody in an editor would, on a fixed commit of this repository.
- The limits are in [bench/limits.odin](bench/limits.odin) and nowhere else. Never write them, or results, into documents.
- Every action is measured at the slowest places in our code, which are in [bench/places.odin](bench/places.odin). Look for them again when `PROJECT` there changes.
- A new feature that people wait for needs an action in `bench`.

## Architecture

- Features and services never import each other or `src/server`. They share work only through the immutable `View`.
- `src/check` is the command `ravenls check`. It works without the server, and shares `src/compiler` and `src/index` with the services.
- The owner thread alone changes server state, and must never wait or do slow work. Workers answer requests from a `View`.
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
