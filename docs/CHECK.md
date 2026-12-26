# Checking from the command line

`ravenls check` checks a whole project without an editor and lists its problems. It is made for coding agents, scripts and CI.

```
$ ravenls check
game/door.odin:7:2: warning: This is skipped if the coroutine is stopped while it is paused
    game/door.odin:8:2: The coroutine can pause here
1 warning in 14 files
```

It finds the errors and warnings of `odin check`, [mistakes with coroutines](COROUTINES.md), and [pointer parameters that are only read](POINTER_PARAMETERS.md).

## Usage

| Command | What it does |
| --- | --- |
| `ravenls check` | Checks the whole project |
| `ravenls check game menu/menu.odin` | Only shows problems that concern these files and folders |
| `ravenls check --json` | Writes the result as JSON |
| `ravenls check --help` | Explains the command |

If you name files or folders, the packages of the project that import them are checked too. A problem elsewhere is listed if it points at code that you named, such as a warning that is caused by a pause in a named file. Other problems are only counted in a note and do not change the exit code, so run `ravenls check` without paths to see them.

The project is the closest folder above with a `ravenls.json`, or else with a `.git`, or else the current folder. The [settings](CONFIG.md) in `ravenls.json` apply, such as `check_flags`, `target`, `exclude`, `warn_about_coroutines` and `warn_readonly_pointers`. A folder in `exclude` is only checked if you name it. If other code imports it, its syntax errors are shown and its other problems are only counted in a note. The same goes for projects inside of the project.

Folders with their own `ravenls.json` are such projects. They are left out with a note, so check them one by one.

| Exit code | Meaning |
| --- | --- |
| 0 | No errors or warnings. There can still be hints |
| 1 | There are errors or warnings |
| 2 | The check failed, for example because Odin was not found. The problems found until then are still listed |

Problems go to the standard output. Notes and the reason of a failure go to the standard error.

## For coding agents

Put `ravenls` on the `PATH` and add this to the `AGENTS.md` or `CLAUDE.md` of your project:

```markdown
After changing Odin code, run `ravenls check`. Exit code 1 means that there are errors or
warnings: fix those that your change caused, and run it again. Hints can be fine. Exit code 2
means that the check itself failed: fix the reason that it prints, or report it.
```

## JSON

```json
{
	"problems": [
		{
			"path": "game/door.odin",
			"line": 7,
			"column": 2,
			"end_line": 7,
			"end_column": 20,
			"severity": "warning",
			"message": "This is skipped if the coroutine is stopped while it is paused",
			"related": [{"path": "game/door.odin", "line": 8, "column": 2, "message": "The coroutine can pause here"}]
		}
	],
	"files": 14,
	"hidden": 0,
	"notes": [],
	"failure": ""
}
```

- Lines and columns start at 1, and columns count characters.
- Paths start at the current folder. Files outside of the project have their whole path.
- `severity` is `error`, `warning` or `hint`.
- `hidden` counts problems that are not shown, because they are outside of the files and folders that you named, in a folder in `exclude` or in a project inside of the project. Code that is not checked at all, because it has nothing to do with the files that you named, is not counted.
- `failure` is empty unless the exit code is 2.

## Limits

- Files with a syntax error, and code that imports them, are only partly checked until it is fixed. A note says so. Syntax errors are always shown, also outside of the paths that you named.
- A wrong use of a generic procedure is an error inside that procedure. It is shown if you named the file that uses it.
- If code or `ravenls.json` is saved, created or deleted during the check, it starts again. After three attempts it fails with exit code 2.
- Only code for one target is checked: your computer's, or the `target` in `ravenls.json`. A note lists the files and folders that you named and that are not built for it.
- If the files of a folder are separate programs, each is checked on its own, as with `odin check <file> -file`. If you name one, syntax errors in the others are not shown. Files count as separate programs if several of them declare `main`. A note says so if other files in the folder have no `main`, because they could also be one package.
- Code that is too complex is not searched completely for mistakes with coroutines. A note names the file.
- The compiler stops after 1,000 errors, or after the `-max-error-count` in `check_flags`. A note says so if the list may be incomplete. If none of the errors are in the code that you named, the check fails with exit code 2, because it may not have got that far.
