# Editors

[Build the server](BUILDING.md) first. The examples assume that this repository is at `~/odinls`.

- [Neovim](#neovim)
- [VS Code](#vs-code)
- [JetBrains IDEs](#jetbrains-ides)

## Neovim

Needs Neovim 0.12 and no plugins. Add this to your `init.lua`:

```lua
vim.opt.runtimepath:append('~/odinls/editors/nvim')
vim.lsp.config('odinls', { cmd = { vim.fn.expand('~/odinls/bin/odinls') } })
vim.lsp.enable('odinls')
require('odinls.suggested')
```

With [lazy.nvim](https://lazy.folke.io), which resets the runtime path, add this to your plugins instead:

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

- Leave out the `vim.lsp.config` line if `odinls` is on your `PATH`.
- `odinls.suggested` is optional. It turns on completion while you type and inlay hints, and maps `gd` to go to definition, `gW` to search symbols and `<leader>f` to format. Neovim's own mappings, such as `K` and `grn`, are listed in `:help lsp-defaults`.
- **On Linux, install `inotify-tools`.** Without it, Neovim does not report files that other programs change, or changes to `odinls.json`.
- The project is the closest folder above the file with an `odinls.json`, or else with a `.git`.

`:lsp restart odinls` restarts the server. If nothing happens, run `:checkhealth vim.lsp`.

## VS Code

Needs VS Code 1.91 or newer.

```sh
make vsix
code --install-extension bin/odinls.vsix
```

| Setting | Meaning | Default |
| --- | --- | --- |
| `odinls.server.path` | The `odinls` program: a name on the `PATH`, or a path. Relative paths start at the workspace folder, and `~` is your home folder | `odinls` |
| `odinls.trace.server` | `messages` or `verbose` logs the traffic with the server. This also needs the log level Trace, set with **Developer: Set Log Level** | `off` |

The command palette has **odinls: Restart Server** and **odinls: Show Output**. The server only starts in folders that you trust.

## JetBrains IDEs

Works with versions 2026.1 and 2026.2 of the IDEs that have JetBrains' language server support, such as IntelliJ IDEA, CLion and Rider. The tests run in IntelliJ IDEA and CLion; Rider is only checked for compatibility.

1. [Build the plugin](BUILDING.md#jetbrains-plugin).
2. Open **Settings > Plugins**, and choose **Install Plugin from Disk** in the menu behind the gear.
3. Pick `bin/odinls-jetbrains.zip` and restart if asked.
4. If `odinls` is not on your `PATH`, set it under **Settings > Languages & Frameworks > Odin**.

| Setting | Meaning | Default |
| --- | --- | --- |
| Language server | The `odinls` program: a name on the `PATH`, or a path. Relative paths start at the project folder, and `~` is your home folder | `odinls` |
| Arguments | Passed to the program. odinls needs none | |
| Trace | `messages` or `verbose` logs the traffic with the server | `off` |

**Find Action** knows **odinls: Restart Server** and **odinls: Show Output**. The server only starts in projects that you trust.

Limits:
- Rename needs version 2026.1.1 or newer, and so do refactorings that ask for a name.
- In library files outside of the project, only **Go to Declaration or Usages** and **Quick Documentation** work. For everything else, add the Odin folder to the project as a content root.
- Each folder with its own `odinls.json` or Git repository gets its own server.
