# odinls

A language server for [Odin](https://odin-lang.org), written in Odin. It is one program without dependencies that talks to your editor over standard input and output.

It is under construction: this list grows with every feature that lands.

## Features
- Follows your edits as you type, without writing files.
- Shows syntax errors while you type, and the errors of the Odin compiler soon after, also for text that you have not saved.
- Formats a whole file, a selection or what you just typed, and checks that the code still means the same.
- Goes to the definition of a name, in your code and in every collection.
- Colours names by what they mean: types, parameters, fields, constants, enum values, procedures, packages and more.
- Shows the types of variables that are declared without one and the names of parameters where an argument does not say it. Types are shown by the names your declarations write, such as `rl.Vector2`, and accepting one writes it into the code.
- Greys out what your target does not compile: `when` branches that are not taken, and files left out by their name or `#+build` tags. A condition that depends on how you build, such as `ODIN_DEBUG` or a constant of yours made from it, is only greyed out if `check_flags` says so, and what cannot be decided is never greyed.
- Keeps an index of every declaration in your workspace, `base`, `core`, `vendor`, `shared` and your own collections. More features that use it are being built.
- After `x.`, also offers every procedure that takes `x` as its first argument, from any package. Accepting one writes `strings.to_upper(x)`, with `&`, `^` or `[:]` where the parameter needs it, and adds the import.
- Reads `odinls.json` and tells you about mistakes in it.
- Extracts an expression into a variable or constant and inlines variables and constants, as code actions. The changed code is resolved again before it is sent, and an action that would change what a name means is refused with the reason.
- Offers to add a folder of your workspace as a collection, when an import names one that is not configured.
- Neovim: a configuration for the built-in client.
- VS Code: colours, comments and brackets, and help while editing `odinls.json`.
- JetBrains IDEs: a plugin with the same, for Rider, IntelliJ IDEA, CLion and others.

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
- On Linux, install `inotify-tools`. Without it, Neovim does not tell odinls about files that other programs change, or about changes to `odinls.json`.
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

## JetBrains IDEs
The plugin works with versions 2026.1 and 2026.2 of the IDEs that have JetBrains' language server support. Build it with `make release` for the server and `make jetbrains-zip` for the plugin. The second works on macOS only and needs IntelliJ IDEA 2026.1, which also brings Java. `IDEA=<path>` names another installation.

Neither `make jetbrains-zip` nor `make jetbrains-test` downloads anything unless you say so. The first time, run `DOWNLOAD=1 make jetbrains-zip`, which downloads Gradle, the Kotlin compiler and the libraries of the build into `bin/`. The tests also run JetBrains' plugin verifier, which needs more plugins from JetBrains, about 1.2 GB. `DOWNLOAD=1 make jetbrains-test` downloads them into `bin/jetbrains/build/verifier`. Without them, the tests run and the verifier is skipped.

In the IDE, open **Settings > Plugins**, choose **Install Plugin from Disk** in the menu behind the gear, pick `bin/odinls-jetbrains.zip` and restart if asked.

The settings are under **Settings > Languages & Frameworks > Odin**. They count for all your projects.

| Setting | Meaning |
| --- | --- |
| Language server | The `odinls` program. A bare name is searched on the `PATH`, a relative path starts at the project folder, and `~` is your home folder. The default is `odinls` |
| Arguments | Passed to the program. odinls needs none |
| Trace | `messages` or `verbose` writes what the IDE and the server tell each other to the odinls output. The default is `off` |

**Find Action** knows **odinls: Restart Server** and **odinls: Show Output**. The server only starts in projects that you trust. The IDE says so if the program is missing, too old or stops unexpectedly.

A file belongs to the nearest folder above it with an `odinls.json`, or else the nearest Git repository, or else the project folder, and each of these has its own server. The IDE gives a language server the files of your project only. In a library file outside of it, such as one that **Go to Declaration or Usages** opens, the plugin asks the server itself for two things: **Go to Declaration or Usages** to go to the definition, also into further files, and **Quick Documentation**. Nothing else of odinls works there, neither errors nor completion nor **Find Usages**, and changes that you have not saved in such a file are not seen. The answer comes from the server of the project that you first came from, until **Go to Declaration or Usages** takes you there from another one. A library file that you opened by hand gets a server that runs. None is started for it. Old versions of a file, in a diff or in the history of version control, get no answers. Files of an Odin folder that you add to the project as a content root, in IntelliJ IDEA under **File > Project Structure > Modules**, work. They use the server of the project folder. When an `odinls.json` or a Git repository gives your own files another root, such as a repository above the folder that you opened, that is a second server. When files of two projects are opened at almost the same moment, the second may get no server until you select its tab again.

Without the server you get colours, comments, brackets, indentation with tabs and, for `odinls.json`, completion and checks of its settings.

What the server offers, and where the IDE shows it:

| Feature | In the IDE |
| --- | --- |
| Errors | In the editor and in **Problems** |
| Completion, which adds imports | While you type |
| Go to definition and to the type | **Go to Declaration or Usages**, **Go to Type Declaration** |
| Organize imports | **Optimize Imports** |
| Usages | **Find Usages** |
| Rename | **Rename**, from version 2026.1.1. IntelliJ IDEA 2026.1 has none |
| Quick fixes and refactorings | **Show Context Actions**. One that asks for a new name needs rename |
| Documentation and parameters | **Quick Documentation**, **Parameter Info** |
| Highlighting of usages, folding, selection by syntax | As usual |
| Symbols of a file and of the project | **File Structure**, breadcrumbs, **Go to Symbol** |

The IDEs can also format, colour names by their meaning and show inlay hints, but odinls does not offer these yet. The IDEs have nothing for **Go to Implementation** through a language server, and go to a declaration only by going to the definition.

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
| `format` | How code is formatted, such as `{"line_width": 120}`. [docs/formatting.md](docs/formatting.md) lists what can be set |
| `exclude` | A list of folders to leave out of the index and of the search for packages that import an edited one. A name such as `build` leaves out every folder with that name, a path such as `vendored/old` starts at the folder of `odinls.json`. Hidden folders are always left out |
| `inlay_hint_types` | Show the types of variables declared without one, such as `x := f()`. On by default |
| `inlay_hint_parameters` | Show the names of parameters before arguments that do not say it themselves. On by default |
| `grey_inactive_code` | Grey out `when` branches that are not taken and files that the target leaves out. On by default |

Relative paths start at the folder of `odinls.json`.

For `import gui "kit:ui"` or `foreign import lib "kit:lib/kit.a"` without a collection `kit`, the quick fixes on the import offer to add one, such as **Add collection "kit": "libs/kit"**. There is one for every folder of your workspace that is called `kit` and holds Odin code, or only for those that have `ui` in them, if any do, and at most the ten closest to the workspace folder. It writes `odinls.json`, creating it if needed, and keeps the rest of the file as it was. Save the file first if you have unsaved changes to it in your editor. Hidden and excluded folders are not offered. JetBrains IDEs offer it once the error is shown.

## Tests and benchmarks

| Command | What it does |
| --- | --- |
| `make test` | Unit, integration and end-to-end tests |
| `make unit ONLY=unit_tests.some_test` | One test. `integration` and `e2e` work the same way |
| `make asan-integration PART=1/4` | A quarter of the integration tests, as GitHub runs them. `integration` and `tsan-integration` work the same way |
| `make asan`, `make tsan` | The tests with the address and the thread sanitizer |
| `make bench` | Benchmarks, which fail if one is slower or larger than its limit |
| `make all` | All of the above |
| `make editors` | Builds the extension and the plugin and tests the server in Neovim, VS Code and JetBrains IDEs |

`make editors` skips an editor that is not installed and says so. It uses temporary settings and never touches yours. The JetBrains build and tests run in a sandbox that cannot write to your home folder outside of the repository. On macOS, VS Code runs without a window that takes the focus. The JetBrains tests run without any window in IntelliJ IDEA and CLion. Rider is checked for compatibility by the plugin verifier but not tested, as most tests need a project without a solution. `TEST_IDES` names other IDEs to test in, as versions or paths separated by colons.

A feature is one line in [features.json](editors/tests/features.json), which all three run. While `landed` is `false`, only a small server with fixed answers is asked. Set it to `true` when the real server can answer.

## Reading on
- [docs/plan.md](docs/plan.md): what is planned
- [docs/architecture.md](docs/architecture.md): how the server works, and how to add a feature
