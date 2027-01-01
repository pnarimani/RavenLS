# RavenLS

Odin language support for Visual Studio Code, with the RavenLS language server.

- Completion with auto-import, also in half-typed code
- Syntax errors on every keystroke, `odin check` errors without saving
- Go to definition, find usages, rename and workspace symbols, including `core` and `vendor`
- Hover with docs, constant values and struct layout, signature help, inlay hints and semantic highlighting
- Refactorings, quick fixes and a formatter

## Requirements

- The [Odin compiler](https://odin-lang.org/docs/install/) on your `PATH`, or `odin_root` in `ravenls.json5`.
- macOS on Apple silicon, or Linux on x86-64. The extension brings the language server.

## Settings

`ravenls.server.path` chooses another `ravenls` program. A [`ravenls.json5`](https://github.com/pnarimani/RavenLS/blob/main/docs/CONFIG.md) in your project configures collections, defines, the target and the formatter.

## Problems

Report them on [GitHub](https://github.com/pnarimani/RavenLS/issues).

## Licence

zlib. The parser and tokenizer are altered copies of those in Odin, which are under the zlib licence too.
