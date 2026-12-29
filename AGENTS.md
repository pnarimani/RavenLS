# AGENTS.md

RavenLS is a language server for Odin, written in Odin. [docs/BUILDING.md](docs/BUILDING.md) has the build and test commands.

## Performance targets

Speed comes first, and memory follows the computer. The targets are per server process, and one server runs for each open project.

## Architecture

- Features and services never import each other or `src/server`. They share work only through the immutable `View`.
- `src/check` is the command `ravenls check`. It works without the server, and shares `src/compiler` and `src/index` with the services.
- The owner thread alone changes server state, and must never wait or do slow work. Workers answer requests from a `View`.
- Handlers allocate in the arena of their request and free nothing. Never store symbols, types or files beyond the request without holding a reference.
- A cache storing pointers into a file's tree keys by `File.id` and retains the file. A cache storing only copied data keys by `Content_Id` and retains nothing. Never key by address, path or version: those can come back with different content.
- Read source files and folders through `src/files`. The exceptions are the walks and bulk reads in `src/workspace` and import path completion.
- The owner thread makes no system call on a source path, except to canonicalize a document or folder path the client names, and to start the file watcher on macOS.
- Memory that outlives a request is charged to the account in `src/machine`, or bounded by the open documents, the size of the workspace or a fixed limit. [docs/MEMORY.md](docs/MEMORY.md) lists which.
- An unknown symbol or type is normal in half-typed code. Never guess: a change to the user's code is resolved again before it is sent, and refused with a reason if its meaning could change.

## Rules

- When fixing bugs, write a failing test that reproduces the bug.
- Code contains no comments. Commit messages explain the intention.
- When implementing, create a branch from `main` and commit as you go in small chunks.
- Only run relevant tests.
