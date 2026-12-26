# RavenLS

A fast language server for [Odin](https://odin-lang.org).

## Features

- Completion with auto-import, also in half-typed code
- Syntax errors on every keystroke, `odin check` errors without saving
- Go to definition, find usages and workspace symbols, including `core` and `vendor`
- Procedure groups resolve to the overload that matches the arguments
- Hover with docs, constant values, and struct size, alignment and offsets
- Signature help for every overload
- Rename across packages, extract and inline variable, extract and delete parameters, invert `if`, fill missing struct fields
- Fill the missing cases of an enum or union `switch`, or mark it `#partial`
- Organize imports, and quick fixes for missing and unused ones
- A quick fix that adds `context = runtime.default_context()` to `proc "c"` and other procedures without a context
- Formatter for files, selections and as you type, [configurable per project](docs/CONFIG.md#formatter)
- Semantic highlighting and inlay hints for parameter names, types and values, switched per place
- Greyed out `when` branches and files that your target does not compile
- The same help in files and `when` branches that only another target or build profile compiles
- Warnings about [mistakes with coroutines](docs/COROUTINES.md), such as a `defer` that is skipped if the coroutine is stopped, with quick fixes
- Warnings about [pointer parameters that are only read](docs/POINTER_PARAMETERS.md), with a quick fix that passes them by value
- [`ravenls check`](docs/CHECK.md) finds the same problems in a whole project from the command line, for coding agents and CI

It stays fast in large projects: most answers take [under 5 ms](docs/PERFORMANCE.md).

## Getting started

1. [Build the server](docs/BUILDING.md).
2. [Set up your editor](docs/EDITORS.md).
3. If your project needs its own collections, defines or target, add a [`ravenls.json`](docs/CONFIG.md).

## Documentation

| Document | Content |
| --- | --- |
| [Building](docs/BUILDING.md) | Building the server and the editor plugins, running the tests |
| [Editors](docs/EDITORS.md) | Installing RavenLS in Neovim, VS Code and JetBrains IDEs |
| [Configuration](docs/CONFIG.md) | Every setting of `ravenls.json` |
| [Formatting](docs/formatting.md) | What the formatter changes and what it leaves alone |
| [Checking](docs/CHECK.md) | Checking a project from the command line, also with coding agents |
| [Coroutines](docs/COROUTINES.md) | Which mistakes with coroutines are found, and how a library supports this |
| [Pointer parameters](docs/POINTER_PARAMETERS.md) | Which pointer parameters are reported, and what the quick fix changes |
| [Performance](docs/PERFORMANCE.md) | Targets and benchmark results |
