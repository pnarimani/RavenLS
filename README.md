# odinls

A language server for [Odin](https://odin-lang.org), written in Odin. It is one program without dependencies that talks to your editor over standard input and output.

It is under construction: this list grows with every feature that lands.

## Features
- Follows your edits as you type, without writing files.
- Shows syntax errors while you type, and the errors of the Odin compiler soon after, also for text that you have not saved.
- Goes to the definition of a name, in your code and in every collection.
- Colours names by what they mean: types, parameters, fields, constants, enum values, procedures, packages and more.
- Shows the types of variables that are declared without one and the names of parameters where an argument does not say it. Types are shown by the names your declarations write, such as `rl.Vector2`, and accepting one writes it into the code.
- Greys out what your target does not compile: `when` branches that are not taken, and files left out by their name or `#+build` tags. A condition that depends on how you build, such as `ODIN_DEBUG` or a constant of yours made from it, is only greyed out if `check_flags` says so, and what cannot be decided is never greyed.
- Keeps an index of every declaration in your workspace, `base`, `core`, `vendor`, `shared` and your own collections. More features that use it are being built.
- Reads `odinls.json` and tells you about mistakes in it.
- Neovim: a configuration for the built-in client.
- VS Code: colours, comments and brackets, and help while editing `odinls.json`.

## Building
You need the Odin compiler on your `PATH`. `odin version dev-2026-12` is the one in use here.

```sh
make release
```

This creates `bin/odinls`. Put it on your `PATH`, or tell your editor where it is.

macOS on Apple silicon is the only platform where odinls runs and is tested. The code compiles for Linux and Windows, but nobody has run it there yet.

## Neovim
This needs Neovim 0.12 and no plugins. Add this to your `init.lua`, with the path of this repository:

```lua
vim.opt.runtimepath:append('~/odinls/editors/nvim')
vim.lsp.config('odinls', { cmd = { vim.fn.expand('~/odinls/bin/odinls') } })
vim.lsp.enable('odinls')
require('odinls.suggested')
```

With [lazy.nvim](https://lazy.folke.io), the first line has no lasting effect, because lazy.nvim resets the runtime path. Add this to your plugins instead:

```lua
{
  dir = '~/odinls/editors/nvim',
  lazy = false,
  config = function()
    vim.lsp.config('odinls', { cmd = { vim.fn.expand('~/odinls/bin/odinls') } })
    vim.lsp.enable('odinls')
    require('odinls.suggested')
  end,
}
```

- The line with `vim.lsp.config` is not needed if `odinls` is on your `PATH`.
- The project is the closest folder above the file that has an `odinls.json`, or else a `.git`. Files of the Odin installation, and files without a project, use the server that is already running.
- The line with `odinls.suggested` is optional. It turns on completion while you type and maps `gd` to go to definition, `gW` to find a symbol in the workspace and `<leader>f` to format. Each one appears once the server supports it. Copy what you like from [suggested.lua](editors/nvim/lua/odinls/suggested.lua) instead.
- Neovim has more mappings of its own, such as `K` and `grn`. See `:help lsp-defaults`.
- `:lsp restart odinls` restarts the server.
- If nothing happens, run `:checkhealth vim.lsp`. It says so if the program was not found.

## VS Code
Build the extension and install it. This needs Node.js 24 or newer.

```sh
make vsix
code --install-extension bin/odinls.vsix
```

| Setting | Meaning |
| --- | --- |
| `odinls.server.path` | The `odinls` program. A bare name is searched on the `PATH`, a relative path starts at the workspace folder, and `~` is your home folder. The default is `odinls` |
| `odinls.trace.server` | `messages` or `verbose` writes the traffic between VS Code and the server to the output. This also needs the log level Trace for odinls, which **Developer: Set Log Level** changes. The default is `off` |

The commands **odinls: Restart Server** and **odinls: Show Output** are in the command palette. The server only starts in folders that you trust.

## odinls.json
Put this file into the folder that you open in the editor. Every setting is optional, and comments are allowed. Changes apply at once.

```json
{
	"collections": {"engine": "libraries/engine"},
	"defines": {"ENABLE_LOGGING": true}
}
```

| Setting | Meaning |
| --- | --- |
| `odin_root` | The folder of the Odin installation. Without it, the server uses the environment variable `ODIN_ROOT`, and then asks `odin root` |
| `collections` | More collections besides `base`, `core`, `vendor` and `shared`: name and folder. One with the same name as these replaces it, but the compiler always takes `base`, `core` and `vendor` from the installation |
| `target` | The platform to read and check the code for, such as `linux_amd64`. The default is your computer's |
| `defines` | Values for `#config`: numbers, booleans or strings |
| `check_flags` | A list of more flags for `odin check`, which finds the errors, such as `-vet`. Some, such as `-debug`, also decide which `when` branches count. Flags that would change what is checked or how it is reported are ignored with a message |
| `exclude` | A list of folders to leave out of the index and of the search for packages that import an edited one. A name such as `build` leaves out every folder with that name, a path such as `vendored/old` starts at the folder of `odinls.json`. Hidden folders are always left out |
| `inlay_hint_types` | Show the types of variables declared without one, such as `x := f()`. On by default |
| `inlay_hint_parameters` | Show the names of parameters before arguments that do not say it themselves. On by default |
| `grey_inactive_code` | Grey out `when` branches that are not taken and files that the target leaves out. On by default |

Relative paths start at the folder of `odinls.json`.

## Tests and benchmarks

| Command | What it does |
| --- | --- |
| `make test` | Unit, integration and end-to-end tests |
| `make unit ONLY=unit_tests.some_test` | One test. `integration` and `e2e` work the same way |
| `make asan`, `make tsan` | The tests with the address and the thread sanitizer |
| `make bench` | Benchmarks, which fail if one is slower or larger than its limit |
| `make all` | All of the above |
| `make editors` | Builds the extension and tests the server in Neovim and VS Code |

`make editors` skips an editor that is not installed and says so. It uses temporary settings and never touches yours. On macOS, VS Code runs without a window that takes the focus.

A feature is one line in [features.json](editors/tests/features.json), which both editors run. While `landed` is `false`, only a small server with fixed answers is asked. Set it to `true` when the real server can answer.

## Reading on
- [docs/plan.md](docs/plan.md): what is planned
- [docs/architecture.md](docs/architecture.md): how the server works, and how to add a feature
