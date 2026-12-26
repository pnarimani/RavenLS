package check

import "core:strings"

HELP :: `Usage: ravenls check [paths] [--json]

Checks the Odin code of a project and lists its problems: the errors of the
compiler, mistakes with coroutines, and pointer parameters that are only
read.

  paths     Only list problems that concern these files and folders. The code
            that imports them is checked too, and its other problems are only
            counted. Without a path, the whole project is checked. The project
            is the closest folder above with a ravenls.json, or else with a
            .git, or else the current folder
  --json    Write the result as JSON
  --help    Show this text

Exit code: 0 without errors and warnings, 1 with some, 2 if the check failed
`

Arguments :: struct {
	paths:       []string,
	writes_json: bool,
	wants_help:  bool,
}

read_arguments :: proc(given: []string, allocator := context.allocator) -> (arguments: Arguments, problem: string) {
	paths := make([dynamic]string, allocator)
	for argument in given {
		switch {
		case argument == "--json":
			arguments.writes_json = true
		case argument == "--help" || argument == "-h":
			arguments.wants_help = true
		case strings.has_prefix(argument, "-"):
			problem = strings.concatenate({"unknown option ", argument}, allocator) if problem == "" else problem
		case argument == "":
			problem = "a path is empty" if problem == "" else problem
		case:
			append(&paths, argument)
		}
	}
	arguments.paths = paths[:]
	return
}
