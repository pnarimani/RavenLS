# Configuration

odinls reads `odinls.json` from the folder that you open in the editor. The file and every setting in it are optional, comments and trailing commas are allowed, and changes apply at once. Relative paths start at the folder of the file. If you open several folders, the first one with an `odinls.json` decides for all.

## Sample

This contains every setting. Copy only what you need: `odin_root`, `collections`, `target`, `defines`, `check_flags` and `exclude` are examples, and the rest are the defaults.

```json5
{
	// Project
	"odin_root": "/usr/local/lib/odin",
	"collections": {
		"engine": "libraries/engine"
	},
	"target": "linux_amd64",
	"defines": {
		"ENABLE_LOGGING": true,
		"MAX_PLAYERS": 8,
		"BUILD_NAME": "nightly"
	},
	"check_flags": ["-vet", "-strict-style"],
	"exclude": ["build", "vendored/old"],

	// Editor
	"inlay_hint_types": true,
	"inlay_hint_parameters": true,
	"grey_inactive_code": true,

	// Formatter
	"format": {
		"indentation": "tabs",
		"tab_width": 4,
		"max_blank_lines": 2,
		"line_width": 0,
		"alignment": "keep",
		"braces": "attached",
		"semicolons": "remove",
		"trailing_commas": "add",
		"sort_imports": false
	}
}
```

## Project

| Setting | Meaning | Default |
| --- | --- | --- |
| `odin_root` | The folder of the Odin installation | The environment variable `ODIN_ROOT`, then what `odin root` says |
| `collections` | More collections: the name that imports use, and its folder. The compiler always takes `base`, `core` and `vendor` from the installation | `base`, `core`, `vendor` and `shared` |
| `target` | The platform to read and check the code for, as in `odin build -target` | Your computer's |
| `defines` | Values for `#config`: numbers, booleans or strings | The defaults in the code |
| `check_flags` | More flags for `odin check`, which finds the errors. Some, such as `-debug`, also decide which `when` branches count | None. At most 1,000 errors are shown, which `-max-error-count:<n>` changes |
| `exclude` | Folders to leave out of the index and of the search for affected packages. A name such as `build` matches every folder with that name, a path such as `vendored/old` only that one. Hidden folders are always left out | None |

You rarely have to write `collections` by hand: if an import names an unknown collection and your workspace has a folder with that name, a quick fix adds it.

Flags that would change what is checked or how it is reported are ignored with a message: `-help`, `-json-errors`, `-overlay`, `-no-entry-point`, `-file`, `-workspace`, `-target`, `-error-pos-style`, `-show-*`, `-export-*`, and `-collection` for `base`, `core` and `vendor`. Use `target` instead of `-target`.

## Editor

| Setting | Meaning | Default |
| --- | --- | --- |
| `inlay_hint_types` | Show the types of variables declared without one, such as `x := f()` | `true` |
| `inlay_hint_parameters` | Show the names of parameters before arguments that do not say it themselves | `true` |
| `grey_inactive_code` | Grey out `when` branches that are not taken and files that the target leaves out | `true` |

## Formatter

These belong inside of `format`. The tab settings of the editor are ignored, so that everybody in a project gets the same result. [FORMATTING.md](FORMATTING.md) describes how the formatter behaves.

| Setting | Values | Default |
| --- | --- | --- |
| `format` | An object with the settings below | |
| `indentation` | `tabs` or `spaces` | `tabs` |
| `tab_width` | 1 to 16: the spaces per level, and the width of a tab when columns are aligned | `4` |
| `max_blank_lines` | 0 to 100 blank lines in a row | `2` |
| `line_width` | 20 to 1000, or 0 for no limit. Longer lines put each element of their widest list on its own line. Lines without a list, rows of tables and comments at the end do not count | `0` |
| `alignment` | `keep` moves aligned columns together, `always` aligns every group of constants, fields, values and comments, `never` removes alignment | `keep` |
| `braces` | `attached` moves `{` and `else` up to their statement, except below a `where` clause and in columns of one-line branches. `keep` leaves them | `attached` |
| `semicolons` | `remove` removes those that a line break replaces. `keep` leaves them | `remove` |
| `trailing_commas` | `add` adds a comma after the last element if the closing bracket has its own line. `keep` leaves it | `add` |
| `sort_imports` | `true` sorts imports by path within their group. Blank lines, comments on their own line and attributes separate groups | `false` |
