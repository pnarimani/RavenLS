# Editors

For Neovim, [build the server](BUILDING.md) first. The packages for VS Code and JetBrains bring it. The examples assume that this repository is at `~/ravenls`.

- [Neovim](#neovim)
- [VS Code](#vs-code)
- [JetBrains IDEs](#jetbrains-ides)

## Neovim

Needs Neovim 0.12 and no plugins. Add this to your `init.lua`:

```lua
vim.opt.runtimepath:append('~/ravenls/editors/nvim')
vim.lsp.config('ravenls', { cmd = { vim.fn.expand('~/ravenls/bin/ravenls') } })
vim.lsp.enable('ravenls')
require('ravenls.suggested')
```

With [lazy.nvim](https://lazy.folke.io), which resets the runtime path, add this to your plugins instead:

```lua
{
  dir = '~/ravenls/editors/nvim',
  lazy = false,
  config = function()
    vim.lsp.config('ravenls', { cmd = { vim.fn.expand('~/ravenls/bin/ravenls') } })
    vim.lsp.enable('ravenls')
    require('ravenls.suggested')
  end,
}
```

- Leave out the `vim.lsp.config` line if `ravenls` is on your `PATH`.
- `ravenls.suggested` is optional. It turns on completion while you type and inlay hints, and maps `gd` to go to definition, `gW` to search symbols and `<leader>f` to format. Neovim's own mappings, such as `K` and `grn`, are listed in `:help lsp-defaults`.
- **On Linux, install `inotify-tools`.** Without it, Neovim does not report files that other programs change, or changes to `ravenls.json5`.
- The project is the closest folder above the file with a `ravenls.json5`, or else with a `.git`.

`:lsp restart ravenls` restarts the server. If nothing happens, run `:checkhealth vim.lsp`.

## VS Code

Needs VS Code 1.91 or newer. Download the `.vsix` for your computer from the [latest release](https://github.com/pnarimani/RavenLS/releases/latest): `darwin-arm64` for Macs with Apple silicon, `linux-x64` for Linux. Then install it:

```sh
code --install-extension ravenls-darwin-arm64.vsix
```

To build it yourself instead, run `make vsix`, which puts it in `bin`.

The extension can also [build and debug each profile](CONFIG.md#building-and-debugging-in-vs-code) of your `ravenls.json5`.

| Setting | Meaning | Default |
| --- | --- | --- |
| `ravenls.server.path` | The `ravenls` program: a name on the `PATH`, or a path. Relative paths start at the workspace folder, and `~` is your home folder. Empty means the one in the extension, or else on the `PATH` | |
| `ravenls.trace.server` | `messages` or `verbose` logs the traffic with the server. This also needs the log level Trace, set with **Developer: Set Log Level** | `off` |

The command palette has **RavenLS: Restart Server** and **RavenLS: Show Output**. The server only starts in folders that you trust.

## JetBrains IDEs

Works with versions 2026.1 to 2026.3 of the IDEs that have JetBrains' language server support, such as IntelliJ IDEA, CLion and Rider. The tests run in IntelliJ IDEA and CLion; Rider and version 2026.3 are only checked for compatibility.

1. Download `ravenls-jetbrains.zip` from the [latest release](https://github.com/pnarimani/RavenLS/releases/latest), or [build the plugin](BUILDING.md#jetbrains-plugin).
2. Open **Settings > Plugins**, and choose **Install Plugin from Disk** in the menu behind the gear.
3. Pick `ravenls-jetbrains.zip` and restart if asked.
4. To use another `ravenls` than the one in the plugin, set it under **Settings > Languages & Frameworks > Odin**.

| Setting | Meaning | Default |
| --- | --- | --- |
| Language server | The `ravenls` program: a name on the `PATH`, or a path. Relative paths start at the project folder, and `~` is your home folder. Empty means the one in the plugin, or else on the `PATH` | |
| Arguments | Passed to the program. RavenLS needs none | |
| Trace | `messages` or `verbose` logs the traffic with the server | `off` |

**Find Action** knows **RavenLS: Restart Server** and **RavenLS: Show Output**. The server only starts in projects that you trust.

Limits:
- Rename needs version 2026.1.1 or newer, and so do refactorings that ask for a name.
- In library files outside of the project, only **Go to Declaration or Usages** and **Quick Documentation** work. For everything else, add the Odin folder to the project as a content root.
- Each folder with its own `ravenls.json5` or Git repository gets its own server.
