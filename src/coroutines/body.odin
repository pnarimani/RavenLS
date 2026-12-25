package coroutines

@(private)
Body :: struct {
	procedure:            Procedure,
	parameters:           []int,
	steps:                []Step,
	calls:                [dynamic]^Call,
	loops:                [dynamic]^Loop,
	reads:                map[int]int,
	sets_allocator:       bool,
	sets_temporary:       bool,
	runs_coroutines:      bool,
}

@(private)
Step :: union {
	Use,
	Set,
	Escape,
	^Call,
	^Branch,
	^Loop,
	^Block,
	^Deferred,
	Leave,
}

@(private)
Use :: struct {
	variable:   int,
	name:       string,
	start, end: int,
}

@(private)
Set :: struct {
	variable: int,
	origin:   Origin,
}

@(private)
Escape :: struct {
	holder:     string,
	origin:     Origin,
	start, end: int,
}

@(private)
Origin_Kind :: enum u8 {
	Other,
	Variable,
	Temporary,
	Temporary_Allocator,
	Coroutine_Allocator,
	Local_Address,
	Allocated,
}

@(private)
Origin :: struct {
	kind:     Origin_Kind,
	variable: int,
	with:     ^Origin,
}

@(private)
Role :: enum u8 {
	None,
	Start,
	On_Exit,
	Allocator,
	Release,
	Release_All,
}

@(private)
Argument :: struct {
	parameter:  int,
	name:       string,
	origin:     Origin,
	start, end: int,
}

@(private)
Handle :: enum u8 {
	Kept,
	Dropped,
	In_Variable,
}

@(private)
Call :: struct {
	start, end:   int,
	name:         string,
	callees:      []Procedure,
	is_unknown:   bool,
	is_guard:     bool,
	leaves:       bool,
	role:         Role,
	given:        Procedure,
	given_start:  int,
	given_end:    int,
	arguments:    []Argument,
	allocator:    ^Argument,
	has_owner:    bool,
	releases_own: bool,
	handle:       Handle,
	variable:     int,
}

@(private)
Branch :: struct {
	alternatives: [][]Step,
	is_complete:  bool,
	is_switch:    bool,
	label:        string,
}

@(private)
Loop :: struct {
	start, end:  int,
	label:       string,
	head:        []Step,
	body:        []Step,
	post:        []Step,
	can_end:     bool,
	is_endless:  bool,
	is_released: bool,
	first_call:  int,
	last_call:   int,
	has_endless: bool,
}

@(private)
Block :: struct {
	steps: []Step,
	label: string,
}

@(private)
Deferred :: struct {
	steps:      []Step,
	start, end: int,
}

@(private)
Leave_Kind :: enum u8 {
	Return,
	Break,
	Continue,
	Fallthrough,
	Never,
}

@(private)
Leave :: struct {
	kind:  Leave_Kind,
	label: string,
}
