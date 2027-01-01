# Checking from the command line

`ravenls check` checks a whole project without an editor and lists its problems. It is made for coding agents, scripts and CI.

```
$ ravenls check
game/door.odin:7:2: error: Undeclared name: unlock
1 error in 14 files
```

It finds the errors and warnings of `odin check`.

## Usage

| Command | What it does |
| --- | --- |
| `ravenls check` | Checks the whole project |
| `ravenls check game menu/menu.odin` | Only shows problems that concern these files and folders |
| `ravenls check --json` | Writes the result as JSON |
| `ravenls check --help` | Explains the command |

If you name files or folders, the packages of the project that import them are checked too. A problem elsewhere is listed if it points at code that you named, such as an error in a generic procedure that a named file uses wrongly. Other problems are only counted in a note and do not change the exit code, so run `ravenls check` without paths to see them.

The project is the closest folder above with a `ravenls.json5`, or else with a `.git`, or else the current folder. The [settings](CONFIG.md) in `ravenls.json5` apply, such as `check_flags`, `target` and `exclude`. A folder in `exclude` is only checked if you name it. If other code imports it, its syntax errors are shown and its other problems are only counted in a note. The same goes for projects inside of the project.

Folders with their own `ravenls.json5` are such projects. They are left out with a note, so check them one by one.

| Exit code | Meaning |
| --- | --- |
| 0 | No errors or warnings |
| 1 | There are errors or warnings |
| 2 | The check failed, for example because Odin was not found. The problems found until then are still listed |

Problems go to the standard output. Notes and the reason of a failure go to the standard error.

## For coding agents

Put `ravenls` on the `PATH` and add this to the `AGENTS.md` or `CLAUDE.md` of your project:

```markdown
After changing Odin code, run `ravenls check`. Exit code 1 means that there are errors or
warnings: fix those that your change caused, and run it again. Exit code 2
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
			"end_column": 8,
			"severity": "error",
			"message": "Undeclared name: unlock",
			"related": []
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
- `severity` is `error` or `warning`.
- `hidden` counts problems that are not shown, because they are outside of the files and folders that you named, in a folder in `exclude` or in a project inside of the project. Code that is not checked at all, because it has nothing to do with the files that you named, is not counted.
- `related` lists other places that belong to the problem, such as the call that uses a generic procedure wrongly. Each has a `path`, `line`, `column` and `message`.
- `failure` is empty unless the exit code is 2.

## Limits

- Files with a syntax error, and code that imports them, are only partly checked until it is fixed. A note says so. Syntax errors are always shown, also outside of the paths that you named.
- A wrong use of a generic procedure is an error inside that procedure. It is shown if you named the file that uses it.
- If code or `ravenls.json5` is saved, created or deleted during the check, it starts again. After three attempts it fails with exit code 2.
- Only code for one target is checked: your computer's, or the `target` in `ravenls.json5`. A note lists the files and folders that you named and that are not built for it.
- If the files of a folder are separate programs, each is checked on its own, as with `odin check <file> -file`. If you name one, syntax errors in the others are not shown. Files count as separate programs if several of them declare `main`. A note says so if other files in the folder have no `main`, because they could also be one package.
- The compiler stops after 1,000 errors, or after the `-max-error-count` in `check_flags`. A note says so if the list may be incomplete. If none of the errors are in the code that you named, the check fails with exit code 2, because it may not have got that far.
