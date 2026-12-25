package workspace

Inlay_Hint_Place :: enum u8 {
	Parameter_Names,
	Literal_Parameter_Names,
	Declaration_Types,
	Multiple_Result_Types,
	Loop_Types,
	Return_Names,
	Enum_Values,
	Constant_Values,
}

Inlay_Hints :: bit_set[Inlay_Hint_Place]

@(private)
Inlay_Hints_Config :: struct {
	parameter_names:         Maybe(bool),
	literal_parameter_names: Maybe(bool),
	declaration_types:       Maybe(bool),
	multiple_result_types:   Maybe(bool),
	loop_types:              Maybe(bool),
	return_names:            Maybe(bool),
	enum_values:             Maybe(bool),
	constant_values:         Maybe(bool),
}

@(private = "file")
USUAL_HINTS :: Inlay_Hints{.Parameter_Names, .Literal_Parameter_Names}

@(private)
read_hints :: proc(config: Inlay_Hints_Config) -> (hints: Inlay_Hints) {
	wanted := [Inlay_Hint_Place]Maybe(bool) {
		.Parameter_Names         = config.parameter_names,
		.Literal_Parameter_Names = config.literal_parameter_names,
		.Declaration_Types       = config.declaration_types,
		.Multiple_Result_Types   = config.multiple_result_types,
		.Loop_Types              = config.loop_types,
		.Return_Names            = config.return_names,
		.Enum_Values             = config.enum_values,
		.Constant_Values         = config.constant_values,
	}
	for is_wanted, place in wanted {
		if is_wanted.? or_else (place in USUAL_HINTS) {
			hints += {place}
		}
	}
	return
}
