package lsp

Build_Profile :: struct {
	name:              string,
	is_default:        bool `json:"isDefault"`,
	compiler:          string,
	arguments:         []string,
	output:            string,
	debug_arguments:   []string `json:"debugArguments"`,
	debug_output:      string `json:"debugOutput"`,
	program_arguments: []string `json:"programArguments"`,
	cwd:               string,
	directory:         string,
	runnable:          bool,
}
