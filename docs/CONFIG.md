# Configuration

RavenLS reads `ravenls.json` from the folder that you open in the editor. The file and every setting in it are optional, comments and trailing commas are allowed, and changes apply at once. Relative paths start at the folder of the file. If you open several folders, the first one with a `ravenls.json` decides for all.

## Sample

This contains every setting. Copy only what you need: `odin_root`, `collections`, `target`, `defines`, `check_flags`, `exclude`, `profiles` and `default_profile` are examples (see [Building and debugging](#building-and-debugging-in-vs-code) for more), and the rest are the defaults.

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
	"profiles": {
		"game": {"target": "windows_amd64"},
		"editor": {"defines": {"EDITOR": true}, "check_flags": ["-debug"]}
	},
	"default_profile": "editor",

	// Editor
	"inlay_hints": {
		"parameter_names": true,
		"literal_parameter_names": true,
		"declaration_types": false,
		"multiple_result_types": false,
		"loop_types": false,
		"return_names": false,
		"enum_values": false,
		"constant_values": false
	},
	"grey_inactive_code": true,
	"warn_about_coroutines": true,
	"check_delay": {"plugged_in": 50, "battery": 150},

	// Formatter
	"format": {
		"indentation": "tabs",
		"tab_width": 4,
		"max_blank_lines": 2,
		"blank_lines_after_control_flow": 0,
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

## Profiles

A project that is built in several ways names each way in `profiles`. RavenLS reads your code as the active profile builds it, and turns to the others for code that the active one does not compile.

| Setting | Meaning | Default |
| --- | --- | --- |
| `profiles` | Profiles by name. Each can set `target`, `defines` and `check_flags` | None |
| `default_profile` | The active profile | None: the settings outside of `profiles` are active |

A profile starts from the `target`, `defines` and `check_flags` outside of `profiles`. Its `target` replaces that one, its `defines` replace values of the same name, and its `check_flags` are added to the others.

Code is read with the first of these that compiles it:

1. The active profile.
2. The other profiles, in the order of their names.
3. Other targets, such as `windows_amd64`, `linux_amd64`, `darwin_arm64` and `js_wasm32`, with the defines and flags of the active profile.

With profiles:

- Only code that no profile compiles is greyed out.
- Compiler errors from other profiles that compile an open file are listed with the profile's name, such as `[windows]`. They arrive after the active profile's errors.
- Rename checks every profile, and a change is refused if it could change the meaning of code in one of them.

## Building and debugging in VS Code

The VS Code extension has a build task for every profile (**Tasks: Run Build Task**). A profile that can run on your computer also has a second task that builds for debugging, and a debug configuration in **Run and Debug**. Choose it once, and F5 builds and starts it. You need neither `tasks.json` nor `launch.json`.

A profile for another system or processor, with a subtarget such as `linux_arm64:android`, or with a `-build-mode` other than `exe` is only built.

These settings work in a profile, and outside of `profiles` for all of them:

| Setting | Meaning | Default |
| --- | --- | --- |
| `package` | What to build: a package folder or a `.odin` file | The folder of `ravenls.json` |
| `build_flags` | More flags for `odin build`. They replace `check_flags` of the same name | None |
| `args` | Arguments of the program when you debug it | None |
| `cwd` | The folder to start the program in | The folder of `ravenls.json` |

```json5
{
	"package": "src",
	"profiles": {
		"game": {"args": ["--windowed"]},
		"release": {"build_flags": ["-o:speed"]},
		"android": {"target": "linux_arm64:android", "build_flags": ["-build-mode:shared"]}
	},
	"default_profile": "game"
}
```

The program is written to `build/<profile>/`, or `build/<profile>/debug/` when built for debugging, unless `build_flags` has its own `-out`.

Debugging needs a debugger extension: C/C++ or CodeLLDB on Windows, CodeLLDB on Linux and macOS.

## Editor

| Setting | Meaning | Default |
| --- | --- | --- |
| `grey_inactive_code` | Grey out `when` branches that are not taken and files that the target leaves out; with `profiles`, only what none of them compiles | `true` |
| `warn_about_coroutines` | Warn about mistakes with coroutines, see [COROUTINES.md](COROUTINES.md). Only code that uses a coroutine library is checked | `true` |
| `check_delay` | Milliseconds between the last edit and the start of the compiler, which finds the errors: 0 to 5000. Either one number, or an object with `plugged_in`, `battery` or both. A shorter delay shows errors sooner, but uses more power | 50 while the computer is plugged in, 150 on battery |

## Inlay hints

These belong inside of `inlay_hints`. Every place has its own switch, and only the names of parameters show unless you switch on more.

| Setting | What it shows | Default |
| --- | --- | --- |
| `inlay_hints` | An object with the settings below | |
| `parameter_names` | Names of parameters before arguments that are not literals: `draw(«color:» tint)` | `true` |
| `literal_parameter_names` | Names of parameters before numbers, strings, runes, `true`, `false` and `nil`: `move(«distance:» 10, «instantly:» true)` | `true` |
| `declaration_types` | Types of variables declared without one: `x«: int» := f()` | `false` |
| `multiple_result_types` | Types of variables that share one value: `a«: int», b«: int» := f()` | `false` |
| `loop_types` | Types of the variables of `for` loops: `for item«: string» in list` | `false` |
| `return_names` | Names of the results in procedures that name them: `return «total =» 3, «found =» true` | `false` |
| `enum_values` | Numbers of enum members without a written value: `Red«= 0»` | `false` |
| `constant_values` | Results of computed constants: `SIZE :: WIDTH * 4«= 256»` | `false` |

Hints that add nothing are left out even where the place is on, such as the name of a parameter before an argument with the same name, or the type of `x := 1`.

## Formatter

These belong inside of `format`. The tab settings of the editor are ignored, so that everybody in a project gets the same result. [FORMATTING.md](FORMATTING.md) describes how the formatter behaves.

| Setting | Values | Default |
| --- | --- | --- |
| `format` | An object with the settings below | |
| `indentation` | `tabs` or `spaces` | `tabs` |
| `tab_width` | 1 to 16: the spaces per level, and the width of a tab when columns are aligned | `4` |
| `max_blank_lines` | 0 to 100 blank lines in a row | `2` |
| `blank_lines_after_control_flow` | 0 to 100: the fewest blank lines after `if`, `for`, `switch`, `when` and `defer`, or 0 to add none. `max_blank_lines` wins if it is smaller | `0` |
| `line_width` | 20 to 1000, or 0 for no limit. Longer lines put each element of their widest list on its own line. Lines without a list, rows of tables and comments at the end do not count | `0` |
| `alignment` | `keep` moves aligned columns together, `always` aligns every group of constants, fields, values and comments, `never` removes alignment | `keep` |
| `braces` | `attached` moves `{` and `else` up to their statement, except below a `where` clause and in columns of one-line branches. `keep` leaves them | `attached` |
| `semicolons` | `remove` removes those that a line break replaces. `keep` leaves them | `remove` |
| `trailing_commas` | `add` adds a comma after the last element if the closing bracket has its own line. `keep` leaves it | `add` |
| `sort_imports` | `true` sorts imports by path within their group. Blank lines, comments on their own line and attributes separate groups | `false` |
